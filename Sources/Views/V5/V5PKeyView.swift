import SwiftUI
import UIKit
import Foundation

// MARK: - v6.7: «Ключи и CID» (PKeyMaster), v6.8: правки Fibeo
//
// Серверная часть — CGI `/cgi-bin/pkey` на Flint 4:
//  • CID по IID через ntriver.org API / Microsoft BatchActivation (50/54/63 цифры);
//  • проверка ключа: продукт, тип MAK/Retail/OEM, остаток MAK-активаций;
//  • живые ленты ключей: pkeytool.com, kichhoat24h.com и jike.info — кэш на SSD;
//  • сохранённые ключи и CID на SSD (chmod 600);
//  • история получения CID за 30 дней (`action=cid_history`).
//
// v6.8 (build 65):
//  • CID и IID копируются строго с дефисами — как на экране (группы по 6 и 7);
//  • на вкладке CID есть необязательное поле ключа: он уходит на сервер,
//    сохраняется вместе с CID и виден в результате; из проверки ключа —
//    кнопка «Получить CID для этого ключа» сразу подставляет ключ;
//  • клавиатура скрывается тапом по пустому месту и кнопкой «Скрыть клавиатуру»
//    над клавиатурой;
//  • вкладка «История» — полученные CID за 30 дней с SSD;
//  • поиск по всей ленте (продукт, тип, ключ) — запрос `feeds&q=…` + фильтр.

struct V5PKeyView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Identifiable {
        case cid = "CID"
        case check = "Ключ"
        case feeds = "Ленты"
        case history = "История"
        case saved = "Сохранённые"
        var id: String { rawValue }
    }

    private struct BrowserTarget: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    @State private var tab: Tab = .cid
    @State private var iidText = ""
    @State private var cidKey = ""
    @State private var cidTitle = ""
    @State private var keyText = ""
    @State private var keyTitle = ""
    @State private var search = ""
    @State private var feedSearch = ""
    @State private var copied: String?
    @State private var confirmDelete: PKeyItem?
    @State private var browserTarget: BrowserTarget?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var savedFiltered: [PKeyItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tools.pkeyItems }
        return tools.pkeyItems.filter { it in
            let hay = [it.title, it.key, it.cid, it.iid, it.product, it.type, it.licenseType, it.note]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            return q.split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    tabPicker
                    switch tab {
                    case .cid: cidCard
                    case .check: checkCard
                    case .feeds: feedsCards
                    case .history: historyCard
                    case .saved: savedCard
                    }
                    if let error = tools.pkeyError, !error.isEmpty {
                        noteLine(error, color: .orange)
                    }
                    if let msg = tools.pkeyMessage, !msg.isEmpty {
                        noteLine(msg, color: accent)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(
                AuroraBackground(accent: accent).opacity(0.9)
                    .contentShape(Rectangle())
                    .onTapGesture { hideKeyboard() }
            )
            .navigationTitle("Ключи и CID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Скрыть клавиатуру") { hideKeyboard() }
                }
            }
            .task {
                applyPendingDeepLink()
                if tools.pkeyItems.isEmpty { _ = await tools.loadPKey() }
                if tools.pkeyFeedPkeytool.isEmpty && tools.pkeyFeedKichhoat.isEmpty
                    && tools.pkeyFeedJike.isEmpty {
                    _ = await tools.loadPKeyFeeds()
                }
            }
            .onChange(of: tab) { _, newTab in
                if newTab == .history { Task { _ = await tools.loadPKeyCidHistory() } }
            }
            .alert("Удалить запись?",
                   isPresented: Binding(get: { confirmDelete != nil },
                                        set: { if !$0 { confirmDelete = nil } })) {
                Button("Удалить", role: .destructive) {
                    if let item = confirmDelete { Task { _ = await tools.pkeyDelete(id: item.id) } }
                    confirmDelete = nil
                }
                Button("Отмена", role: .cancel) { confirmDelete = nil }
            } message: {
                Text(confirmDelete?.title ?? "")
            }
            .sheet(item: $browserTarget) { target in
                V5BrowserView(initialURL: target.url)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }

    // MARK: - Клавиатура и deep link

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }

    /// `aghmanager://cid?iid=…` кладёт IID и вкладку в UserDefaults —
    /// экран забирает их при открытии.
    private func applyPendingDeepLink() {
        let defs = UserDefaults.standard
        if let iid = defs.string(forKey: AGHDeepLink.iidKey),
           !iid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            iidText = iid
        }
        defs.removeObject(forKey: AGHDeepLink.iidKey)
        if let raw = defs.string(forKey: AGHDeepLink.pkeyTabKey), !raw.isEmpty {
            switch raw.lowercased() {
            case "cid": tab = .cid
            case "check", "key": tab = .check
            case "feeds": tab = .feeds
            case "history": tab = .history
            case "saved": tab = .saved
            default: break
            }
        }
        defs.removeObject(forKey: AGHDeepLink.pkeyTabKey)
    }

    // MARK: - Переключатель вкладок

    private var tabPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Tab.allCases) { t in
                    V5Chip(title: t.rawValue, tint: accent, active: tab == t) {
                        hideKeyboard()
                        tab = t
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Получить CID

    private var cidCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerCard(icon: "number.circle.fill",
                       title: "Получить CID по IID",
                       subtitle: "ntriver.org · Microsoft Visual / Batch API")
            TextField("IID (50, 54 или 63 цифры, можно с пробелами/дефисами)", text: $iidText)
                .font(.system(size: 13, design: .monospaced))
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            HStack {
                Text("\(iidDigits.count) цифр")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(iidDigits.count == 63 || iidDigits.count == 54 || iidDigits.count == 50
                                     ? .green : .secondary)
                Spacer()
                if !iidText.isEmpty {
                    Button("Очистить") { iidText = "" }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            // v6.8: необязательный ключ — от какого ключа получен этот IID.
            TextField("Ключ, от которого IID (необязательно)", text: $cidKey)
                .font(.system(size: 12.5, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .onChange(of: cidKey) { _, newValue in
                    let clean = newValue.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
                    let limited = String(clean.prefix(29))
                    if limited != newValue { cidKey = limited }
                }
            Button {
                Haptics.tap()
                hideKeyboard()
                tools.pkeyMessage = nil
                Task { _ = await tools.pkeyGetCid(iid: iidText, key: cidKey) }
            } label: {
                HStack(spacing: 8) {
                    if tools.isLoadingPKeyCid {
                        ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "key.horizontal.fill").font(.system(size: 12, weight: .semibold))
                    }
                    Text(tools.isLoadingPKeyCid ? "Получаю CID…" : "Получить CID")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.isLoadingPKeyCid || iidDigits.isEmpty)

            if let r = tools.pkeyCid, r.ok == true {
                Divider().opacity(0.3)
                if let product = r.product, !product.isEmpty {
                    Text(product).font(.system(size: 12.5, weight: .bold))
                }
                if let pid = r.pid, !pid.isEmpty {
                    Text("PID: \(pid)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
                // v6.8: копируем ровно то, что на экране — с дефисами.
                let cidShown = cidDisplay(r)
                let iidShown = iidDisplay(r)
                codeBlock(title: "CID", value: cidShown, copyValue: cidShown)
                codeBlock(title: "IID", value: iidShown, copyValue: iidShown)
                let keyShown = displayKey(r.key, fallback: cidKey)
                if !keyShown.isEmpty {
                    codeBlock(title: "Ключ", value: keyShown, copyValue: keyShown)
                }
                TextField("Название для сохранения (необязательно)", text: $cidTitle)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    Haptics.tap()
                    hideKeyboard()
                    let title = cidTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let saveKey = displayKey(r.key, fallback: cidKey)
                    Task {
                        _ = await tools.pkeySaveCid(iid: r.iid ?? iidDigits,
                                                    cid: r.cid ?? "",
                                                    title: title.isEmpty ? (r.product ?? "") : title,
                                                    product: r.product ?? "",
                                                    key: saveKey)
                    }
                } label: {
                    Label("Сохранить CID на SSD", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.green.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
                .disabled(tools.pkeyWorking)
            }
            Text("Генерация CID расходует один слот активации Microsoft. Для офлайн-активации Windows/Office после исчерпания онлайн-активаций. Каждый полученный CID сохраняется в «Истории» на 30 дней.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var iidDigits: String {
        iidText.filter { $0.isNumber }
    }

    /// Группы цифр через дефис: CID — по 6, IID — по 7 (как форматирует сервер).
    private static func dashGroups(_ raw: String, size: Int) -> String {
        let digits = raw.filter { $0.isNumber }
        guard digits.count > size else { return raw }
        var out: [String] = []
        var idx = digits.startIndex
        while idx < digits.endIndex {
            let next = digits.index(idx, offsetBy: size, limitedBy: digits.endIndex) ?? digits.endIndex
            out.append(String(digits[idx..<next]))
            idx = next
        }
        return out.joined(separator: "-")
    }

    private func cidDisplay(_ r: PKeyCidResponse) -> String {
        if let f = r.cidFormatted, !f.isEmpty { return f }
        let raw = r.cid ?? ""
        return raw.contains("-") ? raw : Self.dashGroups(raw, size: 6)
    }

    private func iidDisplay(_ r: PKeyCidResponse) -> String {
        if let f = r.iidFormatted, !f.isEmpty { return f }
        let raw = r.iid ?? iidDigits
        if raw.contains("-") { return raw }
        // Как форматирует сервер: 63 цифры — по 7, 50/54 — по 6.
        let block = raw.filter { $0.isNumber }.count == 63 ? 7 : 6
        return Self.dashGroups(raw, size: block)
    }

    private func displayKey(_ serverKey: String?, fallback: String) -> String {
        let a = (serverKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { return a }
        return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Проверить ключ

    private var checkCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerCard(icon: "checkmark.seal.fill",
                       title: "Проверить ключ",
                       subtitle: "продукт, тип и остаток MAK — Microsoft / pkeytool.com")
            TextField("XXXXX-XXXXX-XXXXX-XXXXX-XXXXX", text: $keyText)
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .onChange(of: keyText) { _, newValue in
                    let clean = newValue.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
                    if clean != newValue { keyText = String(clean.prefix(29)) }
                }
            Button {
                Haptics.tap()
                hideKeyboard()
                tools.pkeyMessage = nil
                Task { _ = await tools.pkeyCheckKey(keyText) }
            } label: {
                HStack(spacing: 8) {
                    if tools.isLoadingPKeyCheck {
                        ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                    }
                    Text(tools.isLoadingPKeyCheck ? "Проверяю…" : "Проверить ключ")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.isLoadingPKeyCheck || keyText.count < 25)

            if let r = tools.pkeyCheck, r.ok == true {
                Divider().opacity(0.3)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(r.product ?? "—")
                        .font(.system(size: 13, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    badge(r.alive == true ? "живой" : "не активен",
                          color: r.alive == true ? .green : .red)
                }
                HStack(spacing: 6) {
                    if let type = r.type, !type.isEmpty {
                        badge(type, color: .blue)
                    }
                    if let lt = r.licenseType, !lt.isEmpty {
                        badge(lt, color: .secondary)
                    }
                    if let cfg = r.keyConfig, !cfg.isEmpty {
                        Text(cfg).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let rem = r.remaining {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(rem)")
                            .font(.system(size: 28, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(rem > 0 ? .green : .red)
                        Text("активаций MAK осталось")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                } else if let ac = r.activeCount, !ac.isEmpty {
                    Text("Активностей: \(ac)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                if let pid = r.pid, !pid.isEmpty {
                    Text("ePID: \(pid)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                let shownKey = r.key ?? keyText
                codeBlock(title: "Ключ", value: shownKey, copyValue: shownKey)
                // v6.8: сразу перейти к CID с этим ключом.
                Button {
                    Haptics.select()
                    hideKeyboard()
                    cidKey = shownKey
                    if let p = r.product, !p.isEmpty, cidTitle.isEmpty { cidTitle = p }
                    tools.pkeyCid = nil
                    tab = .cid
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "number.circle.fill").font(.system(size: 12, weight: .semibold))
                        Text("Получить CID для этого ключа")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 10)
                    .background(accent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                TextField("Название для сохранения (необязательно)", text: $keyTitle)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    Haptics.tap()
                    hideKeyboard()
                    let title = keyTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        _ = await tools.pkeySaveKey(key: r.key ?? keyText,
                                                    title: title.isEmpty ? (r.product ?? "") : title,
                                                    product: r.product ?? "",
                                                    type: r.type ?? "",
                                                    remaining: r.remaining)
                    }
                } label: {
                    Label("Сохранить ключ на SSD", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.green.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
                .disabled(tools.pkeyWorking)
            }
            Text("Проверка не расходует активации: запрос идёт без проверки MAK-кода ошибки (makcode=0).")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Живые ленты

    private var feedsCards: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    headerCard(icon: "dot.radiowaves.left.and.right",
                               title: "Живые ленты ключей",
                               subtitle: "pkeytool.com · kichhoat24h.com · jike.info — кэш на SSD 10 мин")
                    Spacer(minLength: 4)
                    Button {
                        Haptics.tap()
                        hideKeyboard()
                        Task { _ = await tools.loadPKeyFeeds(q: feedSearch, refresh: true) }
                    } label: {
                        HStack(spacing: 4) {
                            if tools.isLoadingPKeyFeeds {
                                ProgressView().scaleEffect(0.7).frame(width: 12, height: 12)
                            } else {
                                Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                            }
                            Text("Обновить").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .glassPill(tint: accent, active: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(tools.isLoadingPKeyFeeds)
                }
                // v6.8: поиск по всей ленте — продукт, тип, ключ.
                V5SearchField(placeholder: "Поиск по всей ленте: продукт, тип, ключ…",
                              text: $feedSearch, tint: accent)
                if let err = tools.pkeyFeedsError, !err.isEmpty {
                    Text(err).font(.system(size: 9.5)).foregroundStyle(.orange)
                }
            }
            .padding(12)
            .glassCard(corner: 18, tint: accent, padding: 0)

            feedSection(title: "pkeytool.com · проверенные ключи",
                        icon: "key.fill", tint: .blue,
                        entries: filterFeed(tools.pkeyFeedPkeytool))
            feedSection(title: "jike.info · ключи",
                        icon: "bolt.horizontal.fill", tint: .indigo,
                        entries: filterFeed(tools.pkeyFeedJike))
            feedSection(title: "kichhoat24h.com · темы Alive",
                        icon: "bolt.circle", tint: .purple,
                        entries: filterFeed(tools.pkeyFeedKichhoat),
                        note: "На kichhoat24h ключи публикуются в темах (вход на сайт) — здесь только живые темы Alive; ссылка открывается во встроенном браузере.")
        }
        .task(id: feedSearch) {
            // пауза в наборе — потом спросить сервер с q= (серверный поиск)
            try? await Task.sleep(nanoseconds: 450_000_000)
            if Task.isCancelled { return }
            _ = await tools.loadPKeyFeeds(q: feedSearch, refresh: false)
        }
    }

    /// v6.9: локальный фильтр лент повторяет серверный `_norm_product_text`
    /// из `cgi-bin/pkey`: «Win 8.1» / «Windows 8.1» / «Win 10» / «Office24» / «Office 2024»
    /// находятся одинаково (раньше `windows 8.1` отбрасывал `Win 8.1` и показывал 0).
    private static func normalizedProductText(_ raw: String) -> String {
        var t = " " + raw + " "
        let rules: [(String, String)] = [
            (#"\bwin\s*(7|8|8\.1|10|11)\b"#, "windows $1 win$1"),
            (#"\bwindows\s*(7|8|8\.1|10|11)\b"#, "windows $1 win$1"),
            (#"\boffice\s*24\b"#, "office 2024 office24"),
            (#"\boffice\s*20(16|19|21|24)\b"#, "office 20$1 office$1"),
        ]
        for (pattern, template) in rules {
            t = t.replacingOccurrences(of: pattern, with: template,
                                       options: [.regularExpression, .caseInsensitive])
        }
        return t
    }

    private static func tokenMatches(_ token: String, in hay: String) -> Bool {
        if !token.isEmpty, token.allSatisfy({ $0.isNumber }) {
            let escaped = NSRegularExpression.escapedPattern(for: token)
            return hay.range(of: "(?<![0-9])" + escaped + "(?![0-9])",
                             options: [.regularExpression]) != nil
        }
        return hay.contains(token)
    }

    private func filterFeed(_ entries: [PKeyFeedEntry]) -> [PKeyFeedEntry] {
        let q = feedSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        // v6.9: если сервер уже ответил именно на этот запрос (`feeds&q=`),
        // доверяем его фильтру целиком (он знает и license_type/sub_type,
        // и сокращения Win/Office). Пока ответ в пути — фильтруем локально
        // с той же нормализацией.
        if tools.pkeyFeedsQuery == q { return entries }
        let tokens = q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return entries.filter { e in
            let raw = [e.product, e.type, e.key, e.author, e.status, e.count, e.source, e.time]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            let hay = Self.normalizedProductText(raw)
            return tokens.allSatisfy { Self.tokenMatches($0, in: hay) }
        }
    }

    @ViewBuilder
    private func feedSection(title: String, icon: String, tint: Color,
                             entries: [PKeyFeedEntry], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "\(title) (\(entries.count))", icon: icon, tint: tint)
            if entries.isEmpty {
                emptyLine(tools.isLoadingPKeyFeeds ? "Загружаю ленту…"
                          : (feedSearch.isEmpty ? "Пока пусто — нажмите «Обновить»" : "Ничего не найдено"))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().opacity(0.22).padding(.leading, 8) }
                        feedRow(entry)
                    }
                }
                .glassCard(corner: 16, padding: 4)
                if let note {
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private func feedRow(_ e: PKeyFeedEntry) -> some View {
        if let key = e.key, !key.isEmpty {
            pkeytoolRow(e, key: key)
        } else {
            kichhoatRow(e)
        }
    }

    private func pkeytoolRow(_ e: PKeyFeedEntry, key: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(e.product ?? "—")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                if let rem = e.remaining {
                    badge("\(rem) шт.", color: rem > 0 ? .green : .red)
                } else if let c = e.count, !c.isEmpty {
                    badge(c, color: .secondary)
                }
                if let type = e.type, !type.isEmpty, type != "—" {
                    badge(type, color: .blue)
                }
            }
            HStack(spacing: 6) {
                Button {
                    copy(key)
                } label: {
                    HStack(spacing: 5) {
                        Text(key)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                        Image(systemName: copied == key ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                        Spacer(minLength: 0)
                        if let tm = e.time, !tm.isEmpty {
                            Text(tm).font(.system(size: 8.5)).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    .foregroundStyle(copied == key ? Color.green : accent)
                }
                .buttonStyle(.plain)
                if let urlStr = e.url, let url = URL(string: urlStr) {
                    Button {
                        Haptics.tap()
                        browserTarget = BrowserTarget(url: url)
                    } label: {
                        Image(systemName: "safari")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }

    private func kichhoatRow(_ e: PKeyFeedEntry) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.product ?? "—")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                HStack(spacing: 5) {
                    if let a = e.author, !a.isEmpty {
                        Text(a).font(.system(size: 9.5)).foregroundStyle(.secondary)
                    }
                    if let tm = e.time, !tm.isEmpty {
                        Text("· \(tm)").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                    }
                    if let st = e.status, !st.isEmpty {
                        Text("· \(st)").font(.system(size: 9.5)).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            badge("Alive", color: .green)
            if let urlStr = e.url, let url = URL(string: urlStr) {
                Button {
                    Haptics.tap()
                    browserTarget = BrowserTarget(url: url)
                } label: {
                    Image(systemName: "safari")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }

    // MARK: - История CID (30 дней на SSD)

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                headerCard(icon: "clock.arrow.circlepath",
                           title: "История получения CID",
                           subtitle: "30 дней на SSD · /agh_keys/cid_history.json")
                Spacer(minLength: 4)
                Button {
                    Haptics.tap()
                    Task { _ = await tools.loadPKeyCidHistory() }
                } label: {
                    HStack(spacing: 4) {
                        if tools.isLoadingPKeyHistory {
                            ProgressView().scaleEffect(0.7).frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                        }
                        Text("Обновить").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .glassPill(tint: accent, active: true)
                }
                .buttonStyle(.plain)
                .disabled(tools.isLoadingPKeyHistory)
            }
            if tools.pkeyCidHistory.isEmpty {
                emptyLine(tools.isLoadingPKeyHistory ? "Загружаю историю…"
                          : "Истории пока нет — полученные CID появятся здесь")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(tools.pkeyCidHistory.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().opacity(0.22).padding(.leading, 8) }
                        historyRow(item)
                    }
                }
                .glassCard(corner: 16, padding: 4)
            }
            Text("Каждый успешный запрос CID сохраняется на SSD роутера вместе с продуктом, IID, ключом и PID; записи старше 30 дней удаляются автоматически.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func historyRow(_ item: PKeyCidHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.product?.isEmpty == false ? item.product! : "CID")
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                let st = item.stamp
                if !st.isEmpty {
                    Text(st).font(.system(size: 8.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            if let pid = item.pid, !pid.isEmpty {
                Text("PID: \(pid)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            let cidShown = item.cidFormatted
                ?? ((item.cid ?? "").contains("-") ? (item.cid ?? "") : Self.dashGroups(item.cid ?? "", size: 6))
            if !cidShown.isEmpty { copyRow(title: "CID", value: cidShown) }
            let rawIid = item.iid ?? ""
            let iidShown = item.iidFormatted
                ?? (rawIid.contains("-") ? rawIid
                    : Self.dashGroups(rawIid, size: rawIid.filter { $0.isNumber }.count == 63 ? 7 : 6))
            if !iidShown.isEmpty { copyRow(title: "IID", value: iidShown, small: true) }
            if let key = item.key, !key.isEmpty { copyRow(title: "Ключ", value: key, small: true) }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }

    private func copyRow(title: String, value: String, small: Bool = false) -> some View {
        Button { copy(value) } label: {
            HStack(spacing: 5) {
                Text(title.uppercased())
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 34, alignment: .leading)
                Text(value)
                    .font(.system(size: small ? 10 : 11, weight: .semibold, design: .monospaced))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: copied == value ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(copied == value ? Color.green : accent)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Сохранённые

    private var savedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            V5SearchField(placeholder: "Поиск: Office 2016, Windows, CID…", text: $search, tint: accent)
            if savedFiltered.isEmpty {
                emptyLine(tools.isLoadingPKey ? "Загружаю…"
                          : (search.isEmpty ? "Сохранённых ключей и CID пока нет" : "Ничего не найдено"))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(savedFiltered.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().opacity(0.22).padding(.leading, 10) }
                        savedRow(item)
                    }
                }
                .glassCard(corner: 16, padding: 4)
            }
            Text("Хранятся на SSD роутера в /agh_keys/keys.json (права 600): копирование в один тап, удаление — корзина.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func savedRow(_ item: PKeyItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: item.kind == "cid" ? "number.circle.fill" : "key.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(item.kind == "cid" ? Color.purple : accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title?.isEmpty == false ? item.title! : (item.product ?? "—"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let p = item.product, !p.isEmpty, p != item.title {
                        Text(p).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let type = item.type, !type.isEmpty { badge(type, color: .blue) }
                if let rem = item.remaining { badge("\(rem)", color: rem > 0 ? .green : .red) }
                Button {
                    Haptics.tap()
                    confirmDelete = item
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.85))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
            // v6.8: строго с дефисами, как на экране.
            let val = savedValue(item)
            if !val.isEmpty {
                Button { copy(val) } label: {
                    HStack(spacing: 5) {
                        Text(val)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .lineLimit(2)
                        Image(systemName: copied == val ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                        Spacer(minLength: 0)
                        if let created = item.created, !created.isEmpty {
                            Text(created).font(.system(size: 8.5)).foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(copied == val ? Color.green : accent)
                }
                .buttonStyle(.plain)
            }
            if item.kind == "cid", let k = item.key, !k.isEmpty {
                Text("Ключ: \(k)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }

    private func savedValue(_ item: PKeyItem) -> String {
        if item.kind == "cid" {
            let raw = item.cid ?? ""
            return raw.contains("-") ? raw : Self.dashGroups(raw, size: 6)
        }
        return item.key ?? ""
    }

    // MARK: - Общие мелочи

    private func headerCard(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(accent.opacity(0.14)).frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13.5, weight: .bold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func codeBlock(title: String, value: String, copyValue: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .kerning(0.5)
                .foregroundStyle(.tertiary)
            Button { copy(copyValue) } label: {
                HStack(spacing: 6) {
                    Text(value.isEmpty ? "—" : value)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: copied == copyValue ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(copied == copyValue ? Color.green : accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.15), in: Capsule())
            .lineLimit(1)
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 16)
    }

    private func noteLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func copy(_ value: String) {
        guard !value.isEmpty else { return }
        UIPasteboard.general.string = value
        Haptics.success()
        copied = value
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copied == value { copied = nil }
        }
    }
}
