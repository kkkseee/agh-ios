import SwiftUI
import UIKit

// MARK: - «Починить сайт» в один тап

/// Один экран, который сразу смотрит три места: AdGuard Home, NextDNS и OpenClash,
/// и предлагает исправление в один тап.
struct SiteFixView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var domain = ""
    @State private var checking = false
    @State private var agh: AGHDomainCheck?
    @State private var dns: (blocked: Int, allowed: Int, total: Int, reasons: [String],
                             inDenylist: Bool, inAllowlist: Bool)?
    @State private var route: WhyResult?
    @State private var aghDone = false
    @State private var dnsDone = false
    @State private var toast: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var cleanDomain: String {
        domain.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init)?.lowercased() ?? ""
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: accent).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 10) {
                        inputCard
                        if checking {
                            HStack(spacing: 7) {
                                ProgressView().scaleEffect(0.7)
                                Text("Смотрю AdGuard Home, NextDNS и OpenClash…")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 6)
                        }
                        if let agh { aghCard(agh) }
                        if let dns { dnsCard(dns) }
                        if let route { routeCard(route) }
                        if agh != nil || dns != nil || route != nil {
                            tipsCard
                        }
                    }
                    .padding(14)
                    .padding(.bottom, 20)
                }
            }
            .navigationTitle("Починить сайт")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                }
            }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Домен, который не открывается", icon: "wrench.and.screwdriver.fill", tint: accent)
            HStack(spacing: 7) {
                TextField("example.com", text: $domain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 12.5, design: .monospaced))
                Button {
                    Haptics.select()
                    Task { await run() }
                } label: {
                    if checking {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Text("Проверить")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
                .buttonStyle(.plain)
                .disabled(checking || cleanDomain.count < 3)
            }
            Text("Проверка идёт по трём местам сразу: фильтры AdGuard Home, профиль NextDNS и маршрут OpenClash.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private func aghCard(_ check: AGHDomainCheck) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: check.isBlocked ? "hand.raised.fill" : "checkmark.shield.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(check.isBlocked ? .red : .green)
                Text("AdGuard Home")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(check.isBlocked ? "заблокирован" : "не блокируется")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(check.isBlocked ? .red : .green)
            }
            if !check.filterNames.isEmpty {
                Text("Списки: \(check.filterNames.joined(separator: ", "))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            ForEach(check.rules.prefix(2), id: \.self) { rule in
                Text(rule)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            if check.isBlocked {
                Button {
                    Task {
                        await client.toggleBlockDomain(cleanDomain, block: false)
                        aghDone = true
                        toast = "В белом списке AGH: @@||\(cleanDomain)^"
                        Haptics.success()
                    }
                } label: {
                    Label(aghDone ? "Уже разрешено" : "Разрешить в AGH",
                          systemImage: "checkmark.shield")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(.green)
                        .glassPill(tint: .green, active: aghDone)
                }
                .buttonStyle(.plain)
                .disabled(aghDone)
            }
        }
        .padding(12)
        .glassCard(corner: 16, tint: check.isBlocked ? .red : .green, padding: 0)
    }

    private func dnsCard(_ check: (blocked: Int, allowed: Int, total: Int, reasons: [String],
                                   inDenylist: Bool, inAllowlist: Bool)) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: check.blocked > 0 ? "hand.raised.fill" : "checkmark.shield.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(check.blocked > 0 ? .red : .green)
                Text("NextDNS")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(check.blocked > 0 ? "\(check.blocked) из \(check.total) запросов" : "чисто")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(check.blocked > 0 ? .red : .green)
            }
            if !check.reasons.isEmpty {
                Text("Причина: \(check.reasons.joined(separator: ", "))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if check.inDenylist {
                Text("Домен лежит в своём чёрном списке профиля")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
            if check.blocked > 0 || check.inDenylist {
                Button {
                    Task {
                        _ = await nextdns.allowNow(cleanDomain)
                        dnsDone = true
                        toast = "В белом списке NextDNS: \(cleanDomain)"
                        Haptics.success()
                    }
                } label: {
                    Label(dnsDone ? "Уже разрешено" : "Разрешить в NextDNS",
                          systemImage: "checkmark.shield")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(.blue)
                        .glassPill(tint: .blue, active: dnsDone)
                }
                .buttonStyle(.plain)
                .disabled(dnsDone)
            }
        }
        .padding(12)
        .glassCard(corner: 16, tint: check.blocked > 0 ? .red : .blue, padding: 0)
    }

    private func routeCard(_ result: WhyResult) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.purple)
                Text("OpenClash")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(result.group?.isEmpty == false ? (result.group ?? "") : "без правила")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.purple)
            }
            if let node = result.node, !node.isEmpty {
                Text("Сейчас через узел: \(node)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if let rules = result.rules, !rules.isEmpty {
                ForEach(Array(rules.prefix(3).enumerated()), id: \.offset) { pair in
                    Text("\(pair.element.type) \(pair.element.payload) → \(pair.element.proxy)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            } else {
                Text("Своего правила нет — домен идёт по общему MATCH-маршруту.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Если сайт не открывается из-за маршрута — переключите узел группы «\(result.group ?? "FALLBACK")» в разделе OpenClash.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 16, tint: .purple, padding: 0)
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            ToolSectionHeader(title: "Что дальше", icon: "lightbulb.fill", tint: .orange)
            Text("• Разрешение в AGH — правило @@||\(cleanDomain.isEmpty ? "домен" : cleanDomain)^ в пользовательских правилах, действует сразу.\n• Разрешение в NextDNS добавляет домен в белый список профиля (для телефона вне дома).\n• Если оба чистые — дело в маршруте OpenClash или в самом сайте.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 16, padding: 0)
    }

    private func run() async {
        let name = cleanDomain
        guard name.contains(".") else {
            toast = "Нужен домен вида example.com"
            return
        }
        checking = true
        agh = nil
        dns = nil
        route = nil
        aghDone = false
        dnsDone = false
        async let a = client.checkDomain(name)
        async let b = nextdns.checkDomain(name)
        async let c = tools.whyBlockedOrRouted(domain: name)
        let (aghResult, dnsResult, routeResult) = await (a, b, c)
        agh = aghResult
        dns = dnsResult
        route = routeResult
        checking = false
        if aghResult == nil && dnsResult == nil && routeResult == nil {
            toast = "Ни один сервис не ответил"
        }
    }
}

// MARK: - Сценарии «Ушёл из дома / На ночь / Дома»

struct HomeScenariosCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var busy: String?
    @State private var toast: String?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Сценарии дома", icon: "house.fill", tint: accent)
            HStack(spacing: 7) {
                scenario(id: "away", title: "Ушёл из дома", icon: "figure.walk.departure",
                         tint: .orange, note: "гостевая сеть off, торренты на паузе")
                scenario(id: "night", title: "На ночь", icon: "moon.stars.fill",
                         tint: .indigo, note: "торренты на паузе, гостевая off")
                scenario(id: "home", title: "Дома", icon: "house.and.flag.fill",
                         tint: .green, note: "торренты качаются")
            }
            if let toast {
                Text(toast)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func scenario(id: String, title: String, icon: String, tint: Color, note: String) -> some View {
        Button {
            Haptics.tap()
            Task { await run(id: id) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .bold))
                    if busy == id { ProgressView().scaleEffect(0.5) }
                }
                .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(note)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .padding(8)
            .glassCard(corner: 13, padding: 0)
        }
        .buttonStyle(.plain)
        .disabled(busy != nil)
    }

    private func run(id: String) async {
        busy = id
        var steps: [String] = []
        switch id {
        case "away", "night":
            if await tools.guestOff() { steps.append("гостевая сеть выключена") }
            await router.torrentAction("pause_all", hash: "all")
            steps.append("торренты на паузе")
            await tools.loadPC()
            if let temp = tools.pc?.tempC {
                steps.append("ПК \(Int(temp))°")
            }
        default:
            await router.torrentAction("resume_all", hash: "all")
            steps.append("торренты снова качаются")
            if let guest = tools.guest, guest.enabled == true {
                steps.append("гостевая сеть включена")
            }
        }
        busy = nil
        toast = steps.joined(separator: " · ")
        Haptics.success()
    }
}
