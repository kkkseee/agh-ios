import SwiftUI
import UIKit

// MARK: - v6.7: полноценный почтовый ящик @kiski.loc.cc (+ запасной mail.tm)
//
// Серверная часть — CGI `/cgi-bin/tempmail` на Flint 4 и приёмник
// `/cgi-bin/mail_in` (отдельный маршрут Cloudflare Tunnel, только этот путь).
// Входящие письма @kiski.loc.cc ловит Catch-all → Email Worker `kiski-email-in`
// → POST с X-Mail-Secret → SSD /agh_mail.
// Несколько ящиков одновременно; «Скрыть» вместо удаления (скрытые не в списке,
// но остаются и принимают письма — вернуть можно через «Показать скрытые»).

struct V5TempMailView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var showNewAlert = false
    @State private var newName = ""
    @State private var copied: String?
    @State private var openedBox: TempMailbox?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    controlCard
                    filterRow
                    mailboxesCard
                    if let err = tools.tempMailError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Почта @\(tools.tempMailDomain)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                _ = await tools.loadTempMailList()
            }
            .task {
                // автообновление списка: новые письма видны без ручного обновления
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    if Task.isCancelled { break }
                    if openedBox == nil { _ = await tools.loadTempMailList() }
                }
            }
            .refreshable { _ = await tools.loadTempMailList() }
            .alert("Свой адрес @\(tools.tempMailDomain)", isPresented: $showNewAlert) {
                TextField("имя (a-z, 0-9)", text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Создать") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    newName = ""
                    Task { _ = await tools.createTempMailbox(name: name) }
                }
                Button("Отмена", role: .cancel) { newName = "" }
            } message: {
                Text("Латинские буквы, цифры, точка, дефис. Если оставить пустым — придёт случайное имя.")
            }
            .sheet(item: $openedBox) { box in
                TempMailMessagesSheet(box: box)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }

    // MARK: - Создание

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 32, height: 32)
                    Image(systemName: "envelope.badge.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ящики @\(tools.tempMailDomain)")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Catch-all → Cloudflare Email Worker → роутер (SSD)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if tools.isLoadingTempMail {
                    ProgressView().scaleEffect(0.75)
                }
            }

            HStack(spacing: 7) {
                Button {
                    Haptics.tap()
                    Task { _ = await tools.createTempMailbox(name: "") }
                } label: {
                    HStack(spacing: 5) {
                        if tools.tempMailWorking {
                            ProgressView().scaleEffect(0.7).frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "plus.circle.fill").font(.system(size: 12, weight: .semibold))
                        }
                        Text("Случайный").font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(tools.tempMailWorking)

                Button {
                    Haptics.tap()
                    showNewAlert = true
                } label: {
                    Label("Свой адрес", systemImage: "pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .disabled(tools.tempMailWorking)
            }

            Button {
                Haptics.tap()
                Task { _ = await tools.createTempMailTM() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 11, weight: .semibold))
                    Text("Запасной адрес mail.tm").font(.system(size: 11.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(tools.tempMailWorking)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            V5Chip(title: "Показать скрытые", icon: "eye",
                   tint: accent, active: tools.tempMailShowHidden,
                   count: tools.tempMailHiddenCount) {
                Task { _ = await tools.loadTempMailList(showHidden: !tools.tempMailShowHidden) }
            }
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                Task { _ = await tools.loadTempMailList() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                    Text("Обновить").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .glassPill(tint: accent, active: true)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Ящики

    private var mailboxesCard: some View {
        VStack(spacing: 0) {
            if tools.tempMailboxes.isEmpty {
                VStack(spacing: 8) {
                    if tools.isLoadingTempMail {
                        ProgressView()
                        Text("Загружаю ящики…").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "envelope.open").font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("Ящиков пока нет").font(.system(size: 12.5, weight: .semibold))
                        Text("Нажмите «Случайный» или «Свой адрес» — адрес @\(tools.tempMailDomain) готов сразу.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else {
                ForEach(Array(tools.tempMailboxes.enumerated()), id: \.element.id) { index, box in
                    if index > 0 { Divider().opacity(0.25).padding(.leading, 42) }
                    mailboxRow(box)
                }
            }
        }
        .glassCard(corner: 18, padding: 4)
    }

    private func mailboxRow(_ box: TempMailbox) -> some View {
        let addr = box.address ?? ""
        let isHidden = box.hidden == true
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((box.provider == "mailtm" ? Color.teal : accent).opacity(0.14))
                    Image(systemName: box.provider == "mailtm" ? "tray.full" : "envelope.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(box.provider == "mailtm" ? .teal : accent)
                }
                .frame(width: 29, height: 29)

                Button {
                    openedBox = box
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(addr)
                                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            if isHidden {
                                Text("скрыт")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.15), in: Capsule())
                            }
                            if box.provider == "mailtm" {
                                Text("mail.tm")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.teal)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Color.teal.opacity(0.15), in: Capsule())
                            }
                        }
                        Text(subLine(box))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // копировать адрес в 1 тап
                Button {
                    copy(addr)
                } label: {
                    Image(systemName: copied == addr ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(copied == addr ? Color.green : accent)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)

                // скрыть / вернуть
                Button {
                    Haptics.tap()
                    Task { _ = await tools.setTempMailboxHidden(id: box.id, hidden: !isHidden) }
                } label: {
                    Image(systemName: isHidden ? "eye" : "eye.slash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isHidden ? .green : .secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                if let c = box.lastCode, !c.isEmpty {
                    Button { copy(c) } label: {
                        HStack(spacing: 3) {
                            Text("Код: \(c)")
                                .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                            Image(systemName: copied == c ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.green.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Text("писем: \(box.count ?? 0)")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let created = box.created, !created.isEmpty {
                    Text(created).font(.system(size: 8.5)).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(isHidden ? Color.orange.opacity(0.05) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func subLine(_ box: TempMailbox) -> String {
        if let subj = box.lastSubject, !subj.isEmpty {
            let from = box.lastFrom?.isEmpty == false ? "\(box.lastFrom!) · " : ""
            return from + subj
        }
        return box.auto == true ? "создан автоматически по входящему письму" : "писем пока нет"
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ToolSectionHeader(title: "Как это устроено", icon: "info.circle", tint: .secondary)
            Text("Любое письмо на @\(tools.tempMailDomain) попадает в Catch-all Cloudflare → Email Worker разбирает отправителя, тему, текст и HTML, находит 4–8-значный код и шлёт на роутер с секретным заголовком X-Mail-Secret. Письма и ящики хранятся на SSD роутера; «Скрыть» убирает ящик из списка, но он продолжает принимать письма — вернуть можно тумблером «Показать скрытые». Кнопка «Копировать код» — прямо в списке и внутри письма.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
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

// MARK: - Письма выбранного ящика

struct TempMailMessagesSheet: View {
    let box: TempMailbox
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var copied: String?
    @State private var opened: TempMailMessageSummary?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var address: String { box.address ?? "" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(address)
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text("писем: \(tools.tempMailMessages.count) · автообновление 8 с")
                                .font(.system(size: 9.5)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button { copy(address) } label: {
                            Image(systemName: copied == address ? "checkmark.circle.fill" : "doc.on.doc")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(copied == address ? Color.green : accent)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        Button {
                            Haptics.tap()
                            Task { _ = await tools.loadTempMailMessages(boxId: box.id) }
                        } label: {
                            HStack(spacing: 4) {
                                if tools.isLoadingTempMailMessages && tools.tempMailMessagesBoxId == box.id {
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
                    }
                    .padding(12)
                    .glassCard(corner: 18, tint: accent, padding: 0)

                    if tools.tempMailMessages.isEmpty {
                        VStack(spacing: 8) {
                            if tools.isLoadingTempMailMessages {
                                ProgressView()
                                Text("Загружаю письма…").font(.system(size: 11)).foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "tray").font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text("Писем пока нет").font(.system(size: 12.5, weight: .semibold))
                                Text("Отправьте письмо на \(address) — оно появится здесь само.")
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                        .glassCard(corner: 18, padding: 0)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(tools.tempMailMessages.enumerated()), id: \.element.id) { index, m in
                                if index > 0 { Divider().opacity(0.25).padding(.leading, 10) }
                                messageRow(m)
                            }
                        }
                        .glassCard(corner: 18, padding: 4)
                    }
                    if let err = tools.tempMailError, !err.isEmpty {
                        Text(err).font(.system(size: 10)).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Письма")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                _ = await tools.loadTempMailMessages(boxId: box.id)
                // автообновление, пока открыт список писем
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    if Task.isCancelled { break }
                    _ = await tools.loadTempMailMessages(boxId: box.id)
                }
            }
            .sheet(item: $opened) { m in
                TempMailMessageDetailView(boxId: box.id, summary: m)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }

    private func messageRow(_ m: TempMailMessageSummary) -> some View {
        let frm = senderName(m.from ?? "")
        let when = (m.received?.isEmpty == false) ? m.received! : (m.date ?? "")
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                Haptics.tap()
                opened = m
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(frm.isEmpty ? "—" : frm)
                            .font(.system(size: 12.5, weight: .bold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(when)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Text(m.subject?.isEmpty == false ? m.subject! : "(без темы)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let p = m.preview, !p.isEmpty {
                        Text(p)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let code = m.code, !code.isEmpty {
                Button {
                    copy(code)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "number.circle.fill").font(.system(size: 11, weight: .semibold))
                        Text("Код: \(code)")
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        Spacer(minLength: 4)
                        Text(copied == code ? "Скопировано" : "Копировать код")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(copied == code ? Color.green : .green)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Color.green.opacity(0.13),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }

    private func senderName(_ s: String) -> String {
        if let i = s.firstIndex(of: "<") {
            let name = s[..<i].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return String(name) }
        }
        return s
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

// MARK: - Просмотр письма

struct TempMailMessageDetailView: View {
    let boxId: String
    let summary: TempMailMessageSummary
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var copied: String?
    @State private var loaded: TempMailMessage?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var message: TempMailMessage? { loaded }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if tools.isLoadingTempMailMessage && loaded == nil {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                    } else if let m = message {
                        if let code = m.code, !code.isEmpty {
                            VStack(spacing: 7) {
                                Text("КОД ПОДТВЕРЖДЕНИЯ")
                                    .font(.system(size: 9, weight: .bold)).kerning(0.6)
                                    .foregroundStyle(.secondary)
                                Text(code)
                                    .font(.system(size: 30, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(.green)
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                Button {
                                    copy(code)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: copied == code ? "checkmark.circle.fill" : "doc.on.doc")
                                        Text(copied == code ? "Скопировано" : "Копировать код")
                                    }
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(Color.green.opacity(0.16),
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(.green)
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .glassCard(corner: 18, tint: .green, padding: 0)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(m.subject?.isEmpty == false ? m.subject! : "(без темы)")
                                .font(.system(size: 14, weight: .bold))
                                .fixedSize(horizontal: false, vertical: true)
                            kv("От", m.from ?? "—")
                            kv("Кому", m.to ?? "—")
                            kv("Дата", m.date?.isEmpty == false ? m.date! : (m.received ?? "—"))
                            if let r = m.received, !r.isEmpty { kv("Получено", r) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .glassCard(corner: 18, tint: nil, padding: 0)

                        let bodyText = bodyTextOf(m)
                        VStack(alignment: .leading, spacing: 7) {
                            ToolSectionHeader(title: "Текст письма", icon: "text.alignleft", tint: .secondary)
                            Text(bodyText.isEmpty ? "(пустое письмо)" : bodyText)
                                .font(.system(size: 12.5))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(12)
                        .glassCard(corner: 18, tint: nil, padding: 0)
                    } else {
                        Text(tools.tempMailError ?? "Письмо не загрузилось")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity).padding(.vertical, 30)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Письмо")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if let m = await tools.loadTempMailMessage(boxId: boxId, msgId: summary.id) {
                    loaded = m
                }
            }
        }
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key).font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
            Text(value).font(.system(size: 10.5, weight: .medium)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bodyTextOf(_ m: TempMailMessage) -> String {
        let t = (m.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return stripHTML(m.html ?? "")
    }

    private func stripHTML(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ",
                                   options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</tr>|</li>", with: "\n",
                                   options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let ents = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
                    "&#39;": "'", "&apos;": "'"]
        for (k, v) in ents { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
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
