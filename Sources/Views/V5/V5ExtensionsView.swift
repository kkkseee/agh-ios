import SwiftUI
import UIKit

// MARK: - v6.16: «Расширения и память»
//
// Тумблеры дополнительных служб роутера Flint 4 (CGI `/cgi-bin/extensions`):
// сверху — сколько RAM свободно и сколько расширений включено, ниже — карточки
// по группам «Тяжёлые», «Средние и лёгкие», «Выключены». У каждой карточки
// подробное описание (что это и что именно перестанет работать при выключении),
// бейдж занятой памяти и статус «Вкл · автозапуск» / «Выкл».
//
// Выключение = `/etc/init.d/<служба> stop` + убрать из автозапуска (для Samba —
// флаг nas.conf.samba_enable), включение = вернуть автозапуск и запустить.
// Критичные сервисы (AdGuard Home, OpenClash, cloudflared, Tailscale, xray,
// dnsmasq, SSH, uhttpd, nginx, Wi-Fi, cron) в белый список не входят и здесь
// не показываются: интернет, DNS, VPN, Wi-Fi и мост к ПК не отключаются.

struct V5ExtensionsView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    /// Целевое состояние тумблера на время запроса: пока идёт выключение или
    /// включение, на месте тумблера крутится спиннер (двойной клик не пройдёт).
    @State private var pending: [String: Bool] = [:]
    @State private var errorText: String?
    @State private var showError = false
    @State private var didLoad = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var items: [ExtensionInfo] { tools.extensions }
    private var heavy: [ExtensionInfo] { items.filter { $0.category == "heavy" } }
    private var light: [ExtensionInfo] { items.filter { $0.category == "light" } }
    private var off: [ExtensionInfo] { items.filter { $0.category == "off" || ($0.category != "heavy" && $0.category != "light") } }
    private var activeCount: Int { items.filter { $0.isOn }.count }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    memoryCard
                    hintCard
                    if items.isEmpty {
                        emptyCard
                    } else {
                        if !heavy.isEmpty { group("Тяжёлые", heavy, tint: .red) }
                        if !light.isEmpty { group("Средние и лёгкие", light, tint: accent) }
                        if !off.isEmpty { group("Выключены", off, tint: .secondary) }
                    }
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .refreshable { await tools.loadExtensions() }
            .softTopScrollEdgeEffect()
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Расширения и память")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if tools.isLoadingExtensions {
                        ProgressView().scaleEffect(0.75)
                    } else {
                        Button {
                            Haptics.tap()
                            Task { await tools.loadExtensions() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("Обновить список расширений")
                    }
                }
            }
            .task {
                if !didLoad {
                    didLoad = true
                    await tools.loadExtensions()
                }
            }
            .alert("Не получилось", isPresented: $showError) {
                Button("Понятно", role: .cancel) {}
            } message: {
                Text(errorText ?? "Роутер не ответил")
            }
        }
    }

    // MARK: - Память

    private var memoryCard: some View {
        let mem = tools.extensionsMemory
        let total = max(mem?.totalMb ?? 0, 1)
        let used = mem?.usedMb ?? 0
        let fraction = min(max(CGFloat(used) / CGFloat(total), 0), 1)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.16)).frame(width: 32, height: 32)
                    Image(systemName: "memorychip")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Свободно RAM")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(mem == nil ? "…" : "\(mem?.availableMb ?? 0) МБ")
                        .font(.system(size: 24, weight: .bold).monospacedDigit())
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text("включено")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Text("\(activeCount) из \(items.count)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(accent)
                        .frame(width: max(6, geo.size.width * fraction))
                }
            }
            .frame(height: 7)
            HStack(spacing: 6) {
                Text("Занято \(used) из \(mem?.totalMb ?? 0) МБ")
                Text("·")
                Text("Swap \(mem?.swapUsedMb ?? 0) из \(mem?.swapTotalMb ?? 0) МБ")
                Spacer(minLength: 0)
            }
            .font(.system(size: 9.5).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var hintCard: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.green)
            Text("Интернет, DNS, VPN, Wi-Fi и мост к ПК здесь не отключаются. Тумблеры управляют только дополнительными службами: память освобождается сразу, а включение возвращает службу одним нажатием и ставит её в автозапуск.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .glassCard(corner: 14, tint: nil, padding: 0)
    }

    private var emptyCard: some View {
        HStack(spacing: 8) {
            if tools.isLoadingExtensions { ProgressView().scaleEffect(0.8) }
            Text(tools.isLoadingExtensions
                 ? "Читаю список расширений с роутера…"
                 : (tools.lastError ?? "Список расширений не пришёл. Нажми «Обновить» ещё раз."))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassCard(corner: 16, tint: nil, padding: 0)
    }

    // MARK: - Группы и карточки

    @ViewBuilder
    private func group(_ title: String, _ list: [ExtensionInfo], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .kerning(0.6)
                    .foregroundStyle(tint.opacity(0.85))
                Text("\(list.count)")
                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            ForEach(list) { item in
                extensionCard(item)
            }
        }
    }

    private func extensionCard(_ item: ExtensionInfo) -> some View {
        let working = tools.extensionWorking == item.id
        let on = pending[item.id] ?? item.isOn
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title ?? item.id)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                    badgesRow(item)
                }
                Spacer(minLength: 4)
                if working {
                    ProgressView()
                        .scaleEffect(0.8)
                        .frame(width: 46, height: 30)
                } else {
                    Toggle("", isOn: Binding(
                        get: { pending[item.id] ?? item.isOn },
                        set: { newValue in
                            Haptics.tap()
                            toggle(item, to: newValue)
                        }
                    ))
                    .labelsHidden()
                    .tint(accent)
                    .controlSize(.small)
                    .frame(width: 46)
                    .accessibilityLabel((item.title ?? item.id) + (on ? ", выключить" : ", включить"))
                }
            }
            if let text = item.description, !text.isEmpty {
                Text(text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning = item.warning, !warning.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text(warning)
                        .font(.system(size: 9.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.orange)
            }
            if let impact = item.impact, !impact.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 9, weight: .semibold))
                    Text(impact)
                        .font(.system(size: 9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassCard(corner: 16, tint: nil, padding: 0)
    }

    @ViewBuilder
    private func badgesRow(_ item: ExtensionInfo) -> some View {
        HStack(spacing: 5) {
            if item.running == true {
                Text("\((item.rssMb ?? 0)) МБ")
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .foregroundStyle(accent)
                    .background(accent.opacity(0.14), in: Capsule())
                if (item.swapMb ?? 0) > 0 {
                    Text("+\((item.swapMb ?? 0)) swap")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .foregroundStyle(.orange)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
            }
            Text(statusText(item))
                .font(.system(size: 9, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .foregroundStyle(statusTint(item))
                .background(statusTint(item).opacity(0.14), in: Capsule())
        }
    }

    private func statusText(_ item: ExtensionInfo) -> String {
        let run = item.running == true
        let en = item.enabled == true
        if run && en { return "Вкл · автозапуск" }
        if run && !en { return "Вкл · без автозапуска" }
        if !run && en { return "Автозапуск · не запущено" }
        return "Выкл"
    }

    private func statusTint(_ item: ExtensionInfo) -> Color {
        if item.running == true { return .green }
        if item.enabled == true { return .orange }
        return .secondary
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ToolSectionHeader(title: "Как это работает", icon: "info.circle", tint: accent)
            Text("Выключение останавливает службу и убирает её из автозапуска — после перезагрузки роутера она сама не поднимется. Включение возвращает автозапуск и запускает службу одним нажатием; статус «Вкл · автозапуск» появляется только когда процесс реально поднялся. Службы, которые были выключены намеренно (Локатор, Vaultwarden, Appleseum), остаются внизу — включай их, только если снова нужны.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Переключение

    @MainActor
    private func toggle(_ item: ExtensionInfo, to newValue: Bool) {
        guard tools.extensionWorking == nil else { return }
        pending[item.id] = newValue
        Task { @MainActor in
            let err = await tools.setExtension(item.id, enabled: newValue)
            pending[item.id] = nil
            if let err {
                errorText = err
                showError = true
                Haptics.error()
            } else {
                Haptics.success()
            }
        }
    }
}
