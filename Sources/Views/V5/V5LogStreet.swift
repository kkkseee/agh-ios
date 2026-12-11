import SwiftUI

// MARK: - v5.0.2: лента «С улицы» в общем журнале
//
// Данные — тот же CGI `/cgi-bin/street_clients`, что и у экрана «Сеть → Доступ
// с улицы»: клиенты туннеля и до 200 последних обращений (домен, порт, протокол).
// Нового CGI здесь нет и не нужно — это журнал TCP-соединений xray_sr.
//
// v5.2.1 (build 44) — три исправления и один стиль:
//  * числа клиента больше не печатаются как `Optional(2153)`: считаем через `?? 0`;
//  * время записи берётся из `ts` (epoch) и печатается в поясе iPhone — раньше
//    строка роутера показывалась как есть и уезжала в UTC (`12:01:14` вместо `17:01:14`);
//  * карточки клиентов и строки соединений — в стиле Flint 4: иконка домена,
//    «11.12 17:01:14 · My iPhone xhttp улица», порт и протокол бейджами справа;
//  * тап по клиенту открывает его карточку устройства, тап по строке — карточку
//    запроса с тем же оформлением, что у Flint 4 (эталон Fibeo, 11-12).
//
// Фильтры: всё · только :443 · другие порты · только TCP · последние 5 минут ·
// заблокированные. Признака блокировки в логе туннеля нет, поэтому
// «Заблокированные» сверяет домен с загруженным журналом AdGuard Home.

enum StreetLogFilter: String, CaseIterable, Identifiable {
    case all
    case port443
    case otherPort
    case tcp
    case last5
    case blocked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .port443: return ":443"
        case .otherPort: return "Другие"
        case .tcp: return "TCP"
        case .last5: return "5 минут"
        case .blocked: return "Блок"
        }
    }
}

/// Сверка домена с журналом AdGuard Home: другого признака блокировки у
/// туннеля нет. Одна на ленту, карточку клиента и карточку запроса.
@MainActor
enum StreetBlockCheck {
    static func blockedSet(client: AGHClient) -> Set<String> {
        Set(client.queryLog.filter { $0.isBlocked }.map { $0.question.name.lowercased() })
    }

    static func isBlocked(_ domain: String, set: Set<String>) -> Bool {
        let d = domain.lowercased()
        if set.contains(d) { return true }
        // ||example.com^ блокирует и поддомены — сверяем так же.
        return set.contains { !$0.isEmpty && d.hasSuffix("." + $0) }
    }
}

// MARK: - Время записи «с улицы»

extension StreetDomain {
    /// Время обращения в поясе iPhone. `ts` — настоящий epoch (CGI считает его
    /// из UTC-строки лога), поэтому он главный; `date`/`time` — только запасной
    /// путь, если роутер не прислал `ts`, и тогда они читаются как UTC.
    var localDate: Date? {
        if let stamp = ts, stamp > 0 {
            return Date(timeIntervalSince1970: TimeInterval(stamp))
        }
        guard let day = date, let clock = time else { return nil }
        let year = Calendar.current.component(.year, from: Date())
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy dd.MM HH:mm:ss"
        return f.date(from: "\(year) \(day) \(clock)")
    }

    /// «11.12 17:01:14» — как в журнале Flint 4.
    var localStamp: String {
        guard let sameDate = localDate else { return [date, time].compactMap { $0 }.joined(separator: " ") }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "dd.MM HH:mm:ss"
        return f.string(from: sameDate)
    }

    /// Только время — для плотных строк.
    var localTime: String {
        guard let sameDate = localDate else { return time ?? "—" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm:ss"
        return f.string(from: sameDate)
    }
}

// MARK: - Лента

struct StreetLogV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    @State private var filter: StreetLogFilter = .all
    @State private var search = ""
    /// Один лист на все действия: iOS 27 путает несколько `.sheet(item:)`
    /// на одном экране, работает только последний.
    @State private var sheet: StreetSheet?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var blockedDomains: Set<String> { StreetBlockCheck.blockedSet(client: client) }

    private func isBlocked(_ domain: String) -> Bool {
        StreetBlockCheck.isBlocked(domain, set: blockedDomains)
    }

    private var rows: [StreetRow] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Int(Date().timeIntervalSince1970)
        var out: [StreetRow] = []
        for item in client.streetDomains {
            switch filter {
            case .all:
                break
            case .port443:
                if item.port != "443" { continue }
            case .otherPort:
                if item.port == "443" { continue }
            case .tcp:
                if (item.proto ?? "tcp").lowercased() != "tcp" { continue }
            case .last5:
                guard let ts = item.ts, ts > 0, now - ts <= 300 else { continue }
            case .blocked:
                if !isBlocked(item.domain) { continue }
            }
            if !q.isEmpty {
                let haystack = [item.domain, item.name ?? "", item.email ?? "", item.port ?? ""]
                    .joined(separator: " ").lowercased()
                if !haystack.contains(q) { continue }
            }
            out.append(StreetRow(item: item, blocked: isBlocked(item.domain)))
        }
        return out.sorted { ($0.item.ts ?? 0) > ($1.item.ts ?? 0) }
    }

    private var clients: [StreetClient] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return client.streetClients }
        return client.streetClients.filter { item in
            item.name.lowercased().contains(q)
                || item.id.lowercased().contains(q)
                || (item.source_ip ?? "").contains(q)
                || item.protocolLabel.lowercased().contains(q)
        }
    }

    private var onlineClients: Int { client.streetClients.filter { $0.isOnline }.count }

    /// Открыть другой лист после закрытия текущего: SwiftUI не любит менять
    /// содержание листа в том же кадре, где он закрывается.
    private func open(_ item: StreetSheet) {
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = item }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                summary

                V5SearchField(placeholder: "Домен, устройство или порт", text: $search, tint: accent)

                filtersRow

                clientsCard
                connectionsCard

                footer
            }
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
        .refreshable { await client.loadStreetClients() }
        .task {
            if client.streetDomains.isEmpty { await client.loadStreetClients() }
            // «Блок» сверяет домены с журналом AGH — если он ещё не
            // загружен, подтягиваем один раз, чтобы фильтр не был пустым зря.
            if client.queryLog.isEmpty { await client.refreshQueryLogOnly() }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .client(let info):
                V5LogDeviceSheet(device: V5JournalDevices.street(info))
                    .environmentObject(client)
                    .environmentObject(tools)
                    .environmentObject(theme)
            case .detail(let row):
                StreetRequestSheet(row: row)
                    .environmentObject(client)
                    .environmentObject(tools)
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

    // MARK: - Сводка

    private var summary: some View {
        HStack(spacing: 6) {
            StatTile(title: "Клиентов", value: "\(client.streetClients.count)",
                     caption: "входов xray_sr", tint: .blue,
                     icon: "antenna.radiowaves.left.and.right")
            StatTile(title: "Онлайн", value: "\(onlineClients)",
                     caption: "есть сокет", tint: .green, icon: "dot.radiowaves.left.and.right")
            StatTile(title: "Соединений", value: "\(rows.count)",
                     caption: "по фильтру", tint: accent, icon: "arrow.left.arrow.right")
        }
    }

    // MARK: - Фильтры

    private var filtersRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(StreetLogFilter.allCases) { item in
                    V5Chip(title: item.title,
                           tint: item == .blocked ? .red : accent,
                           active: filter == item) {
                        withAnimation(.easeOut(duration: 0.15)) { filter = item }
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: - Клиенты

    private var clientsCard: some View {
        group("Клиенты с улицы") {
            if client.streetClients.isEmpty {
                emptyRow(client.isLoadingStreet ? "Спрашиваю роутер…" : "Роутер не отдал клиентов с улицы.")
            } else if clients.isEmpty {
                emptyRow("По запросу «\(search)» клиентов нет.")
            } else {
                ForEach(clients) { item in
                    Button {
                        Haptics.tap()
                        sheet = .client(item)
                    } label: {
                        clientRow(item)
                    }
                    .buttonStyle(.plain)
                    if item.id != clients.last?.id { divider }
                }
            }
        }
    }

    private func clientRow(_ item: StreetClient) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint(for: item).opacity(0.14))
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint(for: item))
            }
            .frame(width: 29, height: 29)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                // Без Optional(...): числа клиента — Int?, а не строка.
                Text("\(item.protocolLabel) · порт \(item.port ?? 0) · \(item.requests_count ?? 0) запр. · \(item.domains_count ?? 0) дом.")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(item.lastSeenLabel)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(item.isOnline ? "онлайн" : "не в сети")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint(for: item))
                .lineLimit(1)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func tint(for item: StreetClient) -> Color {
        item.isOnline ? .green : .secondary
    }

    // MARK: - Соединения

    private var connectionsCard: some View {
        group("Соединения · \(rows.count)") {
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(emptyTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(emptyText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
            } else {
                ForEach(rows) { row in
                    connectionRow(row)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.tap()
                            sheet = .detail(row)
                        }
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
        }
    }

    /// Строка соединения — в точности строка журнала Flint 4: иконка домена,
    /// «11.12 17:01:14 · My iPhone xhttp улица», бейджи порта и протокола справа.
    private func connectionRow(_ row: StreetRow) -> some View {
        HStack(spacing: 9) {
            DomainIconView(domain: row.item.domain, size: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(row.item.domain)
                        .font(.system(size: 13, weight: row.blocked ? .semibold : .medium))
                        .foregroundStyle(row.blocked ? Color.red : Color.primary)
                        .lineLimit(1)
                    if row.blocked {
                        Text("AGH")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(.red)
                            .background(Color.red.opacity(0.15), in: Capsule())
                    }
                }
                HStack(spacing: 5) {
                    Text(row.item.localStamp)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("·").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Text(clientName(row))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Text(":\(row.item.port ?? "—")")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.16), in: Capsule())
                Text((row.item.proto ?? "tcp").uppercased())
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .foregroundStyle(.blue)
                    .background(Color.blue.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
    }

    /// Имя клиента для строки: имя из лога, иначе email, иначе «улица».
    private func clientName(_ row: StreetRow) -> String {
        if let name = row.item.name, !name.isEmpty { return name }
        if let email = row.item.email, !email.isEmpty { return email }
        return "улица"
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return "Пока нет обращений с улицы"
        case .port443: return "Нет соединений на :443"
        case .otherPort: return "Нет соединений на других портах"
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

    // MARK: - Подвал

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = client.lastError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
            Text("«С улицы» — это вход через Cloudflare-туннель (XHTTP/WS). Время записей показывается в поясе iPhone, а не роутера. Устройство My iPhone xhttp улица живёт именно здесь: в журнале Wi-Fi его нет, потому что оно не подключается к домашней точке доступа.")
                .font(.system(size: 9.5))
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    // MARK: - Мелочи

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            V5GroupHeader(title: title, tint: accent)
            VStack(spacing: 0) { content() }
                .glassCard(corner: 18, padding: 4)
        }
    }

    private var divider: some View {
        Divider().opacity(0.28).padding(.leading, 40)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
    }
}

// MARK: - Строка ленты

struct StreetRow: Identifiable {
    let id: String
    let item: StreetDomain
    let blocked: Bool

    init(item: StreetDomain, blocked: Bool) {
        self.id = "\(item.ts ?? 0)-\(item.domain)-\(item.port ?? "")-\(item.email ?? "")"
        self.item = item
        self.blocked = blocked
    }
}

/// Куда ведёт тап по строке «С улицы» и что предлагает контекстное меню.
enum StreetSheet: Identifiable {
    case client(StreetClient)
    case detail(StreetRow)
    case route(String)
    case block(StreetRow)

    var id: String {
        switch self {
        case .client(let info): return "client|\(info.id)"
        case .detail(let row): return "detail|\(row.id)"
        case .route(let domain): return "route|\(domain)"
        case .block(let row): return "block|\(row.id)"
        }
    }
}

// MARK: - Карточка запроса «С улицы» — в точности как Flint 4

struct StreetRequestSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let row: StreetRow

    @State private var note: String?
    @State private var routeTarget: RouteDomainTarget?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var live: StreetRow { row }

    private var clientInfo: StreetClient? {
        client.streetClients.first { $0.id == (row.item.email ?? "") }
    }

    private var deviceName: String {
        if let name = clientInfo?.name, !name.isEmpty { return name }
        if let name = row.item.name, !name.isEmpty { return name }
        return row.item.email ?? "улица"
    }

    private var protocolLine: String {
        guard let info = clientInfo else { return "" }
        return "\(info.protocolLabel) · порт \(info.port ?? 0)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    V5RequestHeadCard(domain: row.item.domain,
                                      source: "С улицы",
                                      stamp: row.item.localStamp,
                                      blocked: row.blocked,
                                      rule: row.blocked ? "Правило AdGuard Home" : nil)
                    detailsCard
                    actionsCard
                    if let note {
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Запрос")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .sheet(item: $routeTarget) { target in
                V5DomainRouteSheet(domain: target.domain)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Детали ответа", icon: "doc.text.magnifyingglass", tint: accent)
            InfoRow(name: "Устройство", value: deviceName)
            if let ip = clientInfo?.source_ip, !ip.isEmpty {
                InfoRow(name: "IP", value: ip, mono: true)
            }
            InfoRow(name: "Источник", value: "С улицы (xray_sr)")
            if !protocolLine.isEmpty {
                InfoRow(name: "Протокол", value: protocolLine, mono: true)
            }
            InfoRow(name: "Соединение", value: "\((row.item.proto ?? "tcp").uppercased()) :\(row.item.port ?? "—")",
                    mono: true)
            if let email = row.item.email, !email.isEmpty {
                InfoRow(name: "Клиент входа", value: email)
            }
            InfoRow(name: "В AdGuard Home", value: row.blocked ? "заблокирован" : "разрешён",
                    tint: row.blocked ? .red : .green)
            InfoRow(name: "Время", value: row.item.localStamp)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var actionsCard: some View {
        VStack(spacing: 0) {
            V5RequestActionRow(icon: "hand.raised.fill", tint: .red,
                               title: "Заблокировать домен",
                               subtitle: "Правило в пользовательские правила AGH") {
                Haptics.warning()
                Task {
                    await client.toggleBlockDomain(live.item.domain, block: true)
                    note = "Домен заблокирован"
                }
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "checkmark.shield.fill", tint: .green,
                               title: "Разрешить домен",
                               subtitle: "Белый список для всей домашней сети") {
                Haptics.select()
                Task {
                    await client.toggleBlockDomain(live.item.domain, block: false)
                    note = "Домен разрешён"
                }
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "clock.badge.checkmark", tint: .orange,
                               title: "Разрешить на 15 минут",
                               subtitle: "Снимется само, домен вернётся в блок") {
                Haptics.select()
                Task {
                    _ = await client.allowTemporarily(live.item.domain, minutes: 15)
                    note = "Разрешено на 15 минут"
                }
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "arrow.triangle.branch", tint: .indigo,
                               title: "Маршрут в 1 тап",
                               subtitle: "Через какую группу OpenClash идёт домен") {
                Haptics.tap()
                routeTarget = RouteDomainTarget(domain: live.item.domain)
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "doc.on.doc", tint: .blue,
                               title: "Скопировать домен",
                               subtitle: live.item.domain) {
                UIPasteboard.general.string = live.item.domain
                Haptics.success()
                note = "Домен скопирован"
            }
        }
        .glassCard(corner: 18, tint: accent, padding: 4)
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
            ScrollView {
                VStack(spacing: 10) {
                    V5RequestHeadCard(domain: row.item.domain,
                                      source: "С улицы",
                                      stamp: row.item.localStamp,
                                      blocked: row.blocked,
                                      rule: row.blocked ? "Правило AdGuard Home" : nil)
                    VStack(spacing: 0) {
                        V5RequestActionRow(icon: "hand.raised.fill", tint: .red,
                                           title: "Заблокировать",
                                           subtitle: "Для всей домашней сети") {
                            Haptics.warning()
                            Task {
                                await client.toggleBlockDomain(row.item.domain, block: true)
                                note = "Домен заблокирован"
                                dismiss()
                            }
                        }
                        Divider().opacity(0.28).padding(.leading, 40)
                        V5RequestActionRow(icon: "xmark", tint: .secondary,
                                           title: "Отмена",
                                           subtitle: "Ничего не менять") {
                            Haptics.tap()
                            dismiss()
                        }
                    }
                    .glassCard(corner: 18, tint: accent, padding: 4)

                    Text(note ?? "Правило ||\(row.item.domain)^ добавится в пользовательские правила AdGuard Home и подействует на всю домашнюю сеть. Отменить можно в «Другое → Фильтры и правила».")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Блокировка")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
