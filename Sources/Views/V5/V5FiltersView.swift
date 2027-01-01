import SwiftUI
import UIKit

// MARK: - v5.2 (build 43): «Фильтры и правила» в едином стиле V5
//
// В v5.0–5.1 этот экран был длинной `Form` из `FiltersAndSettingsView`:
// секции с заголовками, системные `Toggle`, шевроны — внутри нового каркаса
// читалось как чужое окно. Но именно здесь лежит всё, что защищает дом:
// списки блокировок, свои правила, временные разрешения, DNS-перезаписи.
//
// Здесь тот же набор, собранный карточками V5. Ничего не удалено:
//  * добавление домена (разрешить / заблокировать) — из шапки v4.2.4;
//  * временные разрешения видны всегда, с обратным отсчётом и «снять»;
//  * списки блокировок: тумблер, число правил, дата обновления;
//  * параметры DNS и кэша — как страница «Управление · DNS»;
//  * свои правила: поиск, добавление, удаление и корзина с возвратом;
//  * DNS-перезаписи: добавление и удаление прямо здесь (раньше — отдельной
//    шторкой `RewritesView`).
//
// Тема, Face ID, уведомления, сброс кэшей остались в «Ещё» (там их место).

struct V5FiltersView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var newDomain = ""
    @State private var newRule = ""
    @State private var ruleSearch = ""
    @State private var rewriteDomain = ""
    @State private var rewriteAnswer = ""
    @State private var pendingRewrite: AGHRewrite?
    @State private var busyRewrite = false
    @State private var showTrash = false
    @State private var showAllRules = false
    @State private var toast: String?
    /// v5.3.4: правило, которое сейчас правим (карандаш рядом со строкой).
    @State private var editTarget: EditRuleTarget?
    @State private var editText = ""
    @State private var savingEdit = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var userRules: [String] {
        (client.filtering?.user_rules ?? [])
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var shownRules: [String] {
        let q = ruleSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return userRules }
        return userRules.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            SmoothListHost(groups: filterGroups)
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Фильтры и правила")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task {
                            await client.refreshFilters()
                            await client.refreshAll()
                            flash("Списки обновлены")
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityLabel("Обновить списки блокировок")
                }
            }
            .refreshable { await reload() }
            .task { await reload() }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
            // v5.3.4: правка своего правила — карандашом в строке.
            .sheet(item: $editTarget) { target in
                editRuleSheet(target.rule)
            }
            .confirmationDialog("Удалить перезапись?",
                                isPresented: Binding(
                                    get: { pendingRewrite != nil },
                                    set: { if !$0 { pendingRewrite = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    guard let item = pendingRewrite else { return }
                    pendingRewrite = nil
                    Haptics.warning()
                    Task { _ = await client.deleteRewrite(item) }
                }
                Button("Отмена", role: .cancel) { pendingRewrite = nil }
            } message: {
                if let item = pendingRewrite {
                    Text("\(item.domain) → \(item.answer)")
                }
            }
        }
    }

    // MARK: - v6.39: «Фильтры и правила» на нативном UIKit-списке (как «Журнал»)

    /// Карточки-сводки и строки списков (блоклисты, свои правила, корзина,
    /// DNS-перезаписи) — переиспользуемые ячейки `UITableView` (`SmoothListHost`).
    private var filterGroups: [SmoothGroup] {
        func card(_ tint: Color) -> SmoothCardStyle {
            SmoothCardStyle(corner: 18, padding: 12, tint: tint, horizontalInset: 14,
                            topSpacing: 0, bottomSpacing: 10, dividerLeading: 40,
                            showsDividers: false, rowSpacing: 9)
        }

        var groups: [SmoothGroup] = []
        groups.append(SmoothGroup(id: "flt.summary",
                                  rows: [padRow(id: "summary", version: summaryVersion) { summary }],
                                  spacing: 0, bottomSpacing: 10))
        groups.append(SmoothGroup(id: "flt.add",
                                  rows: [padRow(id: "add", version: "add-domain|\(accent)") { addDomainCard }],
                                  spacing: 0, bottomSpacing: 10))
        groups.append(SmoothGroup(id: "flt.temp",
                                  rows: [padRow(id: "temp", version: tempVersion) { tempAllowCard }],
                                  spacing: 0, bottomSpacing: 10))

        // Списки блокировок — каждая строка списка отдельная ячейка (v6.40: чистая UIKit).
        var blockRows: [SmoothRow] = []
        let filters = client.filtering?.filters ?? []
        blockRows.append(SmoothRow(id: "header", version: "blh|\(filters.count)|\(accent)") { self.blocklistsHeaderRow })
        if filters.isEmpty {
            blockRows.append(SmoothRow(id: "empty", version: "bl-empty") {
                Text("AdGuard Home не отдал списки — обновите экран.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            })
        } else {
            for list in filters {
                blockRows.append(nativeFilterListRow(list))
            }
        }
        groups.append(SmoothGroup(id: "flt.blocklists", rows: blockRows, card: card(accent)))

        groups.append(SmoothGroup(id: "flt.dns",
                                  rows: [padRow(id: "dns", version: dnsVersion) { dnsCard }],
                                  spacing: 0, bottomSpacing: 10))

        groups.append(SmoothGroup(id: "flt.rules", rows: rulesCardRows, card: card(.purple)))
        groups.append(SmoothGroup(id: "flt.rewrites", rows: rewritesCardRows, card: card(.indigo)))
        groups.append(SmoothGroup(id: "flt.footer",
                                  rows: [padRow(id: "footer", version: "flt-footer") { filterFooterRow }],
                                  spacing: 0, bottomSpacing: 26))
        return groups
    }

    private func padRow<Content: View>(id: String, version: String, @ViewBuilder content: @escaping () -> Content) -> SmoothRow {
        SmoothRow(id: id, version: version) {
            content().padding(.horizontal, 14)
        }
    }

    // MARK: v6.40: дешёвые версии строк-карточек

    private var summaryVersion: String {
        "sum|\(client.enabledListRules)|\(client.userRulesCount)|\(client.tempRules.count)|\(accent)"
    }

    private var tempVersion: String {
        "temp|\(client.tempRules.map { "\($0.domain)=\($0.leftText)" }.joined(separator: ","))|\(accent)"
    }

    private var dnsVersion: String {
        guard let d = client.dnsInfo else { return "dns|none" }
        return "dns|\(d.upstream_mode ?? "")|\(d.cache_enabled == true)|\(d.cache_size ?? 0)|\(d.cache_optimistic == true)|\(d.cache_ttl_min ?? 0)|\(d.cache_ttl_max ?? 0)|\(d.ratelimit ?? 0)"
    }

    // MARK: v6.40: строки «Фильтров и правил» — чистые UIKit-ячейки (`NativeRowCell`)

    private func nativeFilterListRow(_ list: FilterList) -> SmoothRow {
        var cfg = NativeRowConfig(title: list.name)
        cfg.titleSize = 12.5
        cfg.titleWeight = .medium
        cfg.subtitle = "\(list.rules_count) правил"
        cfg.subtitleSize = 9.5
        cfg.subtitleMonoDigits = true
        if list.enabled {
            cfg.badge = NativeRowBadge(text: "активен", tint: nativeColor(accent))
        }
        if let updated = list.last_updated, !updated.isEmpty {
            cfg.trail = shortDate(updated)
        }
        cfg.toggle = NativeRowToggle(isOn: list.enabled, tint: nativeColor(accent)) { value in
            Haptics.tap()
            Task { await client.toggleFilterList(list, enabled: value) }
        }
        cfg.hPad = 0
        cfg.vPad = 3
        cfg.trailingSpacing = 9
        return SmoothRow(id: "bl.\(list.id)",
                         version: "bl|\(list.enabled)|\(list.rules_count)|\(list.name)|\(list.last_updated ?? "")|\(accent)",
                         native: cfg)
    }

    private func nativeRuleRow(_ rule: String) -> SmoothRow {
        var cfg = NativeRowConfig(title: rule)
        cfg.titleMono = true
        cfg.titleSize = 10.5
        cfg.titleWeight = .regular
        cfg.titleColor = .label
        cfg.hPad = 0
        cfg.vPad = 2
        cfg.trailingSpacing = 2
        cfg.buttons = [
            NativeRowButton(icon: "pencil", tint: nativeColor(accent), style: .icon, width: 24, height: 22,
                            action: {
                                Haptics.tap()
                                editText = rule
                                client.rulesError = nil
                                editTarget = EditRuleTarget(rule: rule)
                            }, accessibility: "Изменить правило"),
            NativeRowButton(icon: "trash", tint: nativeColor(.red), style: .icon, width: 24, height: 22,
                            action: {
                                Haptics.warning()
                                Task { await client.removeUserRule(rule) }
                            }, accessibility: "Удалить правило")
        ]
        return SmoothRow(id: "rule.\(rule)", version: "r|\(rule)|\(accent)", native: cfg)
    }

    private func nativeTrashRow(_ rule: String) -> SmoothRow {
        var cfg = NativeRowConfig(title: rule)
        cfg.titleMono = true
        cfg.titleSize = 10
        cfg.titleWeight = .regular
        cfg.titleColor = .secondaryLabel
        cfg.hPad = 0
        cfg.vPad = 1
        cfg.trailingSpacing = 4
        cfg.buttons = [
            NativeRowButton(title: "Вернуть", tint: nativeColor(.green), style: .capsule, fontSize: 9.5, hInset: 7, vInset: 3,
                            action: {
                                Haptics.success()
                                Task { await client.restoreDeletedRule(rule) }
                            }, accessibility: "Вернуть правило")
        ]
        return SmoothRow(id: "trash.\(rule)", version: "tr|\(rule)|\(accent)", native: cfg)
    }

    private func nativeRewriteRow(_ item: AGHRewrite) -> SmoothRow {
        var cfg = NativeRowConfig(title: item.domain)
        cfg.titleMono = true
        cfg.titleSize = 11.5
        cfg.titleWeight = .medium
        cfg.subtitle = item.answer
        cfg.subtitleMonospaced = true
        cfg.subtitleSize = 10
        cfg.hPad = 0
        cfg.vPad = 2
        cfg.trailingSpacing = 4
        cfg.buttons = [
            NativeRowButton(icon: "trash", tint: nativeColor(.red), style: .icon, width: 24, height: 22,
                            action: {
                                Haptics.warning()
                                pendingRewrite = item
                            }, accessibility: "Удалить перезапись")
        ]
        return SmoothRow(id: "rw.\(item.id)", version: "rw|\(item.domain)|\(item.answer)|\(accent)", native: cfg)
    }

    private var filterFooterRow: some View {
        Text("Списки, правила и перезаписи меняются сразу на всём AdGuard Home: вся домашняя сеть и устройства через VPN.")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
    }

    // MARK: Строки «Списков блокировок»

    private var blocklistsHeaderRow: some View {
        HStack(spacing: 6) {
            ToolSectionHeader(title: "Списки блокировок", icon: "list.bullet.rectangle", tint: accent)
            Spacer(minLength: 4)
            Text("\(client.filtering?.filters?.count ?? 0)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func filterListRow(_ list: FilterList) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(list.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text("\(list.rules_count) правил")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if list.enabled {
                        Text("активен")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                    if let updated = list.last_updated, !updated.isEmpty {
                        Text(shortDate(updated))
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { list.enabled },
                set: { value in
                    Haptics.tap()
                    Task { await client.toggleFilterList(list, enabled: value) }
                }
            ))
            .labelsHidden()
            .tint(accent)
            .controlSize(.mini)
        }
        .padding(.vertical, 3)
    }

    // MARK: Строки «Своих правил»

    private var rulesCardRows: [SmoothRow] {
        var rows: [SmoothRow] = []
        rows.append(SmoothRow(id: "header", version: "h|\(userRules.count)") { self.rulesHeaderRow })
        rows.append(SmoothRow(id: "search", version: "flt-rules-search") { self.rulesSearchRow })
        rows.append(SmoothRow(id: "input", version: "flt-rules-input|\(accent)") { self.rulesInputRow })
        if let deleted = client.lastDeletedRule {
            rows.append(SmoothRow(id: "deleted", version: "del|\(deleted.rule)") {
                self.rulesDeletedRow(deleted)
            })
        }
        if let error = client.rulesError {
            rows.append(SmoothRow(id: "error", version: "err|\(error)") {
                self.rulesErrorRow(error)
            })
        }
        let visible = showAllRules ? shownRules : Array(shownRules.prefix(12))
        if visible.isEmpty {
            rows.append(SmoothRow(id: "empty", version: "empty|\(userRules.isEmpty)|\(ruleSearch)|\(accent)") {
                Text(self.userRules.isEmpty
                     ? "Своих правил нет: добавьте домен выше или заблокируйте его из журнала."
                     : "По запросу «\(self.ruleSearch)» своих правил нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            })
        } else {
            for rule in visible {
                rows.append(nativeRuleRow(rule))
            }
        }
        if shownRules.count > 12 {
            rows.append(SmoothRow(id: "more", version: "more|\(showAllRules)|\(shownRules.count)|\(accent)") {
                self.rulesMoreRow
            })
        }
        rows.append(SmoothRow(id: "divider", version: "div") {
            Divider().opacity(0.28)
        })
        rows.append(SmoothRow(id: "trashToggle", version: "trash|\(showTrash)|\(client.deletedRulesHistory.count)") {
            self.rulesTrashToggleRow
        })
        if showTrash {
            if client.deletedRulesHistory.isEmpty {
                rows.append(SmoothRow(id: "trash.empty", version: "trash-empty") {
                    Text("Корзина пуста. Удалённые правила появятся здесь.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                })
            } else {
                for rule in client.deletedRulesHistory {
                    rows.append(nativeTrashRow(rule))
                }
                rows.append(SmoothRow(id: "trash.clear", version: "trash-clear|\(accent)") { self.trashClearRow })
            }
        }
        return rows
    }

    private var rulesHeaderRow: some View {
        HStack(spacing: 6) {
            ToolSectionHeader(title: "Свои правила", icon: "hand.raised", tint: .purple)
            Spacer(minLength: 4)
            Text("\(userRules.count)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var rulesSearchRow: some View {
        V5SearchField(placeholder: "Поиск по своим правилам", text: $ruleSearch, tint: .purple)
    }

    private var rulesInputRow: some View {
        HStack(spacing: 7) {
            TextField("||example.com^ или @@||site.com^", text: $newRule)
                .font(.system(size: 11.5, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Button {
                let rule = newRule.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rule.isEmpty else { return }
                newRule = ""
                Haptics.success()
                Task { await client.addUserRule(rule) }
            } label: {
                Text("Добавить")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: false)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func rulesDeletedRow(_ deleted: (rule: String, index: Int)) -> some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Удалено правило")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(deleted.rule)
                    .font(.system(size: 10, design: .monospaced))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.success()
                Task { await client.undoDeleteUserRule() }
            } label: {
                Text("Вернуть")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(.green)
                    .glassPill(tint: .green)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.green.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func rulesErrorRow(_ error: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.orange)
            Text(error)
                .font(.system(size: 9.5))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func ruleLineRow(_ rule: String) -> some View {
        HStack(spacing: 7) {
            Text(rule)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                editText = rule
                client.rulesError = nil
                editTarget = EditRuleTarget(rule: rule)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Изменить правило")
            Button {
                Haptics.warning()
                Task { await client.removeUserRule(rule) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Удалить правило")
        }
        .padding(.vertical, 2)
    }

    private var rulesMoreRow: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.2)) { showAllRules.toggle() }
        } label: {
            Text(showAllRules ? "Свернуть" : "Ещё \(shownRules.count - 12) правил")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rulesTrashToggleRow: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.2)) { showTrash.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "trash")
                    .font(.system(size: 10, weight: .semibold))
                Text("Корзина удалённых (\(client.deletedRulesHistory.count))")
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                Image(systemName: showTrash ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func trashRuleRow(_ rule: String) -> some View {
        HStack(spacing: 7) {
            Text(rule)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                Haptics.success()
                Task { await client.restoreDeletedRule(rule) }
            } label: {
                Text("Вернуть")
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(.green)
                    .glassPill(tint: .green)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 1)
    }

    private var trashClearRow: some View {
        Button {
            Haptics.tap()
            client.clearDeletedHistory()
        } label: {
            Text("Очистить корзину")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.red)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Строки «DNS-перезаписей»

    private var rewritesCardRows: [SmoothRow] {
        var rows: [SmoothRow] = []
        rows.append(SmoothRow(id: "header", version: "h|\(client.rewrites.count)") { self.rewritesHeaderRow })
        rows.append(SmoothRow(id: "desc", version: "desc") { self.rewritesDescRow })
        rows.append(SmoothRow(id: "input", version: "flt-rw-input|\(accent)") { self.rewritesInputRow })
        rows.append(SmoothRow(id: "add", version: "add|\(busyRewrite)|\(rewriteDomain.isEmpty)|\(rewriteAnswer.isEmpty)") {
            self.rewritesAddRow
        })
        if client.rewrites.isEmpty {
            rows.append(SmoothRow(id: "empty", version: "rw-empty") {
                Text("Пока пусто: перезаписей нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            })
        } else {
            for item in client.rewrites {
                rows.append(nativeRewriteRow(item))
            }
        }
        return rows
    }

    private var rewritesHeaderRow: some View {
        HStack(spacing: 6) {
            ToolSectionHeader(title: "DNS-перезаписи", icon: "arrow.triangle.2.circlepath", tint: .indigo)
            Spacer(minLength: 4)
            Text("\(client.rewrites.count)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var rewritesDescRow: some View {
        Text("Свой адрес для принтера, NAS и умного дома: AdGuard Home ответит указанным IP вместо настоящего.")
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rewritesInputRow: some View {
        HStack(spacing: 6) {
            TextField("printer.home", text: $rewriteDomain)
                .font(.system(size: 11, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            TextField("192.168.8.50", text: $rewriteAnswer)
                .font(.system(size: 11, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    private var rewritesAddRow: some View {
        Button {
            addRewrite()
        } label: {
            HStack(spacing: 5) {
                if busyRewrite {
                    ProgressView().scaleEffect(0.65)
                } else {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text("Добавить перезапись")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(.indigo)
            .glassPill(tint: .indigo, active: false)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busyRewrite || rewriteDomain.isEmpty || rewriteAnswer.isEmpty)
    }

    private func rewriteLineRow(_ item: AGHRewrite) -> some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.domain)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Text(item.answer)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.warning()
                pendingRewrite = item
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Удалить перезапись")
        }
        .padding(.vertical, 2)
    }

    // MARK: - Сводка

    private var summary: some View {
        HStack(spacing: 6) {
            StatTile(title: "В списках", value: "\(client.enabledListRules)",
                     caption: "правил загружено", tint: accent, icon: "list.bullet")
            StatTile(title: "Свои", value: "\(client.userRulesCount)",
                     caption: "правил в AGH", tint: .blue, icon: "hand.raised")
            StatTile(title: "На время", value: "\(client.tempRules.count)",
                     caption: "разрешений", tint: .green, icon: "clock.badge.checkmark")
        }
    }

    // MARK: - Добавить домен

    private var addDomainCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Добавить домен", icon: "globe", tint: accent)
            V5SearchField(placeholder: "example.com", text: $newDomain, tint: accent)
            HStack(spacing: 7) {
                Button {
                    addDomain(block: false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Разрешить")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(.green)
                    .glassPill(tint: .green, active: false)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    addDomain(block: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Заблокировать")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(.red)
                    .glassPill(tint: .red, active: false)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Временные разрешения

    private var tempAllowCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Временные разрешения", icon: "clock.badge.checkmark", tint: .green)
                Text("\(client.tempRules.count)")
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.green)
            }

            if client.tempRules.isEmpty {
                Text("Сейчас нет активных разрешений. Домен, открытый из журнала на 15 минут, появится здесь с обратным отсчётом.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(client.tempRules) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.domain)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            Text("осталось \(item.leftText)")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Haptics.warning()
                            Task { _ = await client.cancelTempRule(item) }
                        } label: {
                            Text("Снять")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .foregroundStyle(.red)
                                .glassPill(tint: .red)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .green, padding: 0)
    }

    // MARK: - Списки блокировок

    private var blocklistsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Списки блокировок", icon: "list.bullet.rectangle", tint: accent)
                Spacer(minLength: 4)
                Text("\(client.filtering?.filters?.count ?? 0)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let filters = client.filtering?.filters, !filters.isEmpty {
                ForEach(filters) { list in
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(list.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                Text("\(list.rules_count) правил")
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if list.enabled {
                                    Text("активен")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .foregroundStyle(accent)
                                        .background(accent.opacity(0.14), in: Capsule())
                                }
                                if let updated = list.last_updated, !updated.isEmpty {
                                    Text(shortDate(updated))
                                        .font(.system(size: 9).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 4)
                        Toggle("", isOn: Binding(
                            get: { list.enabled },
                            set: { value in
                                Haptics.tap()
                                Task { await client.toggleFilterList(list, enabled: value) }
                            }
                        ))
                        .labelsHidden()
                        .tint(accent)
                        .controlSize(.mini)
                    }
                    .padding(.vertical, 3)
                }
            } else {
                Text("AdGuard Home не отдал списки — обновите экран.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - DNS и кэш

    private var dnsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "DNS и кэш", icon: "server.rack", tint: .blue)
            if let dns = client.dnsInfo {
                InfoRow(name: "Режим upstream", value: dns.upstream_mode ?? "—", mono: true)
                InfoRow(name: "Кэш", value: dns.cache_enabled == true
                        ? "включён, лимит \((dns.cache_size ?? 0) / 1024 / 1024) МБ" : "выключен",
                        tint: dns.cache_enabled == true ? .green : .secondary)
                InfoRow(name: "Optimistic cache", value: dns.cache_optimistic == true ? "да" : "нет")
                InfoRow(name: "Min / Max TTL", value: "\(dns.cache_ttl_min ?? 0)с / \(dns.cache_ttl_max ?? 0)с", mono: true)
                InfoRow(name: "Rate limit", value: "\(dns.ratelimit ?? 0)", mono: true)
            } else {
                Text("Параметры DNS придут вместе с настройками AdGuard Home.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    // MARK: - Свои правила

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Свои правила", icon: "hand.raised", tint: .purple)
                Spacer(minLength: 4)
                Text("\(userRules.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            V5SearchField(placeholder: "Поиск по своим правилам", text: $ruleSearch, tint: .purple)

            HStack(spacing: 7) {
                TextField("||example.com^ или @@||site.com^", text: $newRule)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Button {
                    let rule = newRule.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rule.isEmpty else { return }
                    newRule = ""
                    Haptics.success()
                    Task { await client.addUserRule(rule) }
                } label: {
                    Text("Добавить")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundStyle(accent)
                        .glassPill(tint: accent, active: false)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if let deleted = client.lastDeletedRule {
                HStack(spacing: 7) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Удалено правило")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                        Text(deleted.rule)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        Haptics.success()
                        Task { await client.undoDeleteUserRule() }
                    } label: {
                        Text("Вернуть")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(.green)
                            .glassPill(tint: .green)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.green.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let error = client.rulesError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if shownRules.isEmpty {
                Text(userRules.isEmpty
                     ? "Своих правил нет: добавьте домен выше или заблокируйте его из журнала."
                     : "По запросу «\(ruleSearch)» своих правил нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let visible = showAllRules ? shownRules : Array(shownRules.prefix(12))
                ForEach(visible, id: \.self) { rule in
                    HStack(spacing: 7) {
                        Text(rule)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            Haptics.tap()
                            editText = rule
                            client.rulesError = nil
                            editTarget = EditRuleTarget(rule: rule)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Изменить правило")
                        Button {
                            Haptics.warning()
                            Task { await client.removeUserRule(rule) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Удалить правило")
                    }
                    .padding(.vertical, 2)
                }
                if shownRules.count > 12 {
                    Button {
                        Haptics.tap()
                        withAnimation(.easeInOut(duration: 0.2)) { showAllRules.toggle() }
                    } label: {
                        Text(showAllRules ? "Свернуть" : "Ещё \(shownRules.count - 12) правил")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().opacity(0.28)

            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.2)) { showTrash.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Корзина удалённых (\(client.deletedRulesHistory.count))")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 4)
                    Image(systemName: showTrash ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showTrash {
                if client.deletedRulesHistory.isEmpty {
                    Text("Корзина пуста. Удалённые правила появятся здесь.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(client.deletedRulesHistory, id: \.self) { rule in
                        HStack(spacing: 7) {
                            Text(rule)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button {
                                Haptics.success()
                                Task { await client.restoreDeletedRule(rule) }
                            } label: {
                                Text("Вернуть")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .foregroundStyle(.green)
                                    .glassPill(tint: .green)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 1)
                    }
                    Button {
                        Haptics.tap()
                        client.clearDeletedHistory()
                    } label: {
                        Text("Очистить корзину")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }

    // MARK: - DNS-перезаписи

    private var rewritesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "DNS-перезаписи", icon: "arrow.triangle.2.circlepath", tint: .indigo)
                Spacer(minLength: 4)
                Text("\(client.rewrites.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("Свой адрес для принтера, NAS и умного дома: AdGuard Home ответит указанным IP вместо настоящего.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                TextField("printer.home", text: $rewriteDomain)
                    .font(.system(size: 11, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                TextField("192.168.8.50", text: $rewriteAnswer)
                    .font(.system(size: 11, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Button {
                addRewrite()
            } label: {
                HStack(spacing: 5) {
                    if busyRewrite {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text("Добавить перезапись")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(.indigo)
                .glassPill(tint: .indigo, active: false)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(busyRewrite || rewriteDomain.isEmpty || rewriteAnswer.isEmpty)

            if client.rewrites.isEmpty {
                Text("Пока пусто: перезаписей нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(client.rewrites) { item in
                    HStack(spacing: 7) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.domain)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            Text(item.answer)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Haptics.warning()
                            pendingRewrite = item
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Удалить перезапись")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }

    // MARK: - Действия

    private func reload() async {
        // v5.3.4: сначала именно правила — без них запись в `set_rules` запрещена.
        if client.filtering == nil || !client.hasLoadedFiltering {
            await client.refreshFiltering()
        }
        if client.dnsInfo == nil { await client.refreshAll() }
        if client.rewrites.isEmpty { await client.loadRewrites() }
        client.loadTempRulesIfNeeded()
    }

    // MARK: - Правка правила (v5.3.4)

    /// Обёртка, чтобы `.sheet(item:)` открывался по строке правила.
    private struct EditRuleTarget: Identifiable {
        let rule: String
        var id: String { rule }
    }

    private func editRuleSheet(_ rule: String) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Правило AdGuard Home")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                TextEditor(text: $editText)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 88, maxHeight: 140)
                    .padding(8)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text("Меняется только эта строка: остальные правила, включая добавленные с других устройств, остаются как есть.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                if let error = client.rulesError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .navigationTitle("Изменить правило")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        editTarget = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saveEdit(rule)
                    } label: {
                        if savingEdit {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Text("Сохранить").font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .disabled(savingEdit || editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func saveEdit(_ rule: String) {
        let value = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        savingEdit = true
        Task {
            let ok = await client.editUserRule(rule, to: value)
            savingEdit = false
            guard ok else { return }
            editTarget = nil
            Haptics.success()
            flash("Правило изменено")
        }
    }

    private func addDomain(block: Bool) {
        let domain = newDomain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !domain.isEmpty, domain.contains(".") else {
            Haptics.error()
            flash("Нужен домен вида example.com")
            return
        }
        newDomain = ""
        Haptics.success()
        Task { await client.toggleBlockDomain(domain, block: block) }
        flash(block ? "Заблокирован: \(domain)" : "Разрешён: \(domain)")
    }

    private func addRewrite() {
        let domain = rewriteDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = rewriteAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domain.isEmpty, !answer.isEmpty else { return }
        busyRewrite = true
        Haptics.select()
        Task {
            _ = await client.addRewrite(domain: domain, answer: answer)
            busyRewrite = false
            rewriteDomain = ""
            rewriteAnswer = ""
        }
    }

    private func flash(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeInOut(duration: 0.3)) { toast = nil }
        }
    }

    /// «2026-12-09T22:15:00Z» → «09.12 22:15»: дата обновления списка без шума.
    private func shortDate(_ raw: String) -> String {
        let prefix = String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ")
        let parts = prefix.split(separator: " ")
        guard parts.count == 2 else { return prefix }
        let date = parts[0].split(separator: "-")
        guard date.count == 3 else { return prefix }
        return "\(date[2]).\(date[1]) \(parts[1])"
    }
}

// MARK: - v5.2: DNS-перезаписи отдельной шторкой (для строки в «Ещё»)
//
// Та же карточка, что внутри «Фильтров и правил», но самостоятельным экраном:
// старая шторка `RewritesView` осталась для классического интерфейса.

struct V5RewritesSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var domain = ""
    @State private var answer = ""
    @State private var pending: AGHRewrite?
    @State private var busy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 12) {
                    formCard
                    listCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("DNS-перезаписи")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .task {
                if client.rewrites.isEmpty { await client.loadRewrites() }
            }
            .confirmationDialog("Удалить перезапись?",
                                isPresented: Binding(
                                    get: { pending != nil },
                                    set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    guard let item = pending else { return }
                    pending = nil
                    Haptics.warning()
                    Task { _ = await client.deleteRewrite(item) }
                }
                Button("Отмена", role: .cancel) { pending = nil }
            } message: {
                if let item = pending {
                    Text("\(item.domain) → \(item.answer)")
                }
            }
        }
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Новая перезапись", icon: "plus.circle", tint: accent)
            HStack(spacing: 6) {
                TextField("printer.home", text: $domain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                TextField("192.168.8.50", text: $answer)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            Button {
                guard !domain.isEmpty, !answer.isEmpty else { return }
                busy = true
                Haptics.select()
                Task {
                    _ = await client.addRewrite(domain: domain, answer: answer)
                    busy = false
                    domain = ""
                    answer = ""
                }
            } label: {
                HStack(spacing: 5) {
                    if busy {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text("Добавить перезапись")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(accent)
                .glassPill(tint: accent, active: false)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(busy || domain.isEmpty || answer.isEmpty)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Перезаписи", icon: "arrow.triangle.2.circlepath", tint: .indigo)
                Spacer(minLength: 4)
                Text("\(client.rewrites.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if client.rewrites.isEmpty {
                Text("Пока пусто.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(client.rewrites) { item in
                    HStack(spacing: 7) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.domain)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            Text(item.answer)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Haptics.warning()
                            pending = item
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Удалить перезапись")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }
}
