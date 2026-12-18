import SwiftUI
import UIKit

// MARK: - v6.7: «Ключи и CID» (PKeyMaster)
//
// Серверная часть — CGI `/cgi-bin/pkey` на Flint 4:
//  • CID по IID через ntriver.org API (50/54/63 цифры);
//  • проверка ключа через pkeytool.com API: продукт, тип MAK/Retail/OEM,
//    остаток MAK-активаций;
//  • живые ленты ключей: pkeytool.com/CK/ShareKeys (только живые) и
//    kichhoat24h.com/category/2 (темы Alive) — кэш на SSD 10 минут;
//  • сохранённые ключи и CID на SSD (chmod 600) с поиском по названию.

struct V5PKeyView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Identifiable {
        case cid = "CID"
        case check = "Ключ"
        case feeds = "Ленты"
        case saved = "Сохранённые"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .cid
    @State private var iidText = ""
    @State private var cidTitle = ""
    @State private var keyText = ""
    @State private var keyTitle = ""
    @State private var search = ""
    @State private var copied: String?
    @State private var confirmDelete: PKeyItem?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var savedFiltered: [PKeyItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tools.pkeyItems }
        return tools.pkeyItems.filter { it in
            let hay = [it.title, it.key, it.cid, it.product, it.type, it.licenseType, it.note]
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
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Ключи и CID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if tools.pkeyItems.isEmpty { _ = await tools.loadPKey() }
                if tools.pkeyFeedPkeytool.isEmpty && tools.pkeyFeedKichhoat.isEmpty {
                    _ = await tools.loadPKeyFeeds(refresh: false)
                }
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
        }
    }

    // MARK: - Переключатель вкладок

    private var tabPicker: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { t in
                V5Chip(title: t.rawValue, tint: accent, active: tab == t) { tab = t }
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
            Button {
                Haptics.tap()
                tools.pkeyMessage = nil
                Task { _ = await tools.pkeyGetCid(iid: iidText) }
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
                codeBlock(title: "CID", value: r.cidFormatted ?? r.cid ?? "", copyValue: r.cid ?? r.cidFormatted ?? "")
                codeBlock(title: "IID", value: r.iidFormatted ?? r.iid ?? "", copyValue: r.iid ?? "")
                TextField("Название для сохранения (необязательно)", text: $cidTitle)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    Haptics.tap()
                    let title = cidTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        _ = await tools.pkeySaveCid(iid: r.iid ?? iidDigits,
                                                    cid: r.cid ?? "",
                                                    title: title.isEmpty ? (r.product ?? "") : title,
                                                    product: r.product ?? "")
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
            Text("Генерация CID расходует один слот активации Microsoft. Для офлайн-активации Windows/Office после исчерпания онлайн-активаций.")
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

    // MARK: - Проверить ключ

    private var checkCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerCard(icon: "checkmark.seal.fill",
                       title: "Проверить ключ",
                       subtitle: "pkeytool.com · продукт, тип и остаток MAK")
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
                codeBlock(title: "Ключ", value: r.key ?? keyText, copyValue: r.key ?? keyText)
                TextField("Название для сохранения (необязательно)", text: $keyTitle)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    Haptics.tap()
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
                               subtitle: "pkeytool.com · kichhoat24h.com — кэш на SSD 10 мин")
                    Spacer(minLength: 4)
                    Button {
                        Haptics.tap()
                        Task { _ = await tools.loadPKeyFeeds(refresh: true) }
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
                if let err = tools.pkeyFeedsError, !err.isEmpty {
                    Text(err).font(.system(size: 9.5)).foregroundStyle(.orange)
                }
            }
            .padding(12)
            .glassCard(corner: 18, tint: accent, padding: 0)

            // pkeytool.com — ключи с остатком
            VStack(alignment: .leading, spacing: 8) {
                ToolSectionHeader(title: "pkeytool.com · проверенные ключи (\(tools.pkeyFeedPkeytool.count))",
                                  icon: "key.fill", tint: .blue)
                if tools.pkeyFeedPkeytool.isEmpty {
                    emptyLine(tools.isLoadingPKeyFeeds ? "Загружаю ленту…" : "Пока пусто — нажмите «Обновить»")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(tools.pkeyFeedPkeytool.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Divider().opacity(0.22).padding(.leading, 8) }
                            pkeytoolRow(entry)
                        }
                    }
                    .glassCard(corner: 16, padding: 4)
                }
            }

            // kichhoat24h — живые темы
            VStack(alignment: .leading, spacing: 8) {
                ToolSectionHeader(title: "kichhoat24h.com · темы Alive (\(tools.pkeyFeedKichhoat.count))",
                                  icon: "bolt.circle", tint: .purple)
                if tools.pkeyFeedKichhoat.isEmpty {
                    emptyLine(tools.isLoadingPKeyFeeds ? "Загружаю ленту…" : "Пока пусто — нажмите «Обновить»")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(tools.pkeyFeedKichhoat.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Divider().opacity(0.22).padding(.leading, 8) }
                            kichhoatRow(entry)
                        }
                    }
                    .glassCard(corner: 16, padding: 4)
                    Text("На kichhoat24h ключи публикуются в темах (вход на сайт) — здесь только живые темы Alive; ключи с pkeytool.com копируются одним тапом.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func pkeytoolRow(_ e: PKeyFeedEntry) -> some View {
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
            if let key = e.key, !key.isEmpty {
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
                }
            }
            Spacer(minLength: 4)
            badge("Alive", color: .green)
            if let urlStr = e.url, let url = URL(string: urlStr) {
                Link(destination: url) {
                    Image(systemName: "safari")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 26, height: 26)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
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
            let val = item.kind == "cid" ? (item.cid ?? "") : (item.key ?? "")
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
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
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
