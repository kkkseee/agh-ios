import Foundation
import SwiftUI
import UIKit

/// Обложки альбомов для списков: сжатые миниатюры в памяти (NSCache) и на диске.
///
/// Тяжёлые FLAC-обложки (1400×1400) больше не декодируются в строке списка:
/// картинка один раз уменьшается в фоне до нужного размера, кладётся в NSCache
/// и в `Caches/covers`, поэтому прокрутка остаётся плавной.
final class CoverLoader {
    static let shared = CoverLoader()

    private let memory = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "agh.covers", qos: .userInitiated, attributes: .concurrent)
    private let diskDirectory: URL
    /// v6.17: своя сессия для обложек с `networkServiceType = .background` —
    /// фоновая загрузка картинок не мешает запросам интерфейса.
    private let session: URLSession

    private init() {
        memory.countLimit = 240
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        diskDirectory = base.appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.networkServiceType = .background
        session = URLSession(configuration: cfg)
    }

    private func key(_ url: URL, _ side: Int) -> String {
        let raw = url.absoluteString + "#" + String(side)
        var hash: UInt64 = 1469598103934665603
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash, radix: 16) + "-\(side)"
    }

    func cached(_ url: URL, side: Int) -> UIImage? {
        memory.object(forKey: key(url, side) as NSString)
    }


    /// Миниатюра обложки: память → диск → сеть. Всё тяжёлое — вне главного потока.
    func image(url: URL, side: Int) async -> UIImage? {
        let rawKey = key(url, side)
        let cacheKey = rawKey as NSString
        if let hit = memory.object(forKey: cacheKey) { return hit }

        let diskURL = diskDirectory.appendingPathComponent(rawKey).appendingPathExtension("img")
        if let data = try? Data(contentsOf: diskURL), let image = UIImage(data: data) {
            memory.setObject(image, forKey: cacheKey)
            return image
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let original = UIImage(data: data) else { return nil }

        let target = CGSize(width: side, height: side)
        let thumb = await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            queue.async {
                let small = original.preparingThumbnail(of: target) ?? original
                continuation.resume(returning: small)
            }
        }
        guard let thumb else { return nil }
        if let jpeg = thumb.jpegData(compressionQuality: 0.82) {
            try? jpeg.write(to: diskURL, options: .atomic)
        }
        memory.setObject(thumb, forKey: cacheKey)
        return thumb
    }

    /// Сколько места занимает кэш обложек — для экрана настроек.
    func diskSize() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: diskDirectory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(Int64(0)) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clearDisk() {
        memory.removeAllObjects()
        if let files = try? FileManager.default.contentsOfDirectory(at: diskDirectory,
                                                                    includingPropertiesForKeys: nil) {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
    }
}

// MARK: - Картинка обложки

/// Обложка альбома с плавным появлением: сначала миниатюра из кэша, потом с сервера.
struct CoverImage: View {
    let url: URL?
    var side: Int = 240
    var corner: CGFloat = 10
    var tint: Color = Color(red: 0.20, green: 0.66, blue: 0.72)

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.18), Color.black.opacity(0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: max(12, CGFloat(side) * 0.18), weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
        )
        .task(id: url?.absoluteString) {
            guard let url else { image = nil; return }
            if let cached = CoverLoader.shared.cached(url, side: side) {
                image = cached
                return
            }
            let loaded = await CoverLoader.shared.image(url: url, side: side)
            if !Task.isCancelled { image = loaded }
        }
    }
}
