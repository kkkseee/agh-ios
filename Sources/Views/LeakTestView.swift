import SwiftUI

// MARK: - v4.2.4: тест утечек и выходного IP прямо с iPhone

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
    @State private var ipv6 = ""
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
            row("Страна", [exit.country, exit.city].filter { !$0.isEmpty }.joined(separator: " · "))
            if !exit.isp.isEmpty { row("Провайдер", exit.isp) }
            if !exit.colo.isEmpty { row("Узел Cloudflare", exit.colo, mono: true) }
            if !exit.warp.isEmpty { row("WARP", exit.warp) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var dnsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("DNS-резолвер", systemImage: "server.rack")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.blue)
            row("Адрес", dnsIP.isEmpty ? "—" : dnsIP, mono: true)
            row("Гео", dnsGeo.isEmpty ? "—" : dnsGeo)
            Text("Если резолвер в другой стране, чем выходной IP, — возможна утечка DNS.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var ipv6Card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("IPv6", systemImage: "6.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.purple)
            row("Адрес", ipv6.isEmpty ? "нет" : ipv6, mono: true)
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

    private var countryMatches: Bool? {
        guard !exit.country.isEmpty, !dnsGeo.isEmpty else { return nil }
        let a = exit.country.lowercased()
        let b = dnsGeo.lowercased()
        return a.contains(b) || b.contains(a)
    }

    private var verdictTitle: String {
        if countryMatches == false { return "Возможна утечка DNS" }
        if !ipv6.isEmpty { return "Есть IPv6 — проверьте маршрут" }
        return "Всё выглядит чисто"
    }

    private var verdictColor: Color {
        if countryMatches == false { return .orange }
        if !ipv6.isEmpty { return .blue }
        return .green
    }

    private var verdictIcon: String {
        if countryMatches == false { return "exclamationmark.shield.fill" }
        if !ipv6.isEmpty { return "info.circle.fill" }
        return "checkmark.shield.fill"
    }

    private var verdictNotes: [String] {
        var notes: [String] = []
        if countryMatches == false {
            notes.append("Выходной IP в \(exit.country.isEmpty ? "другой стране" : exit.country), а DNS отвечает из \(dnsGeo).")
            notes.append("Включите DNS через AdGuard Home или NextDNS, чтобы запросы уходили в туннель.")
        } else if countryMatches == true {
            notes.append("DNS-резолвер в той же стране, что и выходной IP.")
        }
        if !ipv6.isEmpty {
            notes.append("IPv6-адрес доступен напрямую: часть трафика может идти мимо VPN.")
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

            if !exit.ip.isEmpty,
               let geo = try? await fetchJSON("https://ipwho.is/\(exit.ip)"),
               let obj = geo as? [String: Any] {
                exit.city = (obj["city"] as? String) ?? ""
                if exit.country.isEmpty { exit.country = (obj["country"] as? String) ?? "" }
                if let conn = obj["connection"] as? [String: Any] {
                    exit.isp = (conn["isp"] as? String) ?? (conn["org"] as? String) ?? ""
                }
            }

            if let dns = try? await fetchJSON("https://edns.ip-api.com/json"),
               let obj = dns as? [String: Any],
               let dnsObj = obj["dns"] as? [String: Any] {
                dnsIP = (dnsObj["ip"] as? String) ?? ""
                dnsGeo = (dnsObj["geo"] as? String) ?? ""
            }

            if let v6 = try? await fetchText("https://api6.ipify.org") {
                ipv6 = v6.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                ipv6 = ""
            }
            done = true
            Haptics.success()
        } catch {
            self.error = "Проверка не прошла: \(error.localizedDescription)"
            Haptics.error()
        }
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
