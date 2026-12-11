import SwiftUI

/// Обёртка для `.sheet(item:)` с доменом маршрута.
struct RouteDomainTarget: Identifiable {
    let domain: String
    var id: String { domain }
}

enum LogDateFilter: String, CaseIterable, Identifiable {
    case all
    case today
    case yesterday

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .today: return "Сегодня"
        case .yesterday: return "Вчера"
        }
    }

    func matches(_ date: Date?) -> Bool {
        guard let date else { return self == .all }
        let cal = Calendar.current
        switch self {
        case .all:
            return true
        case .today:
            return cal.isDateInToday(date)
        case .yesterday:
            return cal.isDateInYesterday(date)
        }
    }
}

/// «Все · Заблокированные · Обычные» — как в NextDNS.
enum LogKind: String, CaseIterable, Identifiable {
    case all
    case blocked
    case normal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .blocked: return "Заблокированные"
        case .normal: return "Обычные"
        }
    }
}

struct WhyDomain: Identifiable {
    let id = UUID()
    let domain: String
}

/// v5.2.1: все шторки журнала Flint 4 — через одно значение. Раньше было три
/// `.sheet(item:)`, добавление четвёртого (карточка устройства) на iOS 27
/// ломает остальные.
private enum QueryLogSheet: Identifiable {
    case details(QueryLogItem)
    case why(String)
    case route(String)
    case device(V5JournalDevice)

    var id: String {
        switch self {
        case .details(let item): return "details|\(item.id)"
        case .why(let domain): return "why|\(domain)"
        case .route(let domain): return "route|\(domain)"
        case .device(let device): return "device|\(device.id)"
        }
    }
}

struct QueryLogView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var searchText = ""
    @State private var kind: LogKind = .all
    @State private var isLive = true
    @State private var dateFilter: LogDateFilter = .all
    @State private var toast: String?
    /// v5.2.1: один лист на всё окно — карточка запроса, «почему так»,
    /// маршрут и карточка устройства. Раньше было три `.sheet(item:)`,
    /// а четвёртый на iOS 27 уже не открылся бы.
    @State private var sheet: QueryLogSheet?

    private var accent: Color {
        theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49)
    }

    private var filtered: [QueryLogItem] {
        client.queryLog.filter { item in
            if let ipFilter = client.logClientFilterIP, !ipFilter.isEmpty {
                let nameFilter = client.logClientFilterName ?? ""
                if item.client != ipFilter && (nameFilter.isEmpty || client.displayName(for: item) != nameFilter) {
                    return false
                }
            }
            if !dateFilter.matches(item.queryDate) { return false }
            switch kind {
            case .all: break
            case .blocked: if !item.isBlocked { return false }
            case .normal: if item.isBlocked { return false }
            }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return item.question.name.lowercased().contains(q)
                    || client.displayName(for: item).lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let ipFilter = client.logClientFilterIP {
                    HStack(spacing: 8) {
                        Image(systemName: "desktopcomputer")
                            .foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(client.logClientFilterName ?? ipFilter)
                                .font(.subheadline.weight(.semibold))
                            Text("Живой журнал устройства · \(ipFilter)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Все") {
                            Haptics.tap()
                            client.clearLogClientFilter()
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(accent)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }

                chipsRow
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 6, trailing: 12))

                Picker("Фильтр", selection: $kind) {
                    ForEach(LogKind.allCases) { k in
                        Text(k.title).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                HStack(spacing: 6) {
                    PulseDot(color: isLive ? .green : .secondary, size: 6)
                    Text("\(filtered.count) записей · загружено \(client.queryLog.count)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if kind == .normal {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("только незаблокированные")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))

                ForEach(filtered) { item in
                    // v5.2.1: тап по строке — карточка запроса, тап по имени
                    // устройства — карточка устройства (как в общей ленте).
                    QueryLogRow(item: item,
                                clientName: client.displayName(for: item),
                                filterName: ruleLabel(for: item),
                                accent: accent,
                                onDevice: {
                                    Haptics.tap()
                                    sheet = .device(V5JournalDevices.home(ip: item.client,
                                                                          name: client.displayName(for: item),
                                                                          client: client,
                                                                          tools: tools))
                                })
                    .contentShape(Rectangle())
                    .onTapGesture {
                        Haptics.tap()
                        sheet = .details(item)
                    }
                    .onAppear {
                        if item.id == filtered.last?.id {
                            Task { await client.loadMoreQueryLog() }
                        }
                    }
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = item.question.name
                            Haptics.success()
                            flash("Домен скопирован")
                        } label: {
                            Label("Скопировать домен", systemImage: "doc.on.doc")
                        }
                        Button {
                            Haptics.select()
                            Task { await client.toggleBlockDomain(item.question.name, block: false) }
                            flash("Добавлено в белый список")
                        } label: {
                            Label("В белый список", systemImage: "checkmark.shield")
                        }
                        Button {
                            Haptics.warning()
                            Task { await client.toggleBlockDomain(item.question.name, block: true) }
                            flash("Добавлено в чёрный список")
                        } label: {
                            Label("В чёрный список", systemImage: "hand.raised")
                        }
                        if item.isBlocked {
                            Button {
                                Haptics.select()
                                Task {
                                    _ = await client.allowTemporarily(item.question.name, minutes: 15)
                                    flash("Разрешено на 15 минут")
                                }
                            } label: {
                                Label("Разрешить на 15 мин", systemImage: "clock.badge.checkmark")
                            }
                        }
                        Button {
                            Haptics.tap()
                            sheet = .why(item.question.name)
                        } label: {
                            Label("Почему так?", systemImage: "questionmark.circle")
                        }
                        Button {
                            Haptics.select()
                            sheet = .route(item.question.name)
                        } label: {
                            Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if item.isBlocked {
                            Button("Разрешить") {
                                Haptics.select()
                                Task { await client.toggleBlockDomain(item.question.name, block: false) }
                            }
                            .tint(.green)
                        } else {
                            Button("Блок") {
                                Haptics.warning()
                                Task { await client.toggleBlockDomain(item.question.name, block: true) }
                            }
                            .tint(.red)
                        }
                    }
                }

                if client.isLoadingMoreLog {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if filtered.count >= 40 {
                    Button {
                        Haptics.tap()
                        Task { await client.loadMoreQueryLog() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle")
                            Text("Загрузить ещё 500 записей")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(accent)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .searchable(text: $searchText, prompt: "Домен или устройство")
            .navigationTitle("Журнал запросов")
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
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
                        .glassPill(tint: isLive ? .green : .gray, active: isLive)
                    }
                    .tint(isLive ? .green : .secondary)
                }
            }
            .refreshable { await client.refreshQueryLogOnly() }
            .task(id: isLive) {
                guard isLive else { return }
                while !Task.isCancelled {
                    await client.refreshQueryLogOnly()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .details(let query):
                    QueryDetailSheet(item: query)
                        .environmentObject(client)
                        .environmentObject(tools)
                case .why(let domain):
                    WhyBlockedSheet(domain: domain)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .route(let domain):
                    DomainRouteSheet(domain: domain)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .device(let device):
                    V5LogDeviceSheet(device: device)
                        .environmentObject(client)
                        .environmentObject(nextdns)
                        .environmentObject(tools)
                        .environmentObject(theme)
                }
            }
        }
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(LogDateFilter.allCases) { filter in
                    let active = dateFilter == filter
                    Button {
                        Haptics.tap()
                        dateFilter = filter
                    } label: {
                        Text(filter.title)
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(active ? accent : Color.primary.opacity(0.75))
                            .glassPill(tint: accent, active: active)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        }
    }

    /// «Имя фильтра / правило» под заблокированным доменом.
    private func ruleLabel(for item: QueryLogItem) -> String? {
        guard item.isBlocked else { return nil }
        guard let rule = item.rules?.first else {
            return item.reason == "FilteredBlackList" ? "Чёрный список" : nil
        }
        var parts: [String] = []
        if let listName = client.filterName(for: rule.filter_list_id) {
            parts.append(listName)
        }
        if let text = rule.text, !text.isEmpty {
            parts.append(text)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func flash(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation(.easeInOut(duration: 0.3)) { toast = nil }
        }
    }
}

private struct QueryLogRow: View {
    let item: QueryLogItem
    let clientName: String
    let filterName: String?
    let accent: Color
    var onDevice: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Circle()
                    .fill(item.isBlocked ? Color.red : Color.green)
                    .frame(width: 7, height: 7)
                DomainIconView(domain: item.question.name, size: 19)
                Text(item.question.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if let ms = item.elapsedMs, let val = Double(ms) {
                    Text("\(String(format: "%.1f", val)) мс")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 5) {
                if !item.formattedStamp.isEmpty {
                    Text(item.formattedStamp)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("·").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Button(action: onDevice) {
                    HStack(spacing: 2) {
                        Text(clientName)
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 7, weight: .bold))
                            .opacity(0.7)
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Устройство \(clientName), открыть карточку")
                Spacer()
                Text(item.question.type ?? "A")
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.16), in: Capsule())
            }
            if let filterName, !filterName.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 9))
                    Text(filterName)
                        .font(.system(size: 10))
                        .lineLimit(1)
                }
                .foregroundStyle(.red.opacity(0.85))
                .padding(.leading, 16)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}

private struct QueryDetailSheet: View {
    @EnvironmentObject var client: AGHClient
    @Environment(\.dismiss) private var dismiss
    let item: QueryLogItem
    @State private var isUpdating = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section("Запрос") {
                    if !item.formattedTimeWithMs.isEmpty {
                        LabeledContent("Время", value: item.formattedTimeWithMs)
                    }
                    if !item.formattedDate.isEmpty {
                        LabeledContent("Дата", value: item.formattedDate)
                    }
                    LabeledContent("Статус") {
                        Text(item.isBlocked ? "Заблокировано" : "Разрешено")
                            .fontWeight(.semibold)
                            .foregroundStyle(item.isBlocked ? .red : .green)
                    }
                    HStack {
                        Text("Домен").foregroundStyle(.secondary)
                        Spacer()
                        Text(item.question.name)
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = item.question.name
                            Haptics.success()
                            copied = true
                        } label: {
                            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                                .foregroundStyle(copied ? .green : .accentColor)
                        }
                        .buttonStyle(.borderless)
                    }
                    if let filter = item.rules?.first, let name = client.filterName(for: filter.filter_list_id) {
                        LabeledContent("Сработал фильтр", value: name)
                    }
                    if let rule = item.rules?.first?.text, !rule.isEmpty {
                        LabeledContent("Правило") {
                            Text(rule).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    LabeledContent("Тип", value: item.question.type ?? "A")
                    LabeledContent("Протокол", value: item.protocolLabel)
                }

                if let tracker = TrackerLookup.find(item.question.name) {
                    Section("Известный трекер") {
                        LabeledContent("Имя", value: tracker.name)
                        LabeledContent("Категория", value: tracker.category)
                        LabeledContent("Источник трекинга", value: tracker.source)
                    }
                }

                Section("Детали ответа") {
                    if let ms = item.elapsedMs, let val = Double(ms) {
                        LabeledContent("Затрачено", value: "\(String(format: "%.2f", val)) мс")
                    }
                    if let answers = item.answer, !answers.isEmpty {
                        ForEach(Array(answers.enumerated()), id: \.offset) { _, a in
                            let t = a.type ?? "A"
                            let v = a.value ?? ""
                            let ttlStr = a.ttl != nil ? " (ttl=\(a.ttl!))" : ""
                            Text("\(t): \(v)\(ttlStr)")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    if let status = item.status, !status.isEmpty {
                        LabeledContent("Код ответа", value: status)
                    }
                    LabeledContent("Причина", value: item.reason)
                    if let cached = item.cached {
                        LabeledContent("Из кэша", value: cached ? "Да" : "Нет")
                    }
                    if let upstream = item.upstream, !upstream.isEmpty {
                        LabeledContent("Upstream", value: upstream)
                    }
                }

                Section("Информация о клиенте") {
                    LabeledContent("IP-адрес", value: item.client)
                    if client.displayName(for: item) != item.client {
                        LabeledContent("Имя", value: client.displayName(for: item))
                    }
                }

                Section {
                    Button {
                        Haptics.select()
                        isUpdating = true
                        Task {
                            await client.toggleBlockDomain(item.question.name, block: !item.isBlocked)
                            isUpdating = false
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isUpdating {
                                ProgressView()
                            } else {
                                Label(item.isBlocked ? "Разблокировать" : "Заблокировать",
                                      systemImage: item.isBlocked ? "checkmark.circle.fill" : "hand.raised.fill")
                                .font(.headline)
                            }
                            Spacer()
                        }
                    }
                    .tint(item.isBlocked ? .green : .red)
                    .disabled(isUpdating)

                    Button {
                        isUpdating = true
                        Task {
                            await client.toggleBlockDomain(item.question.name,
                                                           block: !item.isBlocked,
                                                           clientIP: item.client)
                            isUpdating = false
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(item.isBlocked
                                 ? "Разблокировать только для этого клиента"
                                 : "Заблокировать только для этого клиента")
                            .font(.subheadline.weight(.medium))
                            Spacer()
                        }
                    }
                    .tint(.primary)
                    .disabled(isUpdating)
                }
            }
            .navigationTitle("Детали запроса")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}
