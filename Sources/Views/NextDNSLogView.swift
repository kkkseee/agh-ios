import SwiftUI

struct NextDNSLogView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    /// v5.2.2: из «Другое → NextDNS · журнал» экран открывается шторкой,
    /// и ей нужна кнопка «Закрыть». В классическом интерфейсе — вкладка без неё.
    var showsCloseButton = false
    @State private var selected: NextDNSLogItem?
    @State private var showDatePicker = false
    @State private var pickedDate = Date()
    /// Живой режим: включён сразу, кнопка Live/Пауза в тулбаре.
    @State private var isLive = true

    /// Смена любого из этих значений перезапускает цикл опроса,
    /// а уход с вкладки или в фон — останавливает его.
    private var liveKey: String {
        "\(isLive)-\(scenePhase == .active)-\(nextdns.selectedTab)"
    }

    var body: some View {
        NavigationStack {
            List {
                filtersRow

                if nextdns.displayedLogs.isEmpty && !nextdns.isLoadingLogs {
                    Text(emptyText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }

                ForEach(nextdns.displayedLogs) { item in
                    Button {
                        selected = item
                    } label: {
                        logRow(item)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if item.id == nextdns.displayedLogs.last?.id {
                            Task { await nextdns.loadMoreLogs() }
                        }
                    }
                }

                if nextdns.isLoadingLogs {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .miniPlayerInset()
            .searchable(text: $nextdns.logSearch, prompt: "Домен или дата: 28.11")
            .onSubmit(of: .search) {
                Task { await nextdns.applyLogSearch() }
            }
            .navigationTitle("Журнал NextDNS")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    liveButton
                }
                if showsCloseButton {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Показывать все DNS-запросы", isOn: Binding(
                            get: { nextdns.logRaw },
                            set: { v in
                                nextdns.logRaw = v
                                Task { await nextdns.resetAndLoadLogs() }
                            }
                        ))
                        if nextdns.logDevice != nil {
                            Button("Сбросить фильтр устройства") {
                                nextdns.logDevice = nil
                                Task { await nextdns.resetAndLoadLogs() }
                            }
                        }
                        if !nextdns.devices.isEmpty {
                            Divider()
                            Section("Устройство") {
                                ForEach(nextdns.devices) { d in
                                    Button(d.displayName) {
                                        nextdns.logDevice = d.id
                                        Task { await nextdns.resetAndLoadLogs() }
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await nextdns.resetAndLoadLogs() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Обновить журнал")
                }
            }
            .refreshable { await nextdns.resetAndLoadLogs() }
            .task(id: liveKey) {
                guard isLive, scenePhase == .active, nextdns.selectedTab == 1 else { return }
                if nextdns.logs.isEmpty {
                    await nextdns.refreshLogsLive()
                }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if Task.isCancelled { break }
                    guard isLive, scenePhase == .active, nextdns.selectedTab == 1 else { break }
                    await nextdns.refreshLogsLive()
                }
            }
            .onChange(of: scenePhase) { phase in
                // Вернулись из фона — сразу подтянуть свежие записи.
                if phase == .active, isLive, nextdns.selectedTab == 1 {
                    Task { await nextdns.refreshLogsLive() }
                }
            }
            .sheet(item: $selected) { item in
                NextDNSDomainDetailView(item: item)
                    .environmentObject(nextdns)
            }
            .sheet(isPresented: $showDatePicker) {
                datePickerSheet
            }
        }
    }

    private var emptyText: String {
        if let err = nextdns.lastError, nextdns.logs.isEmpty { return err }
        let searchIsEmpty = nextdns.logSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if nextdns.logDateFilter != .all {
            return searchIsEmpty
                ? "За \(nextdns.logDateFilter.inPhrase) записей нет"
                : "За \(nextdns.logDateFilter.inPhrase) записей с таким поиском нет"
        }
        if !nextdns.logs.isEmpty {
            return "В загруженных записях нет такой даты"
        }
        return "Записей нет. Проверь, что в профиле включён журнал запросов."
    }

    private var datePickerSheet: some View {
        NavigationStack {
            List {
                DatePicker("День журнала", selection: $pickedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)

                if let range = NextDNSLogDateFilter.day(pickedDate).utcRange() {
                    Section {
                        LabeledContent("С", value: range.from)
                        LabeledContent("По", value: range.to)
                    } header: {
                        Text("Запрос к NextDNS")
                    } footer: {
                        Text("Сутки считаются по часовому поясу iPhone, а в NextDNS уходят в UTC.")
                    }
                }
            }
            .navigationTitle("Журнал за день")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { showDatePicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Показать") {
                        let day = NextDNSLogDateFilter.day(pickedDate)
                        showDatePicker = false
                        setDateFilter(day)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func setDateFilter(_ filter: NextDNSLogDateFilter) {
        Task { await nextdns.setLogDateFilter(filter) }
    }

    private var customDay: Date? {
        if case .day(let day) = nextdns.logDateFilter { return day }
        return nil
    }

    private func dateChip(_ title: String, active: Bool, icon: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let icon = icon {
                    Image(systemName: icon).font(.caption2)
                }
                Text(title)
                    .font(.caption.weight(active ? .semibold : .regular))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                active ? Color.accentColor.opacity(0.20) : Color.secondary.opacity(0.12),
                in: Capsule()
            )
            .foregroundStyle(active ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var filtersRow: some View {
        VStack(spacing: 8) {
            Picker("Статус", selection: Binding(
                get: { nextdns.logFilter },
                set: { v in
                    nextdns.logFilter = v
                    Task { await nextdns.resetAndLoadLogs() }
                }
            )) {
                ForEach(NextDNSLogFilter.allCases) { f in
                    Text(f.title).tag(f)
                }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    dateChip("Все даты", active: nextdns.logDateFilter == .all) {
                        setDateFilter(.all)
                    }
                    dateChip("Сегодня", active: nextdns.logDateFilter == .today) {
                        setDateFilter(.today)
                    }
                    dateChip("Вчера", active: nextdns.logDateFilter == .yesterday) {
                        setDateFilter(.yesterday)
                    }
                    if let day = customDay {
                        dateChip(nextdns.logDateFilter.title, active: true, icon: "calendar") {
                            pickedDate = day
                            showDatePicker = true
                        }
                    } else {
                        dateChip("Выбрать дату", active: false, icon: "calendar") {
                            pickedDate = Date()
                            showDatePicker = true
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 6) {
                if let deviceID = nextdns.logDevice {
                    let name = nextdns.devices.first { $0.id == deviceID }?.displayName ?? deviceID
                    Label(name, systemImage: "desktopcomputer")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.18), in: Capsule())
                }
                if nextdns.logRaw {
                    Text("raw").font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                }
                Spacer()
                if isLive {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("live")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.green)
                }
                Text("\(nextdns.displayedLogs.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .listRowBackground(Color.clear)
    }

    /// Кнопка живого режима — такая же, как на экране «Обзор» NextDNS.
    private var liveButton: some View {
        Button {
            isLive.toggle()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isLive ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(isLive ? "Live" : "Пауза")
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                (isLive ? Color.green : Color.secondary).opacity(0.16),
                in: Capsule()
            )
        }
        .tint(isLive ? .green : .secondary)
        .accessibilityLabel(isLive ? "Живой режим включён, нажми, чтобы поставить на паузу" : "Живой режим на паузе, нажми, чтобы включить")
    }

    private func logRow(_ item: NextDNSLogItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color(for: item.status))
                    .frame(width: 8, height: 8)
                DomainIconView(domain: item.root ?? item.domain, size: 20)
                Text(item.domain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text(item.formattedTime)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let device = item.displayDevice {
                    Text(device)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(item.protocolName ?? "DNS")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if item.isBlocked {
                    Text(item.statusTitle)
                        .font(.caption2.bold())
                        .foregroundStyle(.red)
                } else if item.status == "allowed" {
                    Text(item.statusTitle)
                        .font(.caption2.bold())
                        .foregroundStyle(.green)
                }
            }
            if let reason = item.reasonNames.first, item.isBlocked {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    /// Как в журнале Flint 4: всё прошедшее — зелёное, блок — красный, ошибка — оранжевая.
    private func color(for status: String) -> Color {
        switch status {
        case "blocked": return .red
        case "allowed": return .green
        case "error": return .orange
        default: return .green
        }
    }
}

// MARK: - Карточка домена

struct NextDNSDomainDetailView: View {
    let item: NextDNSLogItem
    @EnvironmentObject var nextdns: NextDNSClient
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    @State private var messageIsError = false

    var body: some View {
        NavigationStack {
            List {
                Section("Домен") {
                    detailRow("Домен", item.domain)
                    if let root = item.root, !root.isEmpty, root != item.domain {
                        detailRow("Корень", root)
                    }
                    if let tracker = item.tracker, !tracker.isEmpty {
                        detailRow("Трекер", tracker)
                    }
                    detailRow("Статус", item.statusTitle)
                    detailRow("Время", item.formattedDateTime)
                    if let p = item.protocolName, !p.isEmpty {
                        detailRow("Протокол", p)
                    }
                    if let ip = item.clientIp, !ip.isEmpty {
                        detailRow("IP клиента", ip)
                    }
                    if let device = item.displayDevice {
                        detailRow("Устройство", device)
                    }
                }

                if !item.reasonNames.isEmpty {
                    Section("Причины") {
                        ForEach(item.reasonNames, id: \.self) { name in
                            Text(name).font(.footnote)
                        }
                    }
                }

                Section {
                    if nextdns.isDenied(item.domain) {
                        Button(role: .destructive) {
                            perform { await nextdns.remove(item.domain, from: .denylist) }
                        } label: {
                            Label("Убрать из чёрного списка", systemImage: "minus.circle")
                        }
                    } else {
                        Button {
                            perform { await nextdns.add(item.domain, to: .denylist) }
                        } label: {
                            Label("Заблокировать домен", systemImage: "hand.raised.fill")
                        }
                        .tint(.red)
                    }

                    if let root = item.root, !root.isEmpty, root != item.domain {
                        if nextdns.isDenied(root) {
                            Button(role: .destructive) {
                                perform { await nextdns.remove(root, from: .denylist) }
                            } label: {
                                Label("Убрать \(root) из чёрного списка", systemImage: "minus.circle")
                            }
                        } else {
                            Button {
                                perform { await nextdns.add(root, to: .denylist) }
                            } label: {
                                Label("Заблокировать корень \(root)", systemImage: "hand.raised.fill")
                            }
                            .tint(.red)
                        }
                    }

                    if nextdns.isAllowed(item.domain) {
                        Button(role: .destructive) {
                            perform { await nextdns.remove(item.domain, from: .allowlist) }
                        } label: {
                            Label("Убрать из белого списка", systemImage: "minus.circle")
                        }
                    } else {
                        Button {
                            perform { await nextdns.add(item.domain, to: .allowlist) }
                        } label: {
                            Label("Разрешить домен", systemImage: "checkmark.shield")
                        }
                        .tint(.green)
                    }

                    if busy {
                        HStack {
                            ProgressView()
                            Text("Применяю...").font(.footnote).foregroundStyle(.secondary)
                        }
                    }

                    if let message = message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(messageIsError ? .red : .green)
                    }
                } header: {
                    Text("Действия")
                } footer: {
                    Text("Заблокированный домен попадёт в Denylist профиля NextDNS, разрешённый — в Allowlist. Правила действуют на все поддомены.")
                }
            }
            .navigationTitle("Запрос")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .multilineTextAlignment(.trailing)
        }
    }

    private func perform(_ action: @escaping () async -> String?) {
        busy = true
        message = nil
        Task {
            let err = await action()
            busy = false
            if let err = err {
                message = err
                messageIsError = true
            } else {
                message = "Готово — списки профиля обновлены"
                messageIsError = false
            }
        }
    }
}
