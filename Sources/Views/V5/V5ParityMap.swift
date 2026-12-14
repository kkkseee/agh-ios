import SwiftUI

// MARK: - v5.0: карта переноса
//
// Релиз v5 не выходит, пока в этой карте нет ни одного «отложено» без причины.
// Здесь перечислено всё, что умела v4.2.4, и куда это переехало. Та же таблица
// лежит в репозитории файлом PARITY.md.

enum ParityStatus: String, CaseIterable, Identifiable {
    case ready
    case moved
    case deferred

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ready: return "готово"
        case .moved: return "перенесено"
        case .deferred: return "отложено"
        }
    }

    var tint: Color {
        switch self {
        case .ready: return .green
        case .moved: return .blue
        case .deferred: return .orange
        }
    }
}

struct ParityItem: Identifiable {
    let group: String
    let title: String
    /// Где это было в v4.2.4.
    let old: String
    /// Где это в v5.0.
    let new: String
    let status: ParityStatus

    var id: String { "\(group)|\(title)" }
}

struct ParityMapV5View: View {
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var search = ""
    @State private var onlyDeferred = false

    static let items: [ParityItem] = buildItems()

    static var itemCount: Int { items.count }

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var groups: [String] {
        var seen: [String] = []
        for item in filtered where !seen.contains(item.group) {
            seen.append(item.group)
        }
        return seen
    }

    private var filtered: [ParityItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.items.filter { item in
            if onlyDeferred && item.status != .deferred { return false }
            guard !q.isEmpty else { return true }
            return item.title.lowercased().contains(q)
                || item.old.lowercased().contains(q)
                || item.new.lowercased().contains(q)
        }
    }

    private var deferredCount: Int { Self.items.filter { $0.status == .deferred }.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        statTile("Всего", "\(Self.items.count)", tint: accent)
                        statTile("Готово", "\(Self.items.filter { $0.status == .ready }.count)", tint: .green)
                        statTile("Перенесено", "\(Self.items.filter { $0.status == .moved }.count)", tint: .blue)
                        statTile("Отложено", "\(deferredCount)", tint: .orange)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))

                    Toggle("Только отложенные", isOn: $onlyDeferred)
                        .tint(.orange)
                } header: {
                    Text("Сверка 1:1")
                } footer: {
                    Text("«Отложено» — не «потеряно»: пункт доступен в прежнем виде, но его полный перенос требует работы на роутере.")
                        .font(.caption2)
                }

                ForEach(groups, id: \.self) { group in
                    Section(group) {
                        ForEach(filtered.filter { $0.group == group }) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(2)
                                    Spacer(minLength: 4)
                                    Text(item.status.title)
                                        .font(.system(size: 8.5, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .foregroundStyle(item.status.tint)
                                        .background(item.status.tint.opacity(0.14), in: Capsule())
                                }
                                HStack(spacing: 4) {
                                    Text(item.old)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(.tertiary)
                                    Text(item.new)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                .lineLimit(1)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .searchable(text: $search, prompt: "Найти экран или действие")
            .navigationTitle("Карта переноса")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func statTile(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .glassCard(corner: 12, tint: tint, padding: 0)
    }

    // MARK: - Данные

    private static func buildItems() -> [ParityItem] {
        [
            // ДОМ
            ParityItem(group: "Дом", title: "Статус защиты и кольцо", old: "Обзор · шапка", new: "Дом · шапка", status: .ready),
            ParityItem(group: "Дом", title: "Пауза 5 / 15 / 30 / своё", old: "Обзор · шапка", new: "Дом · шапка", status: .ready),
            ParityItem(group: "Дом", title: "Возобновление защиты", old: "Обзор · шапка", new: "Дом · шапка", status: .ready),
            ParityItem(group: "Дом", title: "Обновить фильтры AGH", old: "Обзор · шапка", new: "Дом · шапка", status: .ready),
            ParityItem(group: "Дом", title: "Сброс DNS-кэша", old: "Обзор · шапка", new: "Дом · шапка / Другое · Защита", status: .ready),
            ParityItem(group: "Дом", title: "Бейдж «Дома / Tailscale»", old: "Обзор · бейдж", new: "Дом · шапка", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «С улицы» и Cloudflare IP", old: "Обзор · плитки", new: "Дом · плитка (жив ли туннель) / Другое · Доступ с улицы", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «Тест утечек»", old: "Обзор · плитки", new: "Дом · Быстрый доступ / Другое · Тест утечек", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «Домен»", old: "Управление · добавить домен", new: "Дом · плитки", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «Гость»", old: "Модули · гостевая сеть", new: "Дом · плитки / Другое · Wi-Fi и гость", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «Режим отъезда»", old: "Обзор · карточка", new: "Дом · карточка и плитка «Отъезд»", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «Авто-доктор»", old: "Обзор · карточка", new: "Дом · карточка и плитка «Доктор»", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «qBittorrent»", old: "Обзор · плитки", new: "Медиа · Загрузки (или плитка «Торренты»)", status: .moved),
            ParityItem(group: "Дом", title: "Плитка «Экран ПК»", old: "Обзор · плитки", new: "Дом · Быстрый доступ → Пульт ПК", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «Таймер сна»", old: "Обзор · плитки", new: "Медиа · Таймер сна (или плитка «Сон»)", status: .moved),
            ParityItem(group: "Дом", title: "Плитка «VLESS»", old: "Обзор · плитки", new: "Дом · Быстрый доступ → Доступ с улицы", status: .ready),
            ParityItem(group: "Дом", title: "Кнопка «Живые логи»", old: "Обзор · тулбар", new: "Дом · иконка в тулбаре / Другое · Живые логи", status: .ready),
            ParityItem(group: "Дом", title: "Кнопка «Обновить»", old: "Обзор · тулбар", new: "Дом · тулбар и pull-to-refresh", status: .ready),
            ParityItem(group: "Дом", title: "Здоровье роутера (CPU, SSD, LED)", old: "Обзор · карточка", new: "Дом · карточка «Роутер»", status: .ready),
            ParityItem(group: "Дом", title: "Память роутера (МБ и %)", old: "Роутер · «Свободно RAM»", new: "Дом · карточка «Роутер» + ПК · плитка RAM", status: .ready),
            ParityItem(group: "Дом", title: "Статус роутера: RAM, Swap, CPU, uptime, службы", old: "Роутер · статус (3 тапа)", new: "Дом · карточка «Роутер»", status: .ready),
            ParityItem(group: "Дом", title: "Плитка «С улицы»: жив ли туннель", old: "Обзор · плитка", new: "Дом · плитка по proxy_doctor.cf", status: .ready),
            ParityItem(group: "Дом", title: "Настраиваемые быстрые плитки (до шести)", old: "Обзор · ряд плиток", new: "Дом · «Быстрый доступ» читает v424_quick_tiles", status: .ready),
            ParityItem(group: "Дом", title: "«Лимит кэша», а не занятая память", old: "Обзор · шапка", new: "Дом · шапка («лимит кэша»)", status: .ready),
            ParityItem(group: "Дом", title: "Графики за 24 часа", old: "Обзор · графики", new: "Дом · «За сутки» / Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "Выбор периода статистики", old: "Обзор · период", new: "Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "Метрики запросов", old: "Обзор · плитки метрик", new: "Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "Часовой график активности", old: "Обзор · график", new: "Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "Топ клиентов", old: "Обзор · топ-5", new: "Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "Топ заблокированных", old: "Обзор · топ", new: "Дом · «За сутки» / Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "Топ доменов", old: "Обзор · топ", new: "Вся статистика", status: .ready),
            ParityItem(group: "Дом", title: "История температуры и CPU", old: "Обзор · графики", new: "Дом · карточка «Роутер» / Другое · Метрики 24 ч", status: .ready),

            // ЖУРНАЛ
            ParityItem(group: "Журнал", title: "Журнал запросов Flint 4", old: "Журнал", new: "Журнал · Flint 4", status: .moved),
            ParityItem(group: "Журнал", title: "Детали запроса", old: "Журнал · карточка", new: "Журнал · Flint 4 и Все · карточка", status: .moved),
            ParityItem(group: "Журнал", title: "Блокировка / разрешение из строки", old: "Журнал · свайп", new: "Журнал · свайп и карточка", status: .ready),
            ParityItem(group: "Журнал", title: "Иконки доменов", old: "Журнал · лента", new: "Журнал · лента", status: .ready),
            ParityItem(group: "Журнал", title: "Поиск по журналу", old: "Журнал · поиск", new: "Журнал · поиск", status: .ready),
            ParityItem(group: "Журнал", title: "Фильтр по устройству", old: "Обзор · топ клиентов", new: "Журнал · «Все устройства»", status: .ready),
            ParityItem(group: "Журнал", title: "Журнал NextDNS", old: "NextDNS · Журнал", new: "Журнал · NextDNS", status: .moved),
            ParityItem(group: "Журнал", title: "Единая лента источников", old: "не было", new: "Журнал · Все", status: .ready),
            ParityItem(group: "Журнал", title: "Журнал Wi-Fi (подключения hostapd)", old: "не было", new: "Журнал · Wi-Fi (кто в Wi-Fi и лента)", status: .ready),
            ParityItem(group: "Журнал", title: "Лента «С улицы»", old: "Другое · Доступ с улицы", new: "Журнал · С улицы", status: .ready),
            ParityItem(group: "Журнал", title: "Фильтры «С улицы»: :443, TCP, 5 минут, блок", old: "не было", new: "Журнал · С улицы · фильтры", status: .ready),
            ParityItem(group: "Журнал", title: "«Почему так?» по домену", old: "Журнал · меню", new: "Журнал · меню строки (Все и Flint 4)", status: .ready),
            ParityItem(group: "Журнал", title: "Маршрут в 1 тап", old: "Журнал · меню", new: "Журнал · меню строки (Все и Flint 4)", status: .ready),
            ParityItem(group: "Журнал", title: "Временное разрешение на 15 минут", old: "Журнал · меню", new: "Журнал · карточка запроса", status: .ready),
            ParityItem(group: "Журнал", title: "Маршрут и реальный выходной IP в карточке", old: "не было", new: "Журнал · карточка запроса: «Маршрут» и «Выходной IP» (cgi-bin/route_map)", status: .ready),
            ParityItem(group: "Журнал", title: "Даты, «ещё 500», правило в общей ленте", old: "Журнал · Flint 4", new: "Журнал · Все: чипы дат, «Показать ещё 500», правило", status: .ready),
            ParityItem(group: "Журнал", title: "Чип источника записи с числом", old: "не было", new: "Журнал · Все: чипы «Flint 4 N · NextDNS M»", status: .ready),

            // СЕТЬ
            ParityItem(group: "Сеть", title: "Клиенты AdGuard Home", old: "Устройства", new: "Другое · Устройства (V5: поиск, карточка, журнал)", status: .ready),
            ParityItem(group: "Сеть", title: "Имена устройств", old: "Устройства · имена", new: "Другое · Устройства (имя с роутера в строке и карточке)", status: .ready),
            ParityItem(group: "Сеть", title: "Cloudflare IP из устройств", old: "Устройства · лист", new: "Другое · Доступ с улицы", status: .moved),
            ParityItem(group: "Сеть", title: "Устройства роутера", old: "Модули · устройства", new: "Другое · Устройства роутера", status: .moved),
            ParityItem(group: "Сеть", title: "Гостевая сеть", old: "Модули · гость", new: "Другое · Wi-Fi и гость", status: .moved),
            ParityItem(group: "Сеть", title: "Радар соединений", old: "Модули · радар", new: "Другое · Радар соединений", status: .moved),
            ParityItem(group: "Сеть", title: "Открытые порты", old: "Модули · порты", new: "Другое · Открытые порты", status: .moved),
            ParityItem(group: "Сеть", title: "Порты, MAC и диск SSD", old: "Управление · порты", new: "Другое · Порты и кабель", status: .moved),
            ParityItem(group: "Сеть", title: "Tailscale: узлы и ключи", old: "Модули · Tailscale", new: "Другое · Tailscale", status: .moved),
            ParityItem(group: "Сеть", title: "Сервисы OpenClash и «почему так»", old: "Модули · сервисы", new: "Другое · Узлы и маршруты (V5, с пингом и доктором)", status: .ready),
            ParityItem(group: "Сеть", title: "Пульт ПК", old: "Модули · ПК", new: "Другое · Пульт ПК", status: .moved),
            ParityItem(group: "Сеть", title: "Экран ПК (VNC)", old: "Модули · ПК · экран", new: "Другое · Пульт ПК → «Экран»", status: .moved),
            ParityItem(group: "Сеть", title: "SSH-терминал", old: "Модули · SSH", new: "Другое · SSH-терминал", status: .moved),
            ParityItem(group: "Сеть", title: "Скорость сети и замер Wi-Fi", old: "Модули · скорость", new: "Другое · Скорость сети", status: .moved),
            ParityItem(group: "Сеть", title: "Проверка сети и утечек", old: "Модули · проверка", new: "Другое · Проверка сети / Тест утечек", status: .moved),
            ParityItem(group: "Сеть", title: "Температура 24 ч", old: "Модули · температура", new: "Другое · Температура 24 ч", status: .moved),
            ParityItem(group: "Сеть", title: "Счётчик «Клиенты AdGuard Home»", old: "Устройства · «Онлайн сейчас»", new: "Другое · строка клиентов (client.onlineDevices)", status: .ready),
            ParityItem(group: "Сеть", title: "Предзагрузка значений строк-хабов", old: "Модули · бейджи", new: "Сеть и Медиа: ПК, узлы, радар, SSD, загрузки", status: .ready),
            ParityItem(group: "Сеть", title: "Метрики 24 ч: RAM, SSD, °C, CPU", old: "Обзор · графики", new: "Другое · Метрики 24 ч (мин/сред/макс)", status: .ready),
            ParityItem(group: "Сеть", title: "Диагностика и обновления", old: "Модули · диагностика", new: "Другое · Диагностика", status: .moved),
            ParityItem(group: "Сеть", title: "Живые логи роутера", old: "Роутер · логи", new: "Другое · Живые логи", status: .moved),
            ParityItem(group: "Сеть", title: "Починить сайт", old: "Роутер · статус", new: "Другое · Починить сайт", status: .moved),
            ParityItem(group: "Сеть", title: "Бэкапы конфигов", old: "Модули · бэкапы", new: "Другое · Бэкапы конфигов", status: .moved),
            ParityItem(group: "Ещё", title: "Слепки конфигов и откат", old: "только терминал: rollback.sh", new: "Другое · Защита · Слепки и восстановление", status: .ready),
            ParityItem(group: "Сеть", title: "Каталог блоклистов", old: "Модули · блоклисты", new: "Другое · Каталог блоклистов", status: .moved),
            ParityItem(group: "Сеть", title: "Маршрут дом / Tailscale", old: "Управление · маршрут", new: "Дом и Другое · бейдж маршрута", status: .moved),

            // ЕЩЁ
            ParityItem(group: "Ещё", title: "Тема, акцент и цвета", old: "Управление · оформление", new: "Другое · Оформление", status: .moved),
            ParityItem(group: "Ещё", title: "Временный белый список", old: "Управление · карточка", new: "Другое · Временные разрешения", status: .ready),
            ParityItem(group: "Ещё", title: "«Временные разрешения» видны всегда", old: "Управление · карточка", new: "Другое · строка со счётчиком (в том числе «0»)", status: .ready),
            ParityItem(group: "Ещё", title: "Параметры DNS и кэша", old: "Управление · DNS", new: "Другое · Фильтры и правила (V5)", status: .ready),
            ParityItem(group: "Ещё", title: "Счётчики правил", old: "Управление · счётчики", new: "Другое · Фильтры и правила (V5, плитки сверху)", status: .ready),
            ParityItem(group: "Ещё", title: "Списки блокировок", old: "Управление · списки", new: "Другое · Фильтры и правила (V5)", status: .ready),
            ParityItem(group: "Ещё", title: "Свои правила", old: "Управление · правила", new: "Другое · Фильтры и правила (V5, поиск и корзина)", status: .ready),
            ParityItem(group: "Ещё", title: "Корзина удалённых правил", old: "Управление · корзина", new: "Другое · Фильтры и правила (V5, раскрывается)", status: .ready),
            ParityItem(group: "Ещё", title: "Уведомления", old: "Управление · уведомления", new: "Другое · Уведомления", status: .ready),
            ParityItem(group: "Ещё", title: "Сброс кэша иконок", old: "Управление · кэш", new: "Другое · Защита", status: .ready),
            ParityItem(group: "Ещё", title: "Сброс статистики AGH", old: "Управление · обслуживание", new: "Другое · Защита", status: .ready),
            ParityItem(group: "Ещё", title: "Face ID и экран блокировки", old: "Управление · безопасность", new: "Другое · Приложение", status: .ready),
            ParityItem(group: "Ещё", title: "DNS-перезаписи", old: "Управление · перезаписи", new: "Другое · DNS-перезаписи (V5) и внутри «Фильтров»", status: .ready),
            ParityItem(group: "Ещё", title: "Подключение и выход", old: "Управление · подключение", new: "Другое · Источники → экран «Подключение»", status: .ready),
            ParityItem(group: "Ещё", title: "О приложении и версия", old: "Управление · о приложении", new: "Другое · О приложении", status: .ready),
            ParityItem(group: "Ещё", title: "Настройка быстрых плиток", old: "Обзор · плитки · шестерёнка", new: "Другое · Быстрые плитки (и шестерёнка на гриде «Дома»)", status: .ready),
            ParityItem(group: "Ещё", title: "Классический интерфейс (откат)", old: "не было", new: "Другое · Приложение", status: .ready),
            ParityItem(group: "Ещё", title: "Карта переноса", old: "не было", new: "Другое · О приложении", status: .ready),
            ParityItem(group: "Ещё", title: "События дома", old: "Модули · диагностика", new: "Другое · События дома", status: .moved),

            // РОУТЕР
            ParityItem(group: "Роутер", title: "Статус роутера", old: "Роутер · статус", new: "Другое · Полный экран «Роутер»", status: .moved),
            ParityItem(group: "Роутер", title: "OpenClash: группы и правила", old: "Роутер · OpenClash", new: "Другое · Узлы и маршруты (V5, правила и пинг)", status: .ready),
            ParityItem(group: "Роутер", title: "Xray: узлы и подписка", old: "Роутер · Xray", new: "Другое · Узлы и маршруты", status: .moved),
            ParityItem(group: "Роутер", title: "Пресеты дома (1 тап)", old: "Роутер · сценарии", new: "Другое · Узлы и маршруты (карточка сценариев V5)", status: .ready),
            ParityItem(group: "Роутер", title: "SQM: приоритет трафика", old: "Роутер · SQM", new: "Другое · Полный экран «Роутер»", status: .moved),
            ParityItem(group: "Роутер", title: "Торренты qBittorrent", old: "Роутер · торренты", new: "Медиа · Загрузки", status: .moved),
            ParityItem(group: "Роутер", title: "Поиск раздач и магниты", old: "Модули · поиск", new: "Медиа · Поиск раздач", status: .moved),
            ParityItem(group: "Роутер", title: "Лимит скорости и очистка", old: "Роутер · торренты", new: "Медиа · Загрузки", status: .moved),
            ParityItem(group: "Роутер", title: "Медиа-блок SSD", old: "Роутер · медиа", new: "Медиа", status: .ready),
            ParityItem(group: "Роутер", title: "Ребут и опасные действия", old: "Роутер · статус", new: "Другое · Полный экран «Роутер»", status: .moved),
            ParityItem(group: "Роутер", title: "Внешний IP и пинг", old: "Роутер · статус", new: "Другое · Порты и кабель", status: .moved),
            ParityItem(group: "Роутер", title: "Wi-Fi карточка", old: "Роутер · Wi-Fi", new: "Другое · Wi-Fi и гость", status: .moved),
            ParityItem(group: "Роутер", title: "Сетка из 17 модулей", old: "Роутер · модули", new: "Дом / Журнал / Медиа / Другое", status: .ready),

            // МЕДИА
            ParityItem(group: "Медиа", title: "Полный плеер", old: "Мини-плеер → лист", new: "Медиа · Полный плеер", status: .moved),
            ParityItem(group: "Медиа", title: "Мини-плеер поверх вкладок", old: "поверх всех вкладок", new: "поверх всех вкладок", status: .ready),
            ParityItem(group: "Медиа", title: "Музыка Navidrome", old: "Модули · музыка", new: "Медиа · Музыка", status: .moved),
            ParityItem(group: "Медиа", title: "Настройки плеера", old: "Плеер · настройки", new: "Медиа · Полный плеер", status: .moved),
            ParityItem(group: "Медиа", title: "Эквалайзер", old: "Плеер · эквалайзер", new: "Медиа · Полный плеер", status: .moved),
            ParityItem(group: "Медиа", title: "Офлайн-кэш", old: "Модули · музыка/файлы", new: "Медиа · Офлайн-кэш", status: .moved),
            ParityItem(group: "Медиа", title: "Файлы SSD", old: "Модули · файлы", new: "Медиа · Файлы SSD", status: .moved),
            ParityItem(group: "Медиа", title: "Статистика прослушиваний", old: "Музыка · статистика", new: "Медиа · Статистика прослушиваний", status: .moved),
            ParityItem(group: "Медиа", title: "Таймер сна", old: "Обзор · плитка", new: "Медиа · Таймер сна", status: .moved),

            // NEXTDNS
            ParityItem(group: "NextDNS", title: "Обзор профиля", old: "NextDNS · Обзор", new: "Другое · NextDNS", status: .moved),
            ParityItem(group: "NextDNS", title: "Журнал профиля", old: "NextDNS · Журнал", new: "Журнал · NextDNS", status: .moved),
            ParityItem(group: "NextDNS", title: "Списки профиля", old: "NextDNS · Списки", new: "Другое · NextDNS · списки", status: .moved),
            ParityItem(group: "NextDNS", title: "Настройки профиля", old: "NextDNS · Настройки", new: "Другое · NextDNS · настройки", status: .moved),
            ParityItem(group: "NextDNS", title: "Импорт из GitHub", old: "NextDNS · импорт", new: "Другое · NextDNS · импорт", status: .moved),
            ParityItem(group: "NextDNS", title: "Встроенные списки", old: "NextDNS · списки", new: "Другое · NextDNS · списки", status: .moved),

            // ПРИЛОЖЕНИЕ
            ParityItem(group: "Приложение", title: "Логин и конфиг", old: "Экран входа", new: "Дом при выходе / Другое · Источники", status: .moved),
            ParityItem(group: "Приложение", title: "RouteManager: дом ↔ Tailscale", old: "Автоматически", new: "Бейдж маршрута на «Доме» и «Другое»", status: .moved),
            ParityItem(group: "Приложение", title: "Тема Glass и Aurora", old: "Везде", new: "Везде, те же компоненты", status: .ready),
            ParityItem(group: "Приложение", title: "Haptics", old: "Везде", new: "Везде", status: .ready),
            ParityItem(group: "Приложение", title: "Живой опрос экрана", old: "ContentView · 4 с", new: "ContentView · 4 с (только на «Доме»)", status: .ready),
            ParityItem(group: "Журнал", title: "Шапка журнала: источники, Live и поиск", old: "вкладки источников", new: "Журнал · шапка: чипы с числами, Live, поиск, общий ряд фильтров", status: .ready),
            ParityItem(group: "Журнал", title: "Полная карточка запроса в общей ленте", old: "Журнал · только Flint 4", new: "Журнал · Все: тип, протокол, мс, upstream, кэш, ответы и TTL, трекер", status: .ready),
            ParityItem(group: "Сеть", title: "Пинг узлов и выбор узла", old: "Роутер · OpenClash · узлы", new: "Другое · Узлы и маршруты: «Пропинговать все» и V5-лист выбора узла", status: .ready),
            ParityItem(group: "Журнал", title: "Маршрут домена в стиле V5", old: "Журнал · меню → старый лист", new: "Журнал и «Устройства» · V5-лист маршрута домена", status: .ready),

            // BUILD 44: четыре вкладки, устройства в журнале и «С улицы» в стиле Flint 4
            ParityItem(group: "Приложение", title: "Четыре вкладки: «Другое»", old: "пять вкладок: Сеть + Ещё", new: "Дом · Журнал · Медиа · Другое (43 пункта в пяти секциях)", status: .ready),
            ParityItem(group: "Журнал", title: "Источник «Устройства» в журнале", old: "не было", new: "Журнал · Устройства: все устройства одной лентой с общим счётчиком", status: .ready),
            ParityItem(group: "Журнал", title: "Карточка устройства из строки запроса", old: "Устройства · карточка", new: "Журнал · тап по имени устройства (Flint 4, Все, С улицы)", status: .ready),
            ParityItem(group: "Журнал", title: "Подробный экран устройства", old: "Устройства · карточка", new: "Журнал · устройство: статус, IP/MAC/протокол, запросы, блокировки, топ-домены, личный журнал", status: .ready),
            ParityItem(group: "Журнал", title: "«С улицы» в стиле Flint 4", old: "Сеть · Доступ с улицы · лента", new: "Журнал · карточки и бланки как Flint 4, время в поясе iPhone", status: .ready),

            // BUILD 45: единый журнал всех устройств, localhost → клиент с улицы
            ParityItem(group: "Журнал", title: "Один пикер «Все устройства» вместо полосы источников", old: "Журнал · чипы источников и отдельное окно «С улицы»", new: "Журнал · кнопка-пикер в шапке, одна лента", status: .ready),
            ParityItem(group: "Журнал", title: "Все устройства в одном пикере", old: "Журнал · Устройства (только Flint 4 и NextDNS)", new: "Журнал · «Все устройства»: домашние, NextDNS и входы с улицы с бейджами и счётчиками", status: .ready),
            ParityItem(group: "Журнал", title: "Запросы localhost привязаны к клиенту с улицы", old: "Журнал · устройство «localhost»", new: "Журнал · «My iPhone xhttp улица»: записи AGH с localhost и соединения xray_sr без дублей", status: .ready),
            ParityItem(group: "Другое", title: "Журнал Wi-Fi доступен из «Другое»", old: "Журнал · чип «Wi-Fi»", new: "Другое · Дом → «Журнал Wi-Fi»", status: .ready),
            ParityItem(group: "Другое", title: "Журнал NextDNS доступен из «Другое»", old: "Журнал · чип «NextDNS»", new: "Другое · Диагностика и NextDNS → «NextDNS · журнал»", status: .ready),
            ParityItem(group: "Журнал", title: "Любая дата в фильтре журнала (календарь)", old: "Журнал · только «Сегодня» и «Вчера»", new: "Журнал · чип «Дата» с календарём: любое число в чипе («10.12»)", status: .ready),
            ParityItem(group: "Журнал", title: "Журнал за выбранный прошлый день с роутера", old: "Журнал · последние 500 записей AGH", new: "Журнал · журнал дня с роутера (older_than) и кнопка «Загрузить глубже»", status: .ready),
            ParityItem(group: "Журнал", title: "Ряд фильтров не обрезается слева", old: "Журнал · чип «Все события» обрезан («ытия»)", new: "Журнал · ряд фильтров под заголовком, всегда с начала", status: .ready),
            ParityItem(group: "Медиа", title: "Съёмка фото прямо на SSD", old: "не было (только «Фото с iPhone» из галереи)", new: "Файлы SSD · «+» → «Снять фото»: камера, файл сразу в очередь на SSD", status: .ready),
            ParityItem(group: "Медиа", title: "Съёмка видео на SSD", old: "не было", new: "Файлы SSD · «+» → «Снять видео»: 4K или 1080p, до 20 минут, звук с микрофона", status: .ready),
            ParityItem(group: "Медиа", title: "Большие файлы на SSD без потерь", old: "Файлы · загрузка до 12 МБ кусками по 48 КБ", new: "Очередь: куски на SSD роутера, продолжение с места обрыва после закрытия приложения", status: .ready)
        ]
    }
}
