import SwiftUI
import UIKit

// MARK: - v6.5: «Друзьям» — ссылки на файлы SSD и общий доступ по SFTPGo
//
// Два серверных CGI, которые появились после аудита 17-12-2026:
//   * `/cgi-bin/links` — одноразовые HTTPS-ссылки на файл SSD (и .ipa для
//     установки с iPhone: itms-services требует HTTPS). Ссылка живёт N дней
//     и N скачиваний, сам файл при этом остаётся только на SSD;
//   * `/cgi-bin/sftpgo` — SFTPGo 2.8.0 на `127.0.0.1:8097/2022`: временный
//     пользователь с доступом к одной папке SSD и ссылки на папку для друзей.
//
// Всё меняется только из дома и только с ключом `X-AGH-Token` (6.5 его
// прикладывает сам). Наружу открыт только внешний HTTPS-адрес роутера.

struct V5SharingView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Identifiable {
        case links = "Ссылки на файлы"
        case sftp = "Доступ по SFTP"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .links
    @State private var newLink = false
    @State private var newUser = false
    @State private var newShareFor: String?
    @State private var copied: String?
    @State private var confirmDeleteLink: FileShareLink?
    @State private var confirmDeleteUser: SftpUser?
    @State private var confirmDeleteShare: SftpShare?
    @State private var message: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var sftp: SftpgoState? { tools.sftpgo }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    picker
                    if tab == .links { linksSection } else { sftpSection }
                    if let message {
                        Text(message)
                            .font(.system(size: 10))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    note
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Друзьям")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Menu {
                        Button {
                            newLink = true
                        } label: { Label("Ссылка на файл", systemImage: "link") }
                        Button {
                            newUser = true
                        } label: { Label("Доступ к папке (SFTP)", systemImage: "person.badge.key") }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .task {
                await tools.loadFileLinks()
                await tools.loadSftpgo()
            }
            .refreshable {
                await tools.loadFileLinks()
                await tools.loadSftpgo()
            }
            .sheet(isPresented: $newLink) {
                ShareLinkCreator { path, days, downloads, name in
                    if let res = await tools.createFileLink(path: path, days: days,
                                                            downloads: downloads, name: name) {
                        message = "Ссылка готова: \(res.url ?? "")"
                        if let url = res.url { UIPasteboard.general.string = url }
                        Haptics.success()
                    }
                }
                .environmentObject(tools)
                .environmentObject(theme)
            }
            .sheet(isPresented: $newUser) {
                SftpUserCreator { name, path, write, days, password in
                    _ = await tools.sftpgoCreateUser(name: name, path: path, write: write,
                                                     days: days, password: password)
                }
                .environmentObject(tools)
                .environmentObject(theme)
            }
            .sheet(item: Binding(
                get: { newShareFor.map { ShareFolderRequest(user: $0) } },
                set: { newShareFor = $0?.user }
            )) { request in
                ShareFolderCreator(user: request.user) { path, days, downloads, password in
                    _ = await tools.sftpgoCreateShare(user: request.user, path: path,
                                                      days: days, downloads: downloads,
                                                      password: password)
                }
                .environmentObject(tools)
                .environmentObject(theme)
            }
            .alert("Удалить ссылку?", isPresented: Binding(
                get: { confirmDeleteLink != nil },
                set: { if !$0 { confirmDeleteLink = nil } }
            )) {
                Button("Удалить", role: .destructive) {
                    if let link = confirmDeleteLink {
                        Task { _ = await tools.deleteFileLink(token: link.token) }
                    }
                    confirmDeleteLink = nil
                }
                Button("Отмена", role: .cancel) { confirmDeleteLink = nil }
            } message: {
                Text("Ссылка сразу перестанет открываться. Сам файл на SSD останется.")
            }
            .alert("Убрать доступ?", isPresented: Binding(
                get: { confirmDeleteUser != nil },
                set: { if !$0 { confirmDeleteUser = nil } }
            )) {
                Button("Убрать", role: .destructive) {
                    if let user = confirmDeleteUser {
                        Task { _ = await tools.sftpgoDeleteUser(name: user.name) }
                    }
                    confirmDeleteUser = nil
                }
                Button("Отмена", role: .cancel) { confirmDeleteUser = nil }
            } message: {
                Text("Пользователь SFTPGo удалится, вместе с ним — его ссылки. Файлы на SSD не тронутся.")
            }
            .alert("Удалить ссылку на папку?", isPresented: Binding(
                get: { confirmDeleteShare != nil },
                set: { if !$0 { confirmDeleteShare = nil } }
            )) {
                Button("Удалить", role: .destructive) {
                    if let share = confirmDeleteShare {
                        Task { _ = await tools.sftpgoDeleteShare(id: share.ident) }
                    }
                    confirmDeleteShare = nil
                }
                Button("Отмена", role: .cancel) { confirmDeleteShare = nil }
            } message: {
                Text("Ссылка на папку перестанет открываться у друга.")
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Переключатель разделов

    private var picker: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { item in
                Button {
                    Haptics.tap()
                    tab = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            (tab == item ? accent.opacity(0.18) : Color.primary.opacity(0.05)),
                            in: Capsule()
                        )
                        .foregroundStyle(tab == item ? accent : Color.secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Ссылки на файлы

    private var linksSection: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    ToolSectionHeader(title: "Ссылки на файлы", icon: "link", tint: accent)
                    Spacer(minLength: 4)
                    if tools.isLoadingLinks || tools.linksWorking {
                        ProgressView().scaleEffect(0.65).frame(width: 14, height: 14)
                    } else {
                        Text("\(tools.fileLinks.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                if tools.fileLinks.isEmpty {
                    emptyLine("Ссылок пока нет. «+» → «Ссылка на файл»: выбери файл на SSD, срок и число скачиваний — ссылку можно отправить другу, и он скачает файл с iPhone.")
                } else {
                    ForEach(tools.fileLinks) { link in
                        linkRow(link)
                        if link.token != tools.fileLinks.last?.token { Divider().opacity(0.4) }
                    }
                }
            }
            .padding(12)
            .glassCard(corner: 18, tint: accent, padding: 0)
        }
    }

    private func linkRow(_ link: FileShareLink) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: (link.path ?? "").lowercased().hasSuffix(".ipa") ? "shippingbox" : "doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(link.isAlive ? accent : Color.secondary)
                Text(link.fileName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(link.isAlive ? link.expiresText : "истекла")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(link.isAlive ? Color.secondary : .orange)
            }
            Text("\(link.downloadsText) · /\(link.path ?? "")")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            if let url = link.url, link.isAlive {
                HStack(spacing: 8) {
                    Text(url)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    Button {
                        UIPasteboard.general.string = url
                        copied = link.token
                        Haptics.success()
                        message = "Ссылка скопирована"
                    } label: {
                        Label("Копировать", systemImage: "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    if let itms = link.itms, let link2 = URL(string: itms) {
                        Link(destination: link2) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                    }
                    Button {
                        confirmDeleteLink = link
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - SFTPGo

    private var sftpSection: some View {
        VStack(spacing: 10) {
            serviceCard
            usersCard
            sharesCard
        }
    }

    private var serviceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(((sftp?.running ?? false) ? Color.green : Color.orange).opacity(0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: "server.rack")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle((sftp?.running ?? false) ? .green : .orange)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("SFTPGo 2.8.0")
                        .font(.system(size: 13, weight: .bold))
                    Text(serviceLine)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(
                    get: { sftp?.running ?? false },
                    set: { want in
                        if tools.sftpgoWorking { return }
                        Task { _ = await tools.sftpgoService(on: want) }
                    }
                ))
                .labelsHidden()
                .tint(accent)
                .disabled(tools.sftpgoWorking)
            }
            Text("Служба слушает только сам роутер (127.0.0.1:8097 и SFTP 2022) — из дома её не видно, наружу открыт лишь вход по ссылке \(sftp?.publicBase ?? "внешний HTTPS-адрес роутера").")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var serviceLine: String {
        if tools.isLoadingSftpgo && sftp == nil { return "спрашиваю роутер…" }
        guard let sftp else { return "нет ответа от роутера" }
        guard sftp.running == true else { return "выключен — память и порт свободны" }
        let users = sftp.users?.count ?? 0
        let shares = sftp.shares?.count ?? 0
        let free = sftp.space?.freeGb.map { String(format: "%.0f ГБ свободно", $0) } ?? ""
        return "работает · \(users) доступ(ов) · \(shares) ссыл(ок)" + (free.isEmpty ? "" : " · " + free)
    }

    private var usersCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Доступ к папкам", icon: "person.badge.key", tint: accent)
            if let error = sftp?.usersError, !error.isEmpty {
                Text("SFTPGo не принял администратора: \(error)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
            let users = sftp?.users ?? []
            if users.isEmpty {
                emptyLine("Пока никому не открыто. «+» → «Доступ к папке»: имя, папка SSD, только чтение или запись, на сколько дней.")
            } else {
                ForEach(users) { user in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text(user.name)
                                .font(.system(size: 12, weight: .semibold))
                            Spacer(minLength: 4)
                            Text(user.permission)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Button {
                                confirmDeleteUser = user
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                        HStack(spacing: 7) {
                            Text(user.folder)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            Text("· \(user.expiresText)")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 2)
                            Button {
                                newShareFor = user.name
                            } label: {
                                Text("Ссылка на папку")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var sharesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Ссылки на папки", icon: "folder.badge.person.crop", tint: accent)
            let shares = sftp?.shares ?? []
            if shares.isEmpty {
                emptyLine("Ссылок на папки нет. Их создают у доступа кнопкой «Ссылка на папку».")
            } else {
                ForEach(shares, id: \.ident) { share in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(share.folder)
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(share.expiresText)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Button {
                                confirmDeleteShare = share
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                        HStack(spacing: 6) {
                            if let url = share.url, !url.isEmpty {
                                Text(url)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button {
                                    UIPasteboard.general.string = url
                                    message = "Ссылка скопирована"
                                    Haptics.success()
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 2)
                            Text(share.user ?? "")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Кому и что открывается", icon: "info.circle", tint: accent)
            Text("Друг получает только конкретный файл или папку — остальной SSD и роутер ему не видны. Ссылка истекает по сроку и по числу скачиваний; «Удалить» гасит её сразу.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Выбор файла на SSD

/// Небольшой браузер SSD: папки открываются, файл выбирается.
struct V5FilePickSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    var title: String = "Файл на SSD"
    var onlyDirectories = false
    var onPick: (String) -> Void

    @State private var path = ""
    @State private var listing: FileListing?
    @State private var loading = false
    @State private var error: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var entries: [FileEntry] { listing?.entries ?? [] }

    var body: some View {
        NavigationStack {
            List {
                if let parent = listing?.parent, !parent.isEmpty {
                    Button {
                        Task { await open(parent) }
                    } label: {
                        Label("Наверх", systemImage: "arrow.up")
                            .font(.system(size: 13, weight: .medium))
                    }
                }
                if let error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange)
                }
                ForEach(entries) { entry in
                    Button {
                        Haptics.tap()
                        if entry.dir {
                            Task { await open(entry.path) }
                        } else {
                            onPick(entry.path)
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.symbol)
                                .font(.system(size: 13))
                                .foregroundStyle(entry.dir ? accent : Color.secondary)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                if !entry.dir {
                                    Text(entry.sizeText)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 4)
                            if loading { ProgressView().scaleEffect(0.6) }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(onlyDirectories && !entry.dir)
                }
            }
            .navigationTitle(path.isEmpty ? title : (path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                if onlyDirectories {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Выбрать") {
                            onPick(path)
                            dismiss()
                        }
                    }
                }
            }
            .task { await open(path) }
        }
    }

    private func open(_ target: String) async {
        loading = true
        defer { loading = false }
        do {
            let res = try await tools.listing(target)
            listing = res
            path = res.path ?? target
            error = res.ok == false ? (res.error ?? "папка не открылась") : nil
        } catch {
            self.error = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
        }
    }
}

// MARK: - Создание ссылки на файл

struct ShareLinkCreator: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    var onCreate: (String, Int, Int, String?) async -> Void

    @State private var path = ""
    @State private var name = ""
    @State private var days = 1
    @State private var downloads = 3
    @State private var picking = false
    @State private var busy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Файл") {
                    Button {
                        picking = true
                    } label: {
                        HStack {
                            Text(path.isEmpty ? "Выбрать на SSD" : (path as NSString).lastPathComponent)
                                .foregroundStyle(path.isEmpty ? Color.secondary : Color.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "folder")
                        }
                    }
                    TextField("Название для друга (необязательно)", text: $name)
                }
                Section("Срок и лимит") {
                    Stepper("Дней: \(days)", value: $days, in: 1...30)
                    Stepper("Скачиваний: \(downloads)", value: $downloads, in: 1...100)
                }
                Section {
                    Text(".ipa открывается сразу установкой на iPhone (HTTPS-манифест), любой другой файл — обычной загрузкой в Safari.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ссылка на файл")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Создаю…" : "Создать") {
                        guard !path.isEmpty else { return }
                        busy = true
                        Task {
                            await onCreate(path, days, downloads,
                                           name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name)
                            busy = false
                            dismiss()
                        }
                    }
                    .disabled(path.isEmpty || busy)
                }
            }
            .sheet(isPresented: $picking) {
                V5FilePickSheet { picked in path = picked }
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }
}

// MARK: - Создание доступа SFTPGo

struct SftpUserCreator: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    var onSave: (String, String, Bool, Int, String?) async -> Void

    @State private var name = ""
    @State private var path = "Music"
    @State private var write = false
    @State private var days = 7
    @State private var password = ""
    @State private var picking = false
    @State private var busy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var nameOK: Bool {
        let clean = name.trimmingCharacters(in: .whitespaces).lowercased()
        return clean.count >= 2 && clean.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Кому") {
                    TextField("Имя (латиницей), например friend", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        picking = true
                    } label: {
                        HStack {
                            Text(path.isEmpty ? "Выбрать папку" : path)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "folder")
                        }
                    }
                }
                Section("Права и срок") {
                    Toggle("Разрешить запись", isOn: $write)
                    Stepper("Дней: \(days == 0 ? "бессрочно" : "\(days)")", value: $days, in: 0...365)
                }
                Section("Пароль") {
                    TextField("Оставь пустым — сгенерирую", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("Папка — только Music, Movies, Cloud или Pickle/Apps. Доступ работает по SFTP (порт 2022 через роутер) и по ссылке на папку.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Доступ к папке")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Создаю…" : "Создать") {
                        busy = true
                        Task {
                            await onSave(name.trimmingCharacters(in: .whitespaces).lowercased(),
                                         path, write, days,
                                         password.trimmingCharacters(in: .whitespaces).isEmpty ? nil : password)
                            busy = false
                            dismiss()
                        }
                    }
                    .disabled(!nameOK || path.isEmpty || busy)
                }
            }
            .sheet(isPresented: $picking) {
                V5FilePickSheet(title: "Папка на SSD", onlyDirectories: true) { picked in
                    path = picked
                }
                .environmentObject(tools)
                .environmentObject(theme)
            }
        }
    }
}

// MARK: - Ссылка на папку

struct ShareFolderRequest: Identifiable {
    let user: String
    var id: String { user }
}

struct ShareFolderCreator: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let user: String
    var onSave: (String, Int, Int, String?) async -> Void

    @State private var path = ""
    @State private var days = 7
    @State private var downloads = 0
    @State private var password = ""
    @State private var picking = false
    @State private var busy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Папка для \(user)") {
                    Button {
                        picking = true
                    } label: {
                        HStack {
                            Text(path.isEmpty ? "Выбрать папку" : path)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "folder")
                        }
                    }
                }
                Section("Срок и лимит") {
                    Stepper("Дней: \(days)", value: $days, in: 1...365)
                    Stepper(downloads == 0 ? "Скачиваний: без лимита" : "Скачиваний: \(downloads)",
                            value: $downloads, in: 0...1000)
                }
                Section("Пароль ссылки") {
                    TextField("Необязательно", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("Ссылка на папку")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Создаю…" : "Создать") {
                        busy = true
                        Task {
                            await onSave(path, days, downloads,
                                         password.trimmingCharacters(in: .whitespaces).isEmpty ? nil : password)
                            busy = false
                            dismiss()
                        }
                    }
                    .disabled(path.isEmpty || busy)
                }
            }
            .sheet(isPresented: $picking) {
                V5FilePickSheet(title: "Папка на SSD", onlyDirectories: true) { picked in
                    path = picked
                }
                .environmentObject(tools)
                .environmentObject(theme)
            }
        }
    }
}
