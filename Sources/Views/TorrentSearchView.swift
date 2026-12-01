import SwiftUI
import UIKit

/// Поиск торрентов через роутер (APIBay) и отправка в qBittorrent в один тап.
struct TorrentSearchView: View {
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var category = "movie"
    @State private var hits: [TorrentHit] = []
    @State private var searching = false
    @State private var adding: String?
    @State private var note: String?
    @State private var toast: String?
    @State private var lastQuery = ""

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private let categories: [(id: String, title: String, icon: String)] = [
        ("movie", "Кино", "film"),
        ("music", "Музыка", "music.note"),
        ("all", "Всё", "square.grid.2x2")
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: accent).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 8) {
                        searchBar
                        chips
                        if searching {
                            HStack(spacing: 7) {
                                ProgressView().scaleEffect(0.7)
                                Text("Ищу на роутере…").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            .padding(.top, 8)
                        }
                        if let note {
                            Text(note)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.top, 8)
                        }
                        ForEach(hits) { hit in
                            row(hit)
                        }
                    }
                    .padding(14)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Поиск торрентов")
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

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Название фильма, альбома или исполнителя", text: $query)
                .font(.system(size: 12.5))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { Task { await runSearch() } }
            Button {
                Haptics.select()
                Task { await runSearch() }
            } label: {
                Text("Найти")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
            .disabled(searching || query.trimmingCharacters(in: .whitespaces).count < 2)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(corner: 14, padding: 0)
    }

    private var chips: some View {
        HStack(spacing: 6) {
            ForEach(categories, id: \.id) { item in
                Button {
                    Haptics.select()
                    category = item.id
                    if !lastQuery.isEmpty { Task { await runSearch() } }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 9, weight: .bold))
                        Text(item.title).font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(category == item.id ? accent : Color.secondary)
                    .glassPill(tint: accent, active: category == item.id)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if !hits.isEmpty {
                Text("\(hits.count) раздач")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func row(_ hit: TorrentHit) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(hit.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            HStack(spacing: 7) {
                Label(hit.sizeText, systemImage: "externaldrive")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Label("\(hit.seeders)", systemImage: "arrow.up.circle")
                    .font(.system(size: 9.5))
                    .foregroundStyle(hit.seeders > 5 ? .green : .orange)
                Label("\(hit.leechers)", systemImage: "arrow.down.circle")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if let uploader = Optional(hit.uploader), !uploader.isEmpty {
                    Text(uploader)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                downloadButton(hit, folder: "/tmp/mountd/disk1_part1/Movies",
                               title: "В Кино", icon: "film")
                downloadButton(hit, folder: "/tmp/mountd/disk1_part1/Music",
                               title: "В Музыку", icon: "music.note")
                downloadButton(hit, folder: "/tmp/mountd/disk1_part1/Cloud",
                               title: "В Cloud", icon: "cloud")
                Spacer(minLength: 0)
                if adding == hit.id {
                    ProgressView().scaleEffect(0.6)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 14, padding: 0)
    }

    private func downloadButton(_ hit: TorrentHit, folder: String, title: String, icon: String) -> some View {
        Button {
            Haptics.select()
            adding = hit.id
            Task {
                let error = await router.addTorrent(magnet: hit.magnet, savePath: folder)
                adding = nil
                toast = error == nil ? "Добавлено: \(title.lowercased())" : (error ?? "не получилось")
            }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
        }
        .buttonStyle(.plain)
        .disabled(adding != nil)
    }

    private func runSearch() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { return }
        searching = true
        lastQuery = text
        note = nil
        hits = await router.searchTorrents(text, cat: category)
        searching = false
        if hits.isEmpty {
            note = "Ничего не нашлось — попробуйте другое название или категорию."
        }
    }
}
