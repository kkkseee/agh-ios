import SwiftUI
import UIKit

// MARK: - v6.8: скачивание видео по ссылке на SSD (`/cgi-bin/ytdl`)
//
// Вставил ссылку (YouTube, VK, Rutube и др.) → «Проверить» показывает название,
// длительность и обложку → «Скачать на SSD»: видео уходит в `Movies`, аудио — в
// `Music`. Роутер качает через `yt-dlp`, приложение следит за очередью
// (`action=info|download|status`).

struct V5VideoDownloadView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable, Identifiable {
        case video = "Видео"
        case audio = "Аудио"
        var id: String { rawValue }
        var dest: String { self == .video ? "Movies" : "Music" }
        var apiMode: String { self == .video ? "video" : "audio" }
    }

    @State private var linkText = ""
    @State private var mode: Mode = .video
    @State private var quality = "best"
    @State private var copiedJob: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    linkCard
                    if let info = tools.videoInfo, info.ok != false, info.title?.isEmpty == false {
                        infoCard(info)
                    }
                    optionsCard
                    jobsCard
                    if let error = tools.ytdlError, !error.isEmpty {
                        noteLine(error, color: .orange)
                    }
                    if let msg = tools.ytdlMessage, !msg.isEmpty {
                        noteLine(msg, color: accent)
                    }
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(
                AuroraBackground(accent: accent).opacity(0.9)
                    .contentShape(Rectangle())
                    .onTapGesture { hideKeyboard() }
            )
            .navigationTitle("Скачать видео")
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
                _ = await tools.loadYtdlStatus()
            }
            .task {
                // очередь: пока экран открыт — опрашивать статус каждые 3 с
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if Task.isCancelled { break }
                    _ = await tools.loadYtdlStatus()
                }
            }
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }

    // MARK: - Ссылка

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 32, height: 32)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Скачать видео по ссылке")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("yt-dlp на Flint 4 → SSD `Movies` / `Music`")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if tools.isVideoInfoLoading {
                    ProgressView().scaleEffect(0.75)
                }
            }
            TextField("https://youtube.com/watch?v=…", text: $linkText)
                .font(.system(size: 12.5))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            HStack(spacing: 7) {
                Button {
                    Haptics.tap()
                    if let s = UIPasteboard.general.string, !s.isEmpty {
                        linkText = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    Label("Вставить", systemImage: "doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .foregroundStyle(.secondary)
                        .glassPill(tint: .secondary)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    hideKeyboard()
                    Task { _ = await tools.fetchVideoInfo(url: linkText) }
                } label: {
                    HStack(spacing: 6) {
                        if tools.isVideoInfoLoading {
                            ProgressView().scaleEffect(0.7).frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text("Проверить")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(tools.isVideoInfoLoading || linkText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Информация о видео

    private func infoCard(_ info: VideoInfoResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if let thumb = info.thumbnail, let url = URL(string: thumb) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                        default:
                            Rectangle().fill(Color.primary.opacity(0.08))
                        }
                    }
                    .frame(width: 96, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title ?? "—")
                        .font(.system(size: 12.5, weight: .bold))
                        .lineLimit(3)
                    if let up = info.uploader ?? info.channel, !up.isEmpty {
                        Text(up)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        if let d = info.duration, d > 0 {
                            badge(formatDuration(d), color: .blue)
                        }
                        if let ex = info.extractor, !ex.isEmpty {
                            badge(ex, color: .secondary)
                        }
                        if let entries = info.entries, !entries.isEmpty {
                            badge("\(entries.count) в списке", color: .purple)
                        }
                    }
                }
            }
            if let entries = info.entries, !entries.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(entries.prefix(5).enumerated()), id: \.offset) { index, entry in
                        Text("\(index + 1). \(entry.title ?? entry.url ?? "—")")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if entries.count > 5 {
                        Text("… и ещё \(entries.count - 5)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Куда и в каком виде

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Куда скачать", icon: "externaldrive", tint: .indigo)
            HStack(spacing: 6) {
                ForEach(Mode.allCases) { m in
                    V5Chip(title: m == .video ? "Видео → Movies" : "Аудио → Music",
                           icon: m == .video ? "film" : "music.note",
                           tint: accent, active: mode == m) {
                        mode = m
                    }
                }
            }
            if mode == .video {
                HStack(spacing: 6) {
                    qualityChip("Лучшее", "best")
                    qualityChip("1080p", "1080")
                    qualityChip("720p", "720")
                    qualityChip("480p", "480")
                }
            }
            Button {
                Haptics.tap()
                hideKeyboard()
                let url = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    _ = await tools.startVideoDownload(url: url,
                                                       dest: mode.dest,
                                                       mode: mode.apiMode,
                                                       quality: mode == .video ? quality : "",
                                                       title: tools.videoInfo?.title ?? "")
                }
            } label: {
                HStack(spacing: 8) {
                    if tools.isYtdlStarting {
                        ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.down.to.line").font(.system(size: 13, weight: .semibold))
                    }
                    Text(tools.isYtdlStarting ? "Запускаю…" : "Скачать на SSD · \(mode.dest)")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(.green)
            }
            .buttonStyle(.plain)
            .disabled(tools.isYtdlStarting || linkText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }

    private func qualityChip(_ title: String, _ value: String) -> some View {
        V5Chip(title: title, tint: accent, active: quality == value) { quality = value }
    }

    // MARK: - Очередь загрузок

    private var jobsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolSectionHeader(title: "Загрузки на SSD", icon: "tray.and.arrow.down.fill", tint: .blue)
                Spacer(minLength: 4)
                Button {
                    Haptics.tap()
                    Task { _ = await tools.loadYtdlStatus() }
                } label: {
                    HStack(spacing: 4) {
                        if tools.isLoadingYtdlStatus {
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
                .disabled(tools.isLoadingYtdlStatus)
            }
            if tools.ytdlJobs.isEmpty {
                Text("Очередь пуста — вставь ссылку и нажми «Скачать на SSD».")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(tools.ytdlJobs.enumerated()), id: \.offset) { index, job in
                        if index > 0 { Divider().opacity(0.22).padding(.leading, 8) }
                        jobRow(job)
                    }
                }
                .glassCard(corner: 16, padding: 4)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    private func jobRow(_ job: YtdlJob) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(job.titleText)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                let tint: Color = job.isError ? .red : (job.isDone ? .green : .orange)
                badge(job.statusText, color: tint)
            }
            if job.isActive {
                if let pct = job.percentValue {
                    HStack(spacing: 6) {
                        ProgressView(value: pct, total: 100)
                            .progressViewStyle(.linear)
                            .tint(accent)
                        Text("\(Int(pct))%")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                } else {
                    ProgressView().scaleEffect(0.7).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 6) {
                if let sp = job.speed, !sp.isEmpty {
                    Text("\(sp)").font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                }
                if let eta = job.eta, !eta.isEmpty {
                    Text("ETA \(eta)").font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                }
                if let size = job.size, size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                        .font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                }
                if let dest = job.dest, !dest.isEmpty {
                    Text("· \(dest)").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            let filePath = job.file ?? job.path ?? job.filename ?? ""
            if job.isDone, !filePath.isEmpty {
                Button {
                    UIPasteboard.general.string = filePath
                    Haptics.success()
                    copiedJob = job.ident
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        if copiedJob == job.ident { copiedJob = nil }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedJob == job.ident ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9, weight: .semibold))
                        Text(filePath)
                            .font(.system(size: 9.5, design: .monospaced))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(copiedJob == job.ident ? Color.green : accent)
                }
                .buttonStyle(.plain)
            }
            if let err = job.error, !err.isEmpty {
                Text(err)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }

    // MARK: - Мелочи

    private var noteCard: some View {
        Text("Скачивание идёт на роутере (yt-dlp в chroot на SSD): файл появляется в `Movies` или `Music` и сразу виден в «Файлах SSD» и в плеере. На время закачки RAM роутера может подрасти на ~50–150 МБ.")
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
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

    private func noteLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
