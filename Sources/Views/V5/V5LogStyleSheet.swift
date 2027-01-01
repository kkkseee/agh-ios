import SwiftUI

// MARK: - v6.24 (build 81): лист «Вид Журнала» — живой редактор вида
//
// Полупрозрачный лист (`.presentationDetents([.medium, .large])` +
// `.presentationBackgroundInteraction(.enabled)`) прямо над настоящим
// Журналом: каждое движение ползунка/тумблера сразу применяется к видимым
// строкам (`V5LogAppearanceStore` → `LogV5View` → `V5LogCollectionView` без
// `reloadData`). Светлая и тёмная темы настраиваются отдельно, есть поиск
// по настройкам, `Отмена` (стек предыдущих состояний), слот «Сохранить как
// мой стиль» / «Загрузить мой стиль» и `Сбросить`.

struct V5LogStyleSheet: View {
    @ObservedObject private var store = V5LogAppearanceStore.shared
    @Environment(\.dismiss) private var dismiss

    let accent: Color
    let routeLabels: [String]

    @State private var query = ""
    @State private var newFavorite = ""
    @State private var newFavoriteColor = V5LogRGB(r: 1.0, g: 0.62, b: 0.12)

    // v6.25: именованные стили на SSD роутера (CGI `log_styles`).
    @State private var remoteStyles: [V5LogStyleSummary] = []
    @State private var remoteLoading = false
    @State private var remoteError: String?
    @State private var remoteMessage: String?
    @State private var newStyleName = ""
    @State private var styleSaving = false
    @State private var styleBusySlug: String?
    @State private var lastDeletedStyle: DeletedSsdStyle?

    private struct DeletedSsdStyle {
        let name: String
        let light: V5LogAppearance
        let dark: V5LogAppearance
    }

    private var target: V5LogThemeTarget { store.editDark ? .dark : .light }
    private var appearance: V5LogAppearance { store.appearance(for: target) }
    private var hapticOn: Bool { appearance.hapticsEnabled }

    // MARK: Модель поиска по настройкам

    private struct StyleControl: Identifiable {
        let id: String
        let title: String
        let keywords: String
    }

    private struct StyleSection: Identifiable {
        let id: String
        let title: String
        let controls: [StyleControl]
    }

    private static let allSections: [StyleSection] = [
        StyleSection(id: "theme", title: "Тема Журнала", controls: [
            StyleControl(id: "themeMode", title: "Режим темы Журнала", keywords: "тема режим тёмная светлая как в iphone система всегда"),
        ]),
        StyleSection(id: "fonts", title: "Шрифты и раскладка", controls: [
            StyleControl(id: "fontDesign", title: "Гарнитура шрифта", keywords: "шрифт гарнитура sf pro rounded monospaced"),
            StyleControl(id: "domainFontSize", title: "Размер шрифта доменов", keywords: "шрифт домен размер 12 20 pt"),
            StyleControl(id: "captionFontSize", title: "Размер подписей, времени и капсул", keywords: "шрифт подписи время капсулы размер 9 14 pt"),
            StyleControl(id: "domainLines", title: "Длинные домены", keywords: "строки перенос домен 1 2 строки"),
            StyleControl(id: "wideDomainLayout", title: "Широкий домен", keywords: "раскладка широкий домен время пинг под строку"),
            StyleControl(id: "showChevron", title: "Шеврон › у строк", keywords: "шеврон стрелка chevron справа"),
        ]),
        StyleSection(id: "cards", title: "Фон и карточки дней", controls: [
            StyleControl(id: "screenBackground", title: "Фон экрана Журнала", keywords: "фон экран журнала стандарт тёплый холодный oled чёрный свой цвет"),
            StyleControl(id: "customBackground", title: "Свой цвет фона", keywords: "фон свой цвет палитра"),
            StyleControl(id: "cardOpacity", title: "Непрозрачность карточки дня", keywords: "карточка день непрозрачность стекло подложка"),
            StyleControl(id: "cardSideMargin", title: "Боковые поля карточек", keywords: "поля отступы карточка боковые 8 24"),
            StyleControl(id: "cardCornerRadius", title: "Радиус углов карточек", keywords: "радиус скругление карточка углы 12 28"),
            StyleControl(id: "cardSpacing", title: "Отступ между карточками", keywords: "отступ карточки между"),
            StyleControl(id: "rowSpacing", title: "Отступы между строками", keywords: "отступы строки плотность между строками"),
            StyleControl(id: "lineOpacity", title: "Рамки и разделители", keywords: "рамки разделители линии яркость прозрачность"),
        ]),
        StyleSection(id: "colors", title: "Иконки, цвета, акценты", controls: [
            StyleControl(id: "iconSize", title: "Размер иконок доменов", keywords: "иконка домен размер 24 38"),
            StyleControl(id: "iconShape", title: "Форма иконок", keywords: "иконка форма squircle круг без подложки скрыть"),
            StyleControl(id: "iconFillColor", title: "Цвет подложек иконок", keywords: "иконка подложка кружочек цвет"),
            StyleControl(id: "allowedTextColor", title: "Цвет текста разрешённых запросов", keywords: "цвет текст запросы разрешённые"),
            StyleControl(id: "blockedAccent", title: "Акцент заблокированных строк", keywords: "акцент блокировки цвет красный коралловый оранжевый фиолетовый"),
            StyleControl(id: "blockedAccentCustom", title: "Свой цвет акцента блокировок", keywords: "свой цвет акцент блокировки"),
            StyleControl(id: "blockedRowFill", title: "Заливка заблокированной строки", keywords: "заливка блокировка строка 0 12"),
            StyleControl(id: "favorites", title: "Избранные домены", keywords: "избранные домены звёздочка метка цвет"),
            StyleControl(id: "pingColorBySpeed", title: "Цвет пинга по скорости", keywords: "пинг скорость цвет задержка зелёный оранжевый красный"),
            StyleControl(id: "highlightNewRows", title: "Подсветка новых строк", keywords: "подсветка новые строки свежие новые"),
        ]),
        StyleSection(id: "capsules", title: "Капсулы и маршруты", controls: [
            StyleControl(id: "capsuleStyle", title: "Стиль капсул", keywords: "капсулы стиль мягкий контурный яркий"),
            StyleControl(id: "capsuleFill", title: "Заливка капсул", keywords: "капсулы заливка 8 30"),
            StyleControl(id: "showSourceCapsule", title: "Капсула источника", keywords: "капсула источник flint 4 с улицы nextdns тумблер показать скрыть"),
            StyleControl(id: "showDeviceCapsule", title: "Капсула названия устройства", keywords: "капсула устройство iphone ler yeelight имя тумблер показать скрыть"),
            StyleControl(id: "showRouteCapsule", title: "Капсула маршрута", keywords: "капсула маршрут сервер direct se #1 finland тумблер показать скрыть"),
            StyleControl(id: "showLocalCapsule", title: "Капсула LOCAL", keywords: "капсула local локальная сеть ptr in-addr.arpa ip6.arpa .local тумблер показать скрыть"),
            StyleControl(id: "showTsCapsule", title: "Капсула TS (Tailscale)", keywords: "капсула ts tailscale ts.net локальная сеть тумблер показать скрыть"),
            StyleControl(id: "sourceCapsuleColor", title: "Цвет фона капсулы источника", keywords: "цвет фон капсула источник"),
            StyleControl(id: "deviceCapsuleColor", title: "Цвет фона капсулы устройства", keywords: "цвет фон капсула устройство"),
            StyleControl(id: "routeCapsuleColor", title: "Цвет фона капсулы маршрута", keywords: "цвет фон капсула маршрут"),
            StyleControl(id: "routeColors", title: "Цвета маршрутов", keywords: "маршрут цвет капсула direct с улицы se monaco finland andorra albania latvia local ts tailscale локальная сеть"),
            StyleControl(id: "showRouteFlags", title: "Флаги и значки в капсулах", keywords: "флаги стран значки эмодзи капсулы маршрут local ts tailscale дом"),
        ]),
        StyleSection(id: "dayHeader", title: "Шапка дня", controls: [
            StyleControl(id: "dayHeaderAlignment", title: "Выравнивание заголовка дня", keywords: "шапка дня дата выравнивание слева по центру"),
            StyleControl(id: "dayHeaderFontSize", title: "Размер шрифта заголовка дня", keywords: "шапка дня дата размер шрифт 12 17 pt"),
            StyleControl(id: "dayHeaderWeight", title: "Жирность заголовка дня", keywords: "шапка дня дата жирность начертание обычный полужирный жирный"),
            StyleControl(id: "dayHeaderColor", title: "Цвет текста заголовка дня", keywords: "шапка дня дата цвет текст"),
            StyleControl(id: "dayHeaderSideLines", title: "Тонкие линии по бокам заголовка", keywords: "шапка дня линии полоски разделитель по бокам"),
        ]),
        StyleSection(id: "behavior", title: "Шапка дня и поведение", controls: [
            StyleControl(id: "showDayCounts", title: "Счётчик событий в шапке дня", keywords: "счётчик шапка день события запросы блок"),
            StyleControl(id: "hideFloatingStackOnScroll", title: "Скрывать правые кнопки при прокрутке", keywords: "скрыть правые кнопки плавающие стек прокрутка скролл"),
            StyleControl(id: "mergeDnsAndTcp", title: "Склеивать DNS и TCP :443", keywords: "склейка dns tcp 443 a aaaa https одна строка домен соединение"),
            StyleControl(id: "mergeDnsTypes", title: "Склеивать A и HTTPS", keywords: "склейка a aaaa https запись пара домен одна строка пинг максимальный"),
            StyleControl(id: "showFloatingStackToggle", title: "Кнопка скрытия правых кнопок", keywords: "плавающие кнопки стек свернуть скрыть кружок ellipsis точки"),
            StyleControl(id: "showHitchLogger", title: "Монитор фризов (120 Гц)", keywords: "монитор фризов 120 гц лаги прокрутка кадры hitch logger отчёт"),
            StyleControl(id: "hapticsEnabled", title: "Haptic (тактильный отклик)", keywords: "haptic вибрация отклик тактильный"),
            StyleControl(id: "animationStyle", title: "Стиль анимации", keywords: "анимация плавная мгновенная без анимаций"),
        ]),
        StyleSection(id: "ssd", title: "Стили на SSD", controls: [
            StyleControl(id: "ssdStyles", title: "Сохранить стиль как… и список стилей на SSD", keywords: "стили ssd роутер сохранить загрузить удалить именованные"),
        ]),
    ]

    private var filteredSections: [StyleSection] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Self.allSections }
        return Self.allSections.compactMap { section in
            let sectionMatches = section.title.lowercased().contains(q)
            let controls = section.controls.filter { c in
                sectionMatches || c.title.lowercased().contains(q) || c.keywords.lowercased().contains(q)
            }
            return controls.isEmpty ? nil : StyleSection(id: section.id, title: section.title, controls: controls)
        }
    }

    // MARK: Тело

    var body: some View {
        VStack(spacing: 10) {
            header
            NativeScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if filteredSections.isEmpty {
                        Text("Ничего не найдено")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 26)
                    }
                    ForEach(filteredSections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.title.uppercased())
                                .font(.system(size: 10.5, weight: .bold))
                                .kerning(0.5)
                                .foregroundStyle(.secondary)
                            ForEach(section.controls) { ctl in
                                controlView(ctl.id)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.62),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
                        )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 22)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(.top, 14)
        .task {
            await loadRemoteStyles()
        }
    }

    // MARK: Шапка редактора

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Вид Журнала")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                Button("Готово") {
                    tapHaptic()
                    dismiss()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
            }

            Picker("Тема", selection: Binding(get: { store.editDark }, set: { store.editDark = $0 })) {
                Text("Светлая").tag(false)
                Text("Тёмная").tag(true)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                actionButton(title: "Отмена", icon: "arrow.uturn.backward", disabled: !store.canUndo) {
                    if hapticOn { Haptics.select() }
                    store.undo()
                }
                actionButton(title: "Сбросить", icon: "arrow.counterclockwise", disabled: false) {
                    if hapticOn { Haptics.warning() }
                    store.reset(target)
                }
            }

            HStack(spacing: 8) {
                actionButton(title: "Сохранить как мой стиль", icon: "square.and.arrow.down", disabled: false) {
                    if hapticOn { Haptics.success() }
                    store.saveMyStyle(target)
                }
                actionButton(title: "Загрузить мой стиль", icon: "square.and.arrow.up", disabled: !store.hasSavedStyle(target)) {
                    if hapticOn { Haptics.select() }
                    store.loadMyStyle(target)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                TextField("Поиск по настройкам: капсулы, шрифт, фон…", text: $query)
                    .font(.system(size: 12.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
            )
        }
        .padding(.horizontal, 16)
    }

    private func actionButton(title: String, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .foregroundStyle(disabled ? Color.secondary.opacity(0.55) : accent)
            .background(accent.opacity(disabled ? 0.05 : 0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(accent.opacity(disabled ? 0.06 : 0.25), lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: Примитивы привязок

    private func tapHaptic() {
        if hapticOn { Haptics.tap() }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<V5LogAppearance, T>) -> Binding<T> {
        Binding(
            get: { store.appearance(for: target)[keyPath: keyPath] },
            set: { newValue in
                store.mutate(target) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func block<Content: View>(_ title: String, caption: String? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            content()
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    private func toggleControl(_ title: String, caption: String,
                               keyPath: WritableKeyPath<V5LogAppearance, Bool>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: binding(keyPath)) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .tint(accent)
            Text(caption)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func sliderControl(_ title: String,
                               keyPath: WritableKeyPath<V5LogAppearance, Double>,
                               range: ClosedRange<Double>, step: Double,
                               format: @escaping (Double) -> String,
                               caption: String? = nil) -> some View {
        let value = appearance[keyPath: keyPath]
        let valueBinding = Binding<Double>(
            get: { store.appearance(for: target)[keyPath: keyPath] },
            set: { newValue in
                let rounded = (newValue / step).rounded() * step
                store.mutate(target, recordUndo: false) { $0[keyPath: keyPath] = rounded }
            }
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Text(format(value))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            Slider(value: valueBinding, in: range, step: step, onEditingChanged: { editing in
                if editing { store.beginEdit(target) }
            })
            .tint(accent)
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    private func choiceRow<T: Hashable>(options: [(String, T)], selection: Binding<T>) -> some View {
        HStack(spacing: 5) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let active = selection.wrappedValue == option.1
                Button {
                    tapHaptic()
                    selection.wrappedValue = option.1
                } label: {
                    Text(option.0)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 6)
                        .foregroundStyle(active ? accent : Color.secondary)
                        .background((active ? accent : Color.primary).opacity(active ? 0.16 : 0.06), in: Capsule())
                        .overlay(
                            Capsule().strokeBorder((active ? accent : Color.primary).opacity(active ? 0.5 : 0.08),
                                                   lineWidth: 0.7)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func colorControl(_ title: String,
                              keyPath: WritableKeyPath<V5LogAppearance, V5LogRGB>,
                              caption: String? = nil) -> some View {
        let colorBinding = Binding<Color>(
            get: { store.appearance(for: target)[keyPath: keyPath].color },
            set: { newValue in
                store.mutate(target) { $0[keyPath: keyPath] = V5LogRGB(color: newValue) }
            }
        )
        return block(title, caption: caption) {
            HStack {
                Text("Цвет")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
            }
        }
    }

    private func optionalColorControl(_ title: String,
                                      keyPath: WritableKeyPath<V5LogAppearance, V5LogRGB?>,
                                      fallback: V5LogRGB,
                                      caption: String? = nil) -> some View {
        let isOn = appearance[keyPath: keyPath] != nil
        let colorBinding = Binding<Color>(
            get: { store.appearance(for: target)[keyPath: keyPath]?.color ?? fallback.color },
            set: { newValue in
                store.mutate(target) { $0[keyPath: keyPath] = V5LogRGB(color: newValue) }
            }
        )
        let toggleBinding = Binding<Bool>(
            get: { store.appearance(for: target)[keyPath: keyPath] != nil },
            set: { on in
                store.mutate(target) { a in
                    let current = a[keyPath: keyPath]
                    a[keyPath: keyPath] = on ? Optional(current ?? fallback) : nil
                }
            }
        )
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Toggle("Свой цвет", isOn: toggleBinding)
                    .labelsHidden()
                    .tint(accent)
            }
            if isOn {
                HStack {
                    Text("Выберите цвет")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    ColorPicker("", selection: colorBinding, supportsOpacity: false)
                        .labelsHidden()
                }
            }
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Пункты настроек

    @ViewBuilder
    private func controlView(_ id: String) -> some View {
        switch id {
        case "themeMode":
            // v6.26: тема Журнала при светлой/тёмной системе — применяется
            // сразу (LogV5View читает themeMode из стора).
            block("Режим темы Журнала",
                  caption: "«Как в iPhone» — следовать системе; «Всегда тёмная» включает тёмный Журнал даже при светлом iPhone. Пока лист открыт, Журнал показывает тему, выбранную в пикере «Тема» выше.") {
                choiceRow(options: V5LogThemeMode.allCases.map { ($0.title, $0) },
                          selection: Binding(get: { store.themeMode },
                                             set: { newValue in
                                                 tapHaptic()
                                                 store.themeMode = newValue
                                                 // Живой предпросмотр: «Всегда тёмная/светлая»
                                                 // сразу переключает пикер «Тема» (editDark).
                                                 if newValue == .dark { store.editDark = true }
                                                 if newValue == .light { store.editDark = false }
                                             }))
            }

        case "dayHeaderAlignment":
            block("Выравнивание заголовка дня", caption: "«По центру» — как по умолчанию: `─── 14 декабря 2026 ───`; «Слева» — как в 6.24.") {
                choiceRow(options: V5LogDayHeaderAlignment.allCases.map { ($0.title, $0) },
                          selection: binding(\.dayHeaderAlignment))
            }

        case "dayHeaderFontSize":
            sliderControl("Размер шрифта заголовка дня", keyPath: \.dayHeaderFontSize, range: 12...17, step: 0.5,
                          format: { String(format: "%.1f pt", $0) })

        case "dayHeaderWeight":
            block("Жирность заголовка дня") {
                choiceRow(options: V5LogDayHeaderWeight.allCases.map { ($0.title, $0) },
                          selection: binding(\.dayHeaderWeight))
            }

        case "dayHeaderColor":
            optionalColorControl("Цвет текста заголовка дня", keyPath: \.dayHeaderColor,
                                 fallback: V5LogRGB(uiColor: appearance.dayHeaderTextUIColor),
                                 caption: "По умолчанию — яркий основной цвет (.label), а не бледный вторичный.")

        case "dayHeaderSideLines":
            toggleControl("Тонкие линии по бокам заголовка",
                          caption: "─── 14 декабря 2026 ───: тонкие линии слева и справа от даты (только при выравнивании «По центру»).",
                          keyPath: \.dayHeaderSideLines)

        case "fontDesign":
            block("Гарнитура шрифта", caption: "SF Pro — системная, Rounded — мягкая, Monospaced — техническая.") {
                choiceRow(options: V5LogFontDesign.allCases.map { ($0.title, $0) },
                          selection: binding(\.fontDesign))
            }

        case "domainFontSize":
            sliderControl("Размер шрифта доменов", keyPath: \.domainFontSize, range: 12...20, step: 0.5,
                          format: { String(format: "%.1f pt", $0) })

        case "captionFontSize":
            sliderControl("Размер подписей, времени и капсул", keyPath: \.captionFontSize, range: 9...14, step: 0.5,
                          format: { String(format: "%.1f pt", $0) },
                          caption: "Нижние подписи, время, тип, пинг и капсулы.")

        case "domainLines":
            block("Длинные домены") {
                choiceRow(options: V5LogDomainLines.allCases.map { ($0.title, $0) },
                          selection: binding(\.domainLines))
            }

        case "wideDomainLayout":
            toggleControl("Широкий домен",
                          caption: "Включено: время и пинг переносятся аккуратно под строку — домену достаётся вся ширина экрана.",
                          keyPath: \.wideDomainLayout)

        case "showChevron":
            toggleControl("Шеврон › у строк",
                          caption: "Показывать справа шеврон › — подсказка, что строка открывается по тапу.",
                          keyPath: \.showChevron)

        case "screenBackground":
            block("Фон экрана Журнала", caption: "Фон всего экрана — отдельно от карточек дней.") {
                choiceRow(options: V5LogScreenBackground.allCases.map { ($0.title, $0) },
                          selection: binding(\.screenBackground))
            }

        case "customBackground":
            if appearance.screenBackground == .custom || !query.isEmpty {
                colorControl("Свой цвет фона", keyPath: \.customBackground,
                             caption: "Используется, когда выбран фон «Свой».")
            }

        case "cardOpacity":
            sliderControl("Непрозрачность карточки дня", keyPath: \.cardOpacity, range: 0.35...1.0, step: 0.01,
                          format: { String(format: "%.0f%%", $0 * 100) },
                          caption: "От лёгкого полупрозрачного стекла до плотной подложки.")

        case "cardSideMargin":
            sliderControl("Боковые поля карточек", keyPath: \.cardSideMargin, range: 8...24, step: 1,
                          format: { "\(Int($0.rounded())) pt" })

        case "cardCornerRadius":
            sliderControl("Радиус углов карточек", keyPath: \.cardCornerRadius, range: 12...28, step: 1,
                          format: { "\(Int($0.rounded())) pt" })

        case "cardSpacing":
            sliderControl("Отступ между карточками", keyPath: \.cardSpacing, range: 0...20, step: 1,
                          format: { "\(Int($0.rounded())) pt" })

        case "rowSpacing":
            sliderControl("Отступы между строками", keyPath: \.rowSpacing, range: 6...18, step: 1,
                          format: { "\(Int($0.rounded())) pt" },
                          caption: "Чем меньше — тем больше строк на экране.")

        case "lineOpacity":
            sliderControl("Рамки и разделители", keyPath: \.lineOpacity, range: 0...0.35, step: 0.01,
                          format: { value in
                              value <= 0.002 ? "Без линий" : String(format: "%.0f%%", value / 0.35 * 100)
                          },
                          caption: "0% — совсем без линий (плоский режим), выше — чётче рамки карточек и разделители строк.")

        case "iconSize":
            sliderControl("Размер иконок доменов", keyPath: \.iconSize, range: 24...38, step: 1,
                          format: { "\(Int($0.rounded())) pt" })

        case "iconShape":
            block("Форма иконок") {
                choiceRow(options: V5LogIconShape.allCases.map { ($0.title, $0) },
                          selection: binding(\.iconShape))
            }

        case "iconFillColor":
            optionalColorControl("Цвет подложек иконок", keyPath: \.iconFillColor,
                                 fallback: V5LogRGB(uiColor: .secondarySystemGroupedBackground),
                                 caption: "Цвет кружочков/подложек под иконками доменов.")

        case "allowedTextColor":
            optionalColorControl("Цвет текста разрешённых запросов", keyPath: \.allowedTextColor,
                                 fallback: V5LogRGB(uiColor: .label),
                                 caption: "Цвет доменов у разрешённых (не заблокированных) запросов.")

        case "blockedAccent":
            block("Акцент заблокированных строк", caption: "Цвет текста, иконки правила и заливки блокировок.") {
                choiceRow(options: V5LogBlockedAccent.allCases.map { ($0.title, $0) },
                          selection: binding(\.blockedAccent))
            }

        case "blockedAccentCustom":
            if appearance.blockedAccent == .custom || !query.isEmpty {
                colorControl("Свой цвет акцента блокировок", keyPath: \.blockedAccentCustom)
            }

        case "blockedRowFill":
            sliderControl("Заливка заблокированной строки", keyPath: \.blockedRowFill, range: 0...0.12, step: 0.01,
                          format: { String(format: "%.0f%%", $0 * 100) },
                          caption: "Слабая заливка всей строки блокировки — 0–12%.")

        case "favorites":
            favoritesControl()

        case "pingColorBySpeed":
            toggleControl("Цвет пинга по скорости",
                          caption: "До 50 мс — зелёный, 50–200 мс — оранжевый, больше 200 мс — красный. Выключено — пинг нейтральный.",
                          keyPath: \.pingColorBySpeed)

        case "highlightNewRows":
            toggleControl("Подсветка новых строк",
                          caption: "После тапа по «↑ N новых» свежие строки ~1.5 секунды мягко подсвечиваются.",
                          keyPath: \.highlightNewRows)

        case "capsuleStyle":
            block("Стиль капсул", caption: "Мягкий — полупрозрачная заливка, Контурный — тонкая рамка, Яркий — насыщеннее.") {
                choiceRow(options: V5LogCapsuleStyle.allCases.map { ($0.title, $0) },
                          selection: binding(\.capsuleStyle))
            }

        case "capsuleFill":
            sliderControl("Заливка капсул", keyPath: \.capsuleFill, range: 0.08...0.30, step: 0.01,
                          format: { String(format: "%.0f%%", $0 * 100) })

        case "showSourceCapsule":
            toggleControl("Капсула источника",
                          caption: "Показывать капсулу источника запроса: «Flint 4» / «С улицы» / «NextDNS».",
                          keyPath: \.showSourceCapsule)

        case "showDeviceCapsule":
            toggleControl("Капсула названия устройства",
                          caption: "Показывать капсулу устройства: «iPhone Ler ›», «Yeelight Lamp ›» и т. п.",
                          keyPath: \.showDeviceCapsule)

        case "showRouteCapsule":
            toggleControl("Капсула маршрута",
                          caption: "Показывать капсулу маршрута/сервера: «SE #1», «DIRECT», «Finland-AWG» и т. п. Выключено — прячутся и LOCAL, и TS.",
                          keyPath: \.showRouteCapsule)

        case "showLocalCapsule":
            toggleControl("Капсула LOCAL",
                          caption: "Локальная сеть и reverse-DNS: *.local, PTR, *.in-addr.arpa, *.ip6.arpa — капсула «LOCAL». Работает при включённой «Капсуле маршрута».",
                          keyPath: \.showLocalCapsule)

        case "showTsCapsule":
            toggleControl("Капсула TS (Tailscale)",
                          caption: "Домены Tailscale *.ts.net (например lb._dns-sd._udp.tailffb940.ts.net) — капсула «TS». Работает при включённой «Капсуле маршрута».",
                          keyPath: \.showTsCapsule)

        case "sourceCapsuleColor":
            optionalColorControl("Цвет фона капсулы источника", keyPath: \.sourceCapsuleColor,
                                 fallback: V5LogRGB(uiColor: .secondarySystemGroupedBackground),
                                 caption: "Свой фон капсулы источника; текст остаётся цветом источника.")

        case "deviceCapsuleColor":
            optionalColorControl("Цвет фона капсулы устройства", keyPath: \.deviceCapsuleColor,
                                 fallback: V5LogRGB(uiColor: .secondarySystemGroupedBackground),
                                 caption: "Свой фон капсулы названия устройства.")

        case "routeCapsuleColor":
            optionalColorControl("Цвет фона капсулы маршрута", keyPath: \.routeCapsuleColor,
                                 fallback: V5LogRGB(uiColor: .secondarySystemGroupedBackground),
                                 caption: "Свой фон капсулы маршрута (индивидуальная окраска текста маршрутов сохраняется).")

        case "routeColors":
            routeColorsControl()

        case "showRouteFlags":
            toggleControl("Флаги и значки в капсулах",
                          caption: "🇸🇪 SE #1, 🇲🇨 Monaco-Chain, 🇫🇮 Finland-AWG, 🇷🇺 DIRECT, 🇦🇩 Andorra-Chain, 🇦🇱 Albania-Chain, 🇱🇻 Latvia-AWG, 🏠 LOCAL, 🔒 TS.",
                          keyPath: \.showRouteFlags)

        case "showDayCounts":
            toggleControl("Счётчик событий в шапке дня",
                          caption: "Показывать в заголовке дня число показанных запросов и блокировок: «Сегодня · 23 декабря 2026 · 142 запр. · 18 блок.».",
                          keyPath: \.showDayCounts)

        case "hideFloatingStackOnScroll":
            toggleControl("Скрывать правые кнопки при прокрутке",
                          caption: "Во время прокрутки ленты правый плавающий стек (•••, ↑ N новых, Свернуть/Показать, Дата) плавно прячется, после остановки — возвращается.",
                          keyPath: \.hideFloatingStackOnScroll)

        case "mergeDnsAndTcp":
            toggleControl("Склеивать DNS и TCP :443",
                          caption: "Если у одного домена и устройства рядом (0–3 с) есть DNS-запись A/AAAA/HTTPS и соединение TCP :443 — показывать одной строкой: «A · 0.8 мс · :443». Подробности соединения — в карточке по тапу.",
                          keyPath: \.mergeDnsAndTcp)

        case "mergeDnsTypes":
            toggleControl("Склеивать A и HTTPS",
                          caption: "Пары A / HTTPS / AAAA одного домена, устройства и маршрута с одинаковым статусом в окне 0–3 с показываются одной строкой с максимальным пингом. Все записи видны в карточке по тапу.",
                          keyPath: \.mergeDnsTypes)

        case "showFloatingStackToggle":
            toggleControl("Кнопка скрытия правых кнопок",
                          caption: "Кружок «•••» в правом плавающем стеке: тап сворачивает «↑ N новых», «Свернуть / Показать» и «Дата» в один маленький кружок с бейджем новых запросов; повторный тап разворачивает. Выключено — три кнопки видны всегда.",
                          keyPath: \.showFloatingStackToggle)

        case "showHitchLogger":
            toggleControl("Монитор фризов (120 Гц)",
                          caption: "В левом нижнем углу Журнала — чип «120Hz · N фризов · макс мс»: кадры дольше 10.5 мс (бюджет 120 Гц = 8.33 мс) записываются в кольцевой буфер с причиной и точной длительностью самой тяжёлой фазы (update, applyUpdate, applySnapshot, reconfigure, restoreAnchor, cellConfigure, iconLookup, derive, applyAppearance) — например «50.0 мс applySnapshot (31.4 мс)». В отчёте — последние фризы и топ-5 самых тяжёлых фаз. Чип обновляется не чаще раза в секунду и не мешает прокрутке. По тапу — список фризов и кнопки «Сбросить» / «Скопировать отчёт». Выключено — CADisplayLink не создаётся (нулевая нагрузка).",
                          keyPath: \.showHitchLogger)

        case "hapticsEnabled":
            toggleControl("Haptic (тактильный отклик)",
                          caption: "Тактильный отклик на фильтрах, кнопке «Дата», «↑ N новых» и сбросе стиля.",
                          keyPath: \.hapticsEnabled)

        case "animationStyle":
            block("Стиль анимации", caption: "Плавная (iOS) — как в системе, Мгновенная — без анимаций.") {
                choiceRow(options: V5LogAnimationStyle.allCases.map { ($0.title, $0) },
                          selection: binding(\.animationStyle))
            }

        case "ssdStyles":
            ssdStylesControl()

        default:
            EmptyView()
        }
    }

    // MARK: Избранные домены

    private func favoritesControl() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Избранные домены")
                .font(.system(size: 13, weight: .semibold))
            Text("Избранный домен выделяется в ленте звёздочкой ★ и своим цветом.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if appearance.favorites.isEmpty {
                Text("Пока пусто — добавьте домен ниже.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            ForEach(appearance.favorites) { fav in
                HStack(spacing: 8) {
                    ColorPicker("", selection: Binding<Color>(
                        get: {
                            store.appearance(for: target).favorites.first(where: { $0.id == fav.id })?.color.color
                                ?? fav.color.color
                        },
                        set: { newValue in
                            store.mutate(target) { a in
                                if let i = a.favorites.firstIndex(where: { $0.id == fav.id }) {
                                    a.favorites[i].color = V5LogRGB(color: newValue)
                                }
                            }
                        }), supportsOpacity: false)
                    .labelsHidden()

                    Text("★ \(fav.domain)")
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    Button {
                        tapHaptic()
                        store.mutate(target) { a in
                            a.favorites.removeAll { $0.id == fav.id }
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.red)
                            .frame(width: 28, height: 28)
                            .background(Color.red.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Удалить из избранного \(fav.domain)")
                }
            }

            HStack(spacing: 6) {
                TextField("домен, напр. dns.nextdns.io", text: $newFavorite)
                    .font(.system(size: 12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                ColorPicker("", selection: Binding<Color>(
                    get: { newFavoriteColor.color },
                    set: { newFavoriteColor = V5LogRGB(color: $0) }), supportsOpacity: false)
                .labelsHidden()
                Button("Добавить") {
                    addFavorite()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(accent.opacity(0.14), in: Capsule())
                .buttonStyle(.plain)
                .disabled(newFavorite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.vertical, 2)
    }

    private func addFavorite() {
        let domain = newFavorite.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !domain.isEmpty else { return }
        tapHaptic()
        store.mutate(target) { a in
            if let i = a.favorites.firstIndex(where: { $0.domain.lowercased() == domain }) {
                a.favorites[i].color = newFavoriteColor
            } else {
                a.favorites.append(V5LogFavorite(domain: domain, color: newFavoriteColor))
            }
        }
        newFavorite = ""
    }

    // MARK: Цвета маршрутов

    private func routeColorsControl() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Цвета маршрутов")
                .font(.system(size: 13, weight: .semibold))
            Text("Свой цвет для каждой капсулы маршрута — коснитесь цветного кружка. LOCAL (*.local, PTR, *.in-addr.arpa, *.ip6.arpa) и TS (*.ts.net) тоже здесь.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(routeLabels, id: \.self) { label in
                routeColorRow(label)
            }
        }
        .padding(.vertical, 2)
    }

    private func routeColorRow(_ label: String) -> some View {
        let custom = appearance.routeColorRGB(for: label)
        let fallback = Self.defaultRouteColor(for: label)
        let colorBinding = Binding<Color>(
            get: { store.appearance(for: target).routeColorRGB(for: label)?.color ?? fallback.color },
            set: { newValue in
                store.mutate(target) { $0.routeColors[label] = V5LogRGB(color: newValue) }
            }
        )
        return HStack(spacing: 8) {
            if let flag = V5LogRouteFlags.flag(for: label) {
                Text(flag)
                    .font(.system(size: 13))
            }
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
            if custom != nil {
                Text("свой")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(accent)
            }
            Spacer(minLength: 4)
            if custom != nil {
                Button {
                    tapHaptic()
                    store.mutate(target) { $0.routeColors.removeValue(forKey: label) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Сбросить цвет \(label)")
            }
            ColorPicker("", selection: colorBinding, supportsOpacity: false)
                .labelsHidden()
        }
        .padding(.vertical, 1)
    }

    private static func defaultRouteColor(for label: String) -> V5LogRGB {
        let s = label.trimmingCharacters(in: .whitespaces).uppercased()
        if s == "DIRECT" { return V5LogRGB(r: 0.20, g: 0.78, b: 0.35) }
        if s == "С УЛИЦЫ" { return V5LogRGB(r: 0.19, g: 0.69, b: 0.78) }
        if s == "LOCAL" { return V5LogLocalRoute.local.defaultRGB }
        if s == "TS" { return V5LogLocalRoute.ts.defaultRGB }
        return V5LogRGB(r: 0.68, g: 0.32, b: 0.87)
    }

    // MARK: - v6.25: именованные стили на SSD роутера

    @ViewBuilder
    private func ssdStylesControl() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Стили на SSD")
                .font(.system(size: 13, weight: .semibold))
            Text("Именованные стили (светлая и тёмная тема сразу) хранятся на SSD роутера в Pickle/agh_styles — общие для всех устройств и переживают переустановку приложения.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                TextField("Название стиля, напр. Тёмный лес", text: $newStyleName)
                    .font(.system(size: 12))
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveRemoteStyle() }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Button {
                    saveRemoteStyle()
                } label: {
                    HStack(spacing: 4) {
                        if styleSaving {
                            ProgressView().scaleEffect(0.6).frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 10, weight: .bold))
                        }
                        Text("Сохранить стиль как…")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(styleSaving || newStyleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let remoteError, !remoteError.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(remoteError)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(2)
                }
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let remoteMessage, !remoteMessage.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(remoteMessage)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(2)
                }
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if remoteLoading && remoteStyles.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.7)
                    Text("Загружаю стили с SSD…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else if remoteStyles.isEmpty {
                Text("Сохранённых стилей пока нет — введите имя выше и нажмите «Сохранить стиль как…».")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(remoteStyles) { style in
                    remoteStyleRow(style)
                }
            }

            if let deleted = lastDeletedStyle {
                HStack(spacing: 8) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Стиль «\(deleted.name)» удалён")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Отменить") {
                        undoDeleteRemoteStyle()
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.14), in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Button {
                Task { await loadRemoteStyles() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                    Text("Обновить список стилей")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(accent.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(remoteLoading)
        }
        .padding(.vertical, 2)
    }

    private func remoteStyleRow(_ style: V5LogStyleSummary) -> some View {
        let busy = styleBusySlug == style.slug
        return HStack(spacing: 8) {
            Image(systemName: "paintpalette")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(style.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if let updated = style.updatedAt, !updated.isEmpty {
                    Text(Self.shortStamp(updated))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if busy {
                ProgressView().scaleEffect(0.6).frame(width: 24, height: 24)
            } else {
                Button {
                    applyRemoteStyle(style)
                } label: {
                    Text("Загрузить")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Загрузить стиль \(style.name)")

                Button {
                    deleteRemoteStyle(style)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(width: 28, height: 28)
                        .background(Color.red.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Удалить стиль \(style.name)")
            }
        }
        .padding(.vertical, 1)
    }

    /// "2026-12-23T22:10:05+0300" → "23.12 · 22:10".
    private static func shortStamp(_ iso: String) -> String {
        let parts = iso.split(separator: "T")
        guard parts.count == 2 else { return iso }
        let d = parts[0].split(separator: "-")
        let time = parts[1].prefix(5)
        if d.count == 3 { return "\(d[2]).\(d[1]) · \(time)" }
        return iso
    }

    private func remoteErrorText(_ error: Error) -> String {
        NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
    }

    private func loadRemoteStyles() async {
        remoteLoading = true
        defer { remoteLoading = false }
        do {
            remoteStyles = try await V5LogStylesClient.shared.list()
            remoteError = nil
        } catch {
            remoteError = remoteErrorText(error)
        }
    }

    /// «Сохранить стиль как…»: обе темы (светлая + тёмная) → POST `log_styles`.
    private func saveRemoteStyle() {
        let name = newStyleName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !styleSaving else { return }
        tapHaptic()
        styleSaving = true
        remoteError = nil
        let light = store.light
        let dark = store.dark
        Task {
            do {
                let summary = try await V5LogStylesClient.shared.save(name: name,
                                                                      light: light, dark: dark)
                newStyleName = ""
                remoteMessage = "Сохранено: «\(summary.name)»"
                lastDeletedStyle = nil
                if hapticOn { Haptics.success() }
                await loadRemoteStyles()
            } catch {
                remoteError = remoteErrorText(error)
                if hapticOn { Haptics.error() }
            }
            styleSaving = false
        }
    }

    /// Загрузить стиль по названию: светлая и тёмная сразу (с шагом «Отмена»).
    private func applyRemoteStyle(_ summary: V5LogStyleSummary) {
        guard styleBusySlug == nil else { return }
        tapHaptic()
        styleBusySlug = summary.slug
        remoteError = nil
        Task {
            do {
                let payload = try await V5LogStylesClient.shared.get(slug: summary.slug)
                store.applyRemoteStyle(light: payload.light, dark: payload.dark)
                remoteMessage = "Загружен стиль «\(payload.name)» — вернуть прежний можно кнопкой «Отмена»"
                if hapticOn { Haptics.select() }
            } catch {
                remoteError = remoteErrorText(error)
                if hapticOn { Haptics.error() }
            }
            styleBusySlug = nil
        }
    }

    /// Удалить стиль с SSD. Перед удалением сохраняем копию в памяти —
    /// «Отменить» записывает его обратно тем же именем.
    private func deleteRemoteStyle(_ summary: V5LogStyleSummary) {
        guard styleBusySlug == nil else { return }
        tapHaptic()
        styleBusySlug = summary.slug
        remoteError = nil
        Task {
            do {
                if let payload = try? await V5LogStylesClient.shared.get(slug: summary.slug) {
                    lastDeletedStyle = DeletedSsdStyle(name: payload.name,
                                                       light: payload.light, dark: payload.dark)
                }
                try await V5LogStylesClient.shared.delete(slug: summary.slug)
                remoteMessage = "Стиль «\(summary.name)» удалён"
                if hapticOn { Haptics.warning() }
                await loadRemoteStyles()
            } catch {
                remoteError = remoteErrorText(error)
                if hapticOn { Haptics.error() }
            }
            styleBusySlug = nil
        }
    }

    private func undoDeleteRemoteStyle() {
        guard let deleted = lastDeletedStyle, !styleSaving else { return }
        tapHaptic()
        styleSaving = true
        remoteError = nil
        Task {
            do {
                let summary = try await V5LogStylesClient.shared.save(name: deleted.name,
                                                                      light: deleted.light,
                                                                      dark: deleted.dark)
                lastDeletedStyle = nil
                remoteMessage = "Стиль «\(summary.name)» восстановлен"
                if hapticOn { Haptics.success() }
                await loadRemoteStyles()
            } catch {
                remoteError = remoteErrorText(error)
                if hapticOn { Haptics.error() }
            }
            styleSaving = false
        }
    }
}
