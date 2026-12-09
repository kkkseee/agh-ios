import SwiftUI

// MARK: - v4.2.4: тест утечек и выходного IP прямо с iPhone
// v5.2.1: сравнение стран по ISO-коду, название страны по-русски,
//        гео DNS и IPv6 через ipwho.is (раньше «SE» сравнивался со строкой
//        «Sweden - Datacamp Limited» и тест выдавал ложную утечку DNS).

/// Проверки идут с самого телефона, а не с роутера: так видно, что реально
/// получает приложение — внешний IP, страну и город, адрес DNS-резолвера и IPv6.
struct LeakTestView: View {
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    struct Exit: Identifiable {
        let id = UUID()
        var ip = ""
        var country = ""
        var city = ""
        var isp = ""
        var colo = ""
        var warp = ""
    }

    @State private var exit = Exit()
    @State private var dnsIP = ""
    @State private var dnsGeo = ""
    @State private var dnsCountry = ""
    @State private var dnsOrg = ""
    @State private var ipv6 = ""
    @State private var ipv6Country = ""
    @State private var ipv6Org = ""
    @State private var running = false
    @State private var done = false
    @State private var error: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    header
                    exitCard
                    dnsCard
                    ipv6Card
                    verdictCard
                    Button {
                        Task { await run() }
                    } label: {
                        HStack(spacing: 8) {
                            if running { ProgressView().tint(.white).controlSize(.small) }
                            else { Image(systemName: "shield.lefthalf.filled") }
                            Text(running ? "Проверяю…" : "Проверить заново")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            LinearGradient(colors: [accent, accent.opacity(0.75)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(running)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Тест утечек")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { if !done { await run() } }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Что видит интернет с этого iPhone")
                .font(.system(size: 14, weight: .bold))
            Text("Внешний IP и геолокация, DNS-резолвер, IPv6. Запросы идут напрямую из телефона — через VPN или мобильную сеть, как сейчас включено.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(tint: accent)
    }

    private var exitCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Выходной IP", systemImage: "network")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
            row("IP", exit.ip.isEmpty ? "—" : exit.ip, mono: true)
            row("Страна", exitPlace)
            if !exit.isp.isEmpty { row("Провайдер", exit.isp) }
            if !exit.colo.isEmpty { row("Узел Cloudflare", exit.colo, mono: true) }
            if !exit.warp.isEmpty { row("WARP", exit.warp) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var exitPlace: String {
        let name = countryName(exit.country)
        return [name, exit.city].filter { !$0.isEmpty && $0 != "—" }.joined(separator: " · ")
    }

    private var dnsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("DNS-резолвер", systemImage: "server.rack")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.blue)
            row("Адрес", dnsIP.isEmpty ? "—" : dnsIP, mono: true)
            row("Гео", dnsPlace)
            Text("Если резолвер в другой стране, чем выходной IP, — возможна утечка DNS.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var dnsPlace: String {
        if !dnsCountry.isEmpty {
            return [countryName(dnsCountry), dnsOrg].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return dnsGeo.isEmpty ? "—" : dnsGeo
    }

    private var ipv6Card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("IPv6", systemImage: "6.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.purple)
            row("Адрес", ipv6.isEmpty ? "нет" : ipv6, mono: true)
            if !ipv6.isEmpty {
                row("Гео", [countryName(ipv6Country), ipv6Org].filter { !$0.isEmpty }.joined(separator: " · "))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    @ViewBuilder
    private var verdictCard: some View {
        if let error {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(error).font(.system(size: 11))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.red)
            .glassCard(tint: .red)
        } else if done {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: verdictIcon)
                        .foregroundStyle(verdictColor)
                    Text(verdictTitle)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(verdictColor)
                }
                ForEach(verdictNotes, id: \.self) { note in
                    Text("• " + note)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(tint: verdictColor)
        }
    }

    private func row(_ title: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .frame(width: 104, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(mono ? .system(size: 11, design: .monospaced)
                           : .system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Логика

    private static let ruLocale = Locale(identifier: "ru_RU")

    private func countryName(_ code: String) -> String {
        guard !code.isEmpty else { return "—" }
        return Self.ruLocale.localizedString(forRegionCode: code.uppercased()) ?? code
    }

    /// Сравниваем ISO-коды стран: у выхода код приходит из Cloudflare (`loc`),
    /// у DNS и IPv6 — из ipwho.is (`country_code`).
    private var countryMatches: Bool? {
        guard !exit.country.isEmpty, !dnsCountry.isEmpty else { return nil }
        return exit.country.uppercased() == dnsCountry.uppercased()
    }

    private var ipv6Leaks: Bool {
        guard !ipv6.isEmpty, !exit.country.isEmpty, !ipv6Country.isEmpty else { return false }
        return ipv6Country.uppercased() != exit.country.uppercased()
    }

    private var verdictTitle: String {
        if countryMatches == false { return "Возможна утечка DNS" }
        if ipv6Leaks { return "IPv6 идёт мимо VPN" }
        if !ipv6.isEmpty { return "IPv6 из того же места" }
        return "Всё выглядит чисто"
    }

    private var verdictColor: Color {
        if countryMatches == false { return .orange }
        if ipv6Leaks { return .orange }
        if !ipv6.isEmpty { return .blue }
        return .green
    }

    private var verdictIcon: String {
        if countryMatches == false { return "exclamationmark.shield.fill" }
        if ipv6Leaks { return "exclamationmark.shield.fill" }
        if !ipv6.isEmpty { return "info.circle.fill" }
        return "checkmark.shield.fill"
    }

    private var verdictNotes: [String] {
        var notes: [String] = []
        if countryMatches == false {
            notes.append("Выходной IP в \(countryName(exit.country)), а DNS отвечает из \(countryName(dnsCountry)).")
            notes.append("Включите DNS через AdGuard Home или NextDNS, чтобы запросы уходили в туннель.")
        } else if countryMatches == true {
            let where_ = countryName(dnsCountry)
            if dnsOrg.isEmpty {
                notes.append("DNS-резолвер в той же стране, что и выходной IP: \(where_).")
            } else {
                notes.append("DNS-резолвер в той же стране, что и выходной IP: \(where_), \(dnsOrg).")
            }
        }
        if ipv6Leaks {
            notes.append("IPv6 выдан из \(countryName(ipv6Country)) — эта часть трафика идёт мимо туннеля.")
        } else if !ipv6.isEmpty {
            notes.append("IPv6 из \(countryName(ipv6Country)): того же места, что и выход, отдельного канала наружу нет.")
        } else {
            notes.append("IPv6 наружу не выдан — лишнего канала нет.")
        }
        if exit.warp.lowercased() == "on" {
            notes.append("Cloudflare WARP включён — часть трафика может обходить Shadowrocket.")
        }
        return notes
    }

    private func run() async {
        running = true
        error = nil
        defer { running = false }
        do {
            let trace = try await fetchText("https://cloudflare.com/cdn-cgi/trace")
            var map: [String: String] = [:]
            for line in trace.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { map[String(parts[0])] = String(parts[1]) }
            }
            exit.ip = map["ip"] ?? ""
            exit.country = map["loc"] ?? ""
            exit.colo = map["colo"] ?? ""
            exit.warp = map["warp"] ?? ""

            if let g = await geo(exit.ip) {
                exit.city = g.city
                if exit.country.isEmpty { exit.country = g.country }
                if !g.org.isEmpty { exit.isp = g.org }
            }

            if let dns = try? await fetchJSON("https://edns.ip-api.com/json"),
               let obj = dns as? [String: Any],
               let dnsObj = obj["dns"] as? [String: Any] {
                dnsIP = (dnsObj["ip"] as? String) ?? ""
                dnsGeo = (dnsObj["geo"] as? String) ?? ""
            }
            if let g = await geo(dnsIP) {
                dnsCountry = g.country
                dnsOrg = g.org
            }

            if let v6 = try? await fetchText("https://api6.ipify.org") {
                ipv6 = v6.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                ipv6 = ""
            }
            if !ipv6.isEmpty, let g = await geo(ipv6) {
                ipv6Country = g.country
                ipv6Org = g.org
            }
            done = true
            Haptics.success()
        } catch {
            self.error = "Проверка не прошла: \(error.localizedDescription)"
            Haptics.error()
        }
    }

    private struct Geo {
        var country = ""
        var city = ""
        var org = ""
    }

    private func geo(_ ip: String) async -> Geo? {
        guard !ip.isEmpty,
              let raw = try? await fetchJSON("https://ipwho.is/\(ip)"),
              let obj = raw as? [String: Any],
              (obj["success"] as? Bool) != false else { return nil }
        var g = Geo()
        g.country = (obj["country_code"] as? String) ?? ""
        g.city = (obj["city"] as? String) ?? ""
        if let conn = obj["connection"] as? [String: Any] {
            g.org = (conn["isp"] as? String) ?? (conn["org"] as? String) ?? ""
        }
        return g
    }

    private func fetchText(_ url: String) async throws -> String {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u)
        req.timeoutInterval = 8
        let (data, _) = try await URLSession.shared.data(for: req)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func fetchJSON(_ url: String) async throws -> Any {
        let text = try await fetchText(url)
        guard let data = text.data(using: .utf8) else { throw URLError(.cannotParseResponse) }
        return try JSONSerialization.jsonObject(with: data)
    }
}
