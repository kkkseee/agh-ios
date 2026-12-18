import SwiftUI
import UIKit

// MARK: - v6.7: двойной Speedtest — «Прямой РФ» и «Зарубежный VPN»
//
// Серверная часть — CGI `/cgi-bin/speedtest` на Flint 4:
//  • direct — российский сервер speedtest.selectel.ru, правило OpenClash
//    GEOIP,RU → DIRECT (идёт напрямую через провайдера);
//  • vpn — Cloudflare speedtest через прокси OpenClash 127.0.0.1:7893
//    (MATCH → FALLBACK, выходной IP/страна из заголовков Cloudflare).
// История последних замеров хранится на SSD (JSONL, 30 записей).

struct V5SpeedtestView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var current: SpeedtestRunResponse? { tools.speedtestResult }

    /// Пока замер не запускали в этой сессии — показываем последний из истории.
    private var fallback: SpeedtestHistoryItem? { tools.speedtestHistory.first }

    private var directSide: SpeedtestSide? {
        current?.direct ?? fallback?.direct
    }

    private var vpnSide: SpeedtestSide? {
        current?.vpn ?? fallback?.vpn
    }

    private var lastTime: String {
        current?.ts ?? fallback?.time ?? ""
    }

    private var lastElapsedMs: Int? {
        current?.elapsedMs ?? fallback?.elapsedMs
    }

    private var lastRunText: String? {
        guard !lastTime.isEmpty else { return nil }
        var line = "Последний замер: \(lastTime)"
        if let ms = lastElapsedMs {
            line += " · \(String(format: "%.1f", Double(ms) / 1000)) с"
        }
        return line
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    controlCard
                    HStack(alignment: .top, spacing: 8) {
                        sideCard(directSide, title: "Прямой РФ", icon: "flag.fill",
                                 tint: .blue, placeholder: "Selectel · DIRECT")
                        sideCard(vpnSide, title: "VPN (OpenClash)", icon: "lock.shield.fill",
                                 tint: .purple, placeholder: "Cloudflare · :7893")
                    }
                    detailsCard
                    historyCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Speedtest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if tools.speedtestHistory.isEmpty { _ = await tools.loadSpeedtestHistory() }
            }
            .refreshable { _ = await tools.loadSpeedtestHistory() }
        }
    }

    // MARK: - Запуск

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 32, height: 32)
                    Image(systemName: "speedometer")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Скорость интернета: два маршрута")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Прямой РФ (Selectel, DIRECT) и VPN (Cloudflare через OpenClash)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            Button {
                Haptics.tap()
                Task { _ = await tools.runSpeedtest() }
            } label: {
                HStack(spacing: 8) {
                    if tools.isRunningSpeedtest {
                        ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 12, weight: .semibold))
                    }
                    Text(tools.isRunningSpeedtest ? "Идёт замер…" : "Запустить тест")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.isRunningSpeedtest)

            if tools.isRunningSpeedtest {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView().progressViewStyle(.linear).tint(accent)
                    Text("Прямой РФ (скачивание/загрузка) → VPN (скачивание/загрузка)…")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            if let line = lastRunText {
                Text(line)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            if let err = tools.speedtestError, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Карточки двух маршрутов

    private func sideCard(_ s: SpeedtestSide?, title: String, icon: String,
                          tint: Color, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .bold)).lineLimit(1)
                Spacer(minLength: 2)
                if s?.ok == true {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                } else if s != nil {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            }
            .foregroundStyle(tint)

            if let s {
                if let down = s.downMbps {
                    Text(mbpsText(down))
                        .font(.system(size: 24, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("Мбит/с ↓")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Text("—")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("нет данных")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 0) {
                    miniMetric(icon: "arrow.up", value: s.upMbps.map { mbpsText($0) } ?? "—")
                    Spacer(minLength: 2)
                    miniMetric(icon: "timer", value: s.pingMs.map { msText($0) } ?? "—")
                }
                if let ip = s.ip, !ip.isEmpty {
                    Text(ip)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let isp = s.isp, !isp.isEmpty {
                    Text(shortOrg(isp))
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let c = s.country, !c.isEmpty {
                    Text([s.city, c].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if let err = s.error, !err.isEmpty {
                    Text(err).font(.system(size: 8.5)).foregroundStyle(.orange).lineLimit(2)
                }
            } else {
                Text("—")
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(.tertiary)
                Text(placeholder)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .glassCard(corner: 16, tint: tint, padding: 0)
    }

    private func miniMetric(icon: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 8, weight: .bold))
                Text(value).font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
            }
            .foregroundStyle(.secondary)
            Text(icon == "timer" ? "пинг, мс" : "Мбит/с загрузка")
                .font(.system(size: 7.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    // MARK: - Подробности

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Подробности маршрутов", icon: "info.circle", tint: .secondary)
            detailRow(title: "Прямой РФ", side: directSide, tint: .blue)
            Divider().opacity(0.25)
            detailRow(title: "VPN (OpenClash)", side: vpnSide, tint: .purple)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    @ViewBuilder
    private func detailRow(title: String, side: SpeedtestSide?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(title).font(.system(size: 12, weight: .bold))
                Spacer(minLength: 4)
                Text(side?.route ?? "—").font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let s = side {
                kv("Сервер", s.server ?? "—")
                kv("Пинг", s.pingMs.map { msText($0) + " мс" } ?? "—")
                kv("Скачивание", s.downMbps.map { mbpsText($0) + " Мбит/с" } ?? "—")
                kv("Загрузка", s.upMbps.map { mbpsText($0) + " Мбит/с" } ?? "—")
                kv("IP", s.ip?.isEmpty == false ? s.ip! : "—")
                kv("Провайдер", s.isp?.isEmpty == false ? s.isp! : "—")
                if let c = s.country, !c.isEmpty {
                    kv("Гео", [s.city, c].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                }
            } else {
                Text("Ещё не меряли").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(key).font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 76, alignment: .leading)
            Text(value).font(.system(size: 10, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - История

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ToolSectionHeader(title: "История (\(tools.speedtestHistory.count))", icon: "clock.arrow.circlepath", tint: .secondary)
                Spacer()
                if tools.isLoadingSpeedtestHistory {
                    ProgressView().scaleEffect(0.7).frame(width: 14, height: 14)
                }
            }
            if tools.speedtestHistory.isEmpty {
                Text("Замеров ещё не было.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(tools.speedtestHistory.prefix(12).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().opacity(0.22) }
                        historyRow(item)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func historyRow(_ item: SpeedtestHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.time ?? "—")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                historySide("РФ", side: item.direct, tint: .blue)
                historySide("VPN", side: item.vpn, tint: .purple)
            }
        }
        .padding(.vertical, 6)
    }

    private func historySide(_ label: String, side: SpeedtestSide?, tint: Color) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 9, weight: .heavy)).foregroundStyle(tint)
            if let s = side {
                Text("↓\(s.downMbps.map { mbpsText($0) } ?? "—")")
                Text("↑\(s.upMbps.map { mbpsText($0) } ?? "—")")
                Text("\(s.pingMs.map { msText($0) } ?? "—")мс")
            } else {
                Text("—")
            }
        }
        .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(.primary)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ToolSectionHeader(title: "Как меряется", icon: "info.circle", tint: .secondary)
            Text("Прямой РФ — российский сервер speedtest.selectel.ru: по правилам OpenClash (GEOIP,RU → DIRECT) трафик идёт напрямую через провайдера, в обход VPN. VPN — Cloudflare speedtest через локальный прокси OpenClash 127.0.0.1:7893 (MATCH → FALLBACK); страна и IP выхода — из заголовков Cloudflare. Пинг — медиана трёх коротких HTTP-запросов; скачивание ~25 МБ, загрузка ~5 МБ.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Формат

    private func mbpsText(_ v: Double) -> String {
        v >= 100 ? String(format: "%.0f", v) : (v >= 10 ? String(format: "%.1f", v) : String(format: "%.2f", v))
    }

    private func msText(_ v: Double) -> String {
        v < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    /// «AS8359 MTS PJSC» → «MTS PJSC» (короткая подпись в карточке).
    private func shortOrg(_ org: String) -> String {
        let parts = org.split(separator: " ")
        if let first = parts.first, first.hasPrefix("AS"), parts.count > 1 {
            return parts.dropFirst().joined(separator: " ")
        }
        return org
    }
}
