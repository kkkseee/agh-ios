import SwiftUI

// MARK: - v5.0.2: лента «С улицы» в общем журнале
//
// Данные — тот же CGI `/cgi-bin/street_clients`, что и у экрана «Сеть → Доступ
// с улицы»: клиенты туннеля и до 200 последних обращений (домен, порт, протокол).
// Нового CGI здесь нет и не нужно — это журнал TCP-соединений xray_sr.
//
// Фильтры: всё · только :443 · только TCP · последние 5 минут · заблокированные.
// Признака блокировки в логе туннеля нет, поэтому «Заблокированные» сверяет
// домен с загруженным журналом AdGuard Home, а не выдумывает статус.

enum StreetLogFilter: String, CaseIterable, Identifiable {
    case all
    case port443
    case tcp
    case last5
    case blocked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Всё"
        case .port443: return ":443"
        case .tcp: return "TCP"
        case .last5: return "5 минут"
        case .blocked: return "Заблокированные"
        }
    }
}

struct StreetLogV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    @State private var filter: StreetLogFilter = .all
    @State private var search = ""
    /// Один шит на все действия со строкой: три `.sheet(item:)` на одном экране
    /// в SwiftUI конфликтуют, работает только последний.
    @State private var sheet: StreetSheet?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// Домены, которые AdGuard Home сейчас блокирует — из уже загруженных запросов.
    /// Это не «живой» признак из лога туннеля, а сверка по журналу AGH.
    private var blockedDomains: Set<String> {
        Set(client.queryLog.filter { $0.isBlocked }.map { $0.question.name.lowercased() })
    }

    private func isBlocked(_ domain: String) -> Bool {
        let d = domain.lowercased()
        let set = blockedDomains
        if set.contains(d) { return true }
        // ||example.com^ блокирует и поддомены — сверяем так же
        return set.contains { !$0.isEmpty && d.hasSuffix("." + $0) }
    }

    private var rows: [StreetRow] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Int(Date().timeIntervalSince1970)
        var out: [StreetRow] = []
        for (index, item) in client.streetDomains.enumerated() {
            switch filter {
            case .all:
                break
            case .port443:
                if item.port != "443" { continue }
            case .tcp:
                if (item.proto ?? "tcp").lowercased() != "tcp" { continue }
            case .last5:
                guard let ts = item.ts, ts > 0, now - ts <= 300 else { continue }
            case .blocked:
                if !isBlocked(item.domain) { continue }
            }
            if !q.isEmpty {
                let haystack = [item.domain, item.name ?? "", item.email ?? ""]
                    .joined(separator: " ").lowercased()
                if !haystack.contains(q) { continue }
            }
            out.append(StreetRow(id: "\(item.ts ?? 0)-\(item.domain)-\(item.port ?? "")-\(index)",
                                 item: item,
                                 blocked: isBlocked(item.domain)))
        }
        return out.sorted { ($0.item.ts ?? 0) > ($1.item.ts ?? 0) }
    }

    /// Открыть другой шит после закрытия текущего: SwiftUI не любит менять
    /// содержание листа в том же кадре, где он закрывается.
    private func open(_ item: StreetSheet) {
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = item }
    }

    var body: some View {
        List {
            clientsSection
            filterSection
            feedSection
            footerSection
        }
        .miniPlayerInset()
        .glassListBackground()
        .background(AuroraBackground(accent: accent).opacity(0.9))
        .searchable(text: $search, prompt: "Домен или устройство")
        .refreshable { await client.loadStreetClients() }
        .task {
            if client.streetDomains.isEmpty { await client.loadStreetClients() }
            // «Заблокированные» сверяет домены с журналом AGH — если он ещё не
            // загружен, подтягиваем один раз, чтобы фильтр не был пустым зря.
            if client.queryLog.isEmpty { await client.refreshQueryLogOnly() }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .detail(let row):
                StreetRowSheet(row: row,
                               blocked: row.blocked,
                               onBlock: { open(.block(row)) },
                               onRoute: { open(.route(row.item.domain)) })
                    .environmentObject(client)
                    .environmentObject(theme)
            case .route(let domain):
                V5DomainRouteSheet(domain: domain)
                    .environmentObject(tools)
                    .environmentObject(theme)
            case .block(let row):
                StreetBlockSheet(row: row)
                    .environmentObject(client)
                    .environmentObject(theme)
            }
        }
    }

    // MARK: - Клиенты туннеля

    @ViewBuilder
    private var clientsSection: some View {
        Section {
            if client.streetClients.isEmpty {
                Text(client.isLoadingStreet ? "Спрашиваю роутер…" : "Роутер не отдал клиентов с улицы.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(client.streetClients) { item in
                    HStack(spacing: 9) {
                        Circle()
                            .fill(item.isOnline ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            Text("\(item.protocolLabel) · порт \(item.port ?? 0) · \(item.requests_count) запр. · \(item.domains_count) дом.")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(item.lastSeenLabel)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 4)
                        if let ip = item.source_ip, !ip.isEmpty, item.isOnline {
                            Text(ip)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        } header: {
            Text("Клиенты с улицы")
        }
    }

    // MARK: - Фильтры

    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(StreetLogFilter.allCases) { item in
                        Button {
                            Haptics.tap()
                            withAnimation(.easeOut(duration: 0.15)) { filter = item }
                        } label: {
                            Text(item.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(filter == item
                                                   ? accent.opacity(0.22)
                                                   : Color.primary.opacity(0.06))
                                )
                                .overlay(
                                    Capsule().strokeBorder(filter == item
                                                           ? accent.opacity(0.55)
                                                           : Color.clear, lineWidth: 0.8)
                                )
                                .foregroundStyle(filter == item ? accent : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
        } footer: {
            Text(filter == .blocked
                 ? "Показываю только домены, которые AdGuard Home сейчас блокирует. Признака блокировки в журнале туннеля нет — сверяю с загруженным журналом AGH, поэтому давние блокировки могут не попасть."
                 : "Это журнал TCP-соединений xray_sr: домен, порт, протокол и клиент. Роутер отдаёт последние 200 обращений.")
                .font(.caption2)
        }
    }

    // MARK: - Лента

    @ViewBuilder
    private var feedSection: some View {
        Section {
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(emptyTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(emptyText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            } else {
                ForEach(rows) { row in
                    Button {
                        Haptics.tap()
                        sheet = .detail(row)
                    } label: {
                        rowView(row)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            Haptics.warning()
                            sheet = .block(row)
                        } label: {
                            Label("Блок", systemImage: "hand.raised.fill")
                        }
                        .tint(.red)
                    }
                    .contextMenu {
                        Button {
                            Haptics.select()
                            open(.route(row.item.domain))
                        } label: {
                            Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                        }
                        Button {
                            UIPasteboard.general.string = row.item.domain
                            Haptics.success()
                        } label: {
                            Label("Скопировать домен", systemImage: "doc.on.doc")
                        }
                        Button {
                            Haptics.warning()
                            open(.block(row))
                        } label: {
                            Label("Заблокировать в AGH", systemImage: "hand.raised.fill")
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text("Соединения · \(rows.count)")
                Spacer(minLength: 0)
                if client.isLoadingStreet {
                    ProgressView().controlSize(.mini)
                }
            }
        }
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return "Пока нет обращений с улицы"
        case .port443: return "Нет соединений на :443"
        case .tcp: return "Нет TCP-соединений"
        case .last5: return "За последние 5 минут обращений нет"
        case .blocked: return "Заблокированных доменов не видно"
        }
    }

    private var emptyText: String {
        switch filter {
        case .blocked:
            return "Среди последних обращений нет доменов, которые сейчас блокирует AdGuard Home. Если блокировка была давно и выпала из журнала AGH — она сюда не попадёт."
        case .last5:
            return "Клиент с улицы сейчас может просто молчать: телефон в фоне редко открывает новые соединения."
        default:
            return "Включите VPN с улицы и откройте пару сайтов — соединения появятся здесь."
        }
    }

    private func rowView(_ row: StreetRow) -> some View {
        HStack(spacing: 10) {
            DomainIconView(domain: row.item.domain, size: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(row.item.domain)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if row.blocked {
                        Text("AGH")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
                HStack(spacing: 6) {
                    Text(":\(row.item.port ?? "—")")
                        .font(.system(size: 10).monospacedDigit())
                    Text((row.item.proto ?? "tcp").uppercased())
                        .font(.system(size: 9, weight: .bold))
                    if let name = row.item.name, !name.isEmpty {
                        Text(name)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.item.time ?? "—")
                    .font(.system(size: 10).monospacedDigit())
                Text(row.item.date ?? "")
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 1)
    }

    private var footerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let error = client.lastError, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
                Text("«С улицы» — это вход через Cloudflare-туннель (XHTTP/WS). Устройство My iPhone xhttp улица живёт именно здесь: в журнале Wi-Fi его нет, потому что оно не подключается к домашней точке доступа.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button {
                    Haptics.tap()
                    Task { await client.loadStreetClients() }
                } label: {
                    Text("Обновить")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Строка ленты

struct StreetRow: Identifiable {
    let id: String
    let item: StreetDomain
    let blocked: Bool
}

/// Куда ведёт тап по строке «С улицы» и что предлагает контекстное меню.
enum StreetSheet: Identifiable {
    case detail(StreetRow)
    case route(String)
    case block(StreetRow)

    var id: String {
        switch self {
        case .detail(let row): return "detail|\(row.id)"
        case .route(let domain): return "route|\(domain)"
        case .block(let row): return "block|\(row.id)"
        }
    }
}

// MARK: - Детали соединения

struct StreetRowSheet: View {
    @Environment(\.dismiss) private var dismiss
    let row: StreetRow
    let blocked: Bool
    let onBlock: () -> Void
    let onRoute: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    InfoRow(name: "Домен", value: row.item.domain, mono: true)
                    InfoRow(name: "Порт", value: row.item.port ?? "—")
                    InfoRow(name: "Протокол", value: (row.item.proto ?? "tcp").uppercased())
                    InfoRow(name: "Клиент", value: row.item.name ?? row.item.email ?? "—")
                    InfoRow(name: "Время", value: "\(row.item.date ?? "") \(row.item.time ?? "")")
                    InfoRow(name: "В AdGuard Home", value: blocked ? "заблокирован" : "разрешён",
                            tint: blocked ? .red : .green)
                }

                Section {
                    Button {
                        Haptics.select()
                        UIPasteboard.general.string = row.item.domain
                    } label: {
                        Label("Скопировать домен", systemImage: "doc.on.doc")
                    }
                    Button {
                        dismiss()
                        onRoute()
                    } label: {
                        Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                    }
                    Button {
                        dismiss()
                        onBlock()
                    } label: {
                        Label("Заблокировать домен", systemImage: "hand.raised.fill")
                            .foregroundStyle(.red)
                    }
                } footer: {
                    Text("Блокировка добавит правило ||домен^ в пользовательские правила AdGuard Home — для всей домашней сети.")
                        .font(.caption2)
                }
            }
            .navigationTitle("Соединение с улицы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Подтверждение блокировки

struct StreetBlockSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    let row: StreetRow

    @State private var note: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(row.item.domain)
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    Text("Правило ||\(row.item.domain)^ добавится в пользовательские правила AdGuard Home и подействует на всю домашнюю сеть.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Заблокировать домен")
                }

                Section {
                    Button {
                        Haptics.warning()
                        Task {
                            await client.toggleBlockDomain(row.item.domain, block: true)
                            note = "Домен заблокирован"
                            dismiss()
                        }
                    } label: {
                        Label("Заблокировать", systemImage: "hand.raised.fill")
                            .foregroundStyle(.red)
                    }
                    Button {
                        Haptics.tap()
                        dismiss()
                    } label: {
                        Text("Отмена").foregroundStyle(.secondary)
                    }
                } footer: {
                    if let note {
                        Text(note).font(.caption2)
                    } else {
                        Text("Отменить можно там же: «Защита → Фильтры и правила», или кнопкой «Разрешить» в строке.")
                            .font(.caption2)
                    }
                }
            }
            .navigationTitle("Блокировка")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
