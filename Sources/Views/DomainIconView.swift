import SwiftUI
import UIKit

// MARK: - Корневой домен (eTLD+1)

/// Приводит любой домен к корню: `api.apple.com` → `apple.com`,
/// `vk-analytics.ru` → `vk-analytics.ru`, `a.b.co.uk` → `b.co.uk`.
enum DomainRoot {
    /// Двухуровневые публичные суффиксы: для них корень — три метки, а не две.
    private static let twoLevelSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "ltd.uk", "plc.uk", "net.uk", "sch.uk",
        "com.ru", "net.ru", "org.ru", "msk.ru", "spb.ru", "msk.su", "spb.su",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp", "ad.jp",
        "com.br", "net.br", "org.br", "com.au", "net.au", "org.au", "edu.au", "gov.au",
        "co.nz", "net.nz", "org.nz", "co.kr", "or.kr", "go.kr",
        "com.cn", "net.cn", "org.cn", "gov.cn", "com.hk", "com.sg", "com.tw", "com.my", "com.ph",
        "co.in", "net.in", "org.in", "co.za", "co.il", "co.id", "or.id",
        "com.tr", "com.ua", "net.ua", "org.ua", "kiev.ua", "com.mx", "com.ar", "com.co",
        "com.pe", "com.ve", "com.ec", "com.uy", "com.py", "com.bo",
        "com.pl", "net.pl", "org.pl", "com.es", "com.fr", "com.de", "com.it",
        "co.at", "or.at", "co.no", "co.se", "com.se", "co.fi", "co.dk", "co.hu", "co.ro", "co.bg",
        "com.gr", "com.cy", "com.ge", "com.kz", "com.by", "com.md", "com.az", "com.am",
        "com.uz", "co.uz", "com.tj", "com.kg", "com.tm", "com.mn",
        "com.eg", "com.sa", "com.ae", "co.ma", "com.qa", "com.kw", "com.bh", "com.om", "com.jo",
        "co.th", "in.th", "com.vn", "com.pk", "com.bd", "com.np", "com.lk",
        "github.io", "gitlab.io", "pages.dev", "workers.dev", "herokuapp.com",
        "cloudfront.net", "amazonaws.com", "azurewebsites.net", "appspot.com",
        "blogspot.com", "vercel.app", "netlify.app", "fly.dev", "onrender.com",
    ]

    static func of(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.contains("://"), let parsed = URL(string: host), let h = parsed.host {
            host = h
        }
        if let colon = host.firstIndex(of: ":") {
            host = String(host[host.startIndex..<colon])
        }
        while host.hasPrefix(".") { host.removeFirst() }
        while host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard !host.isEmpty else { return "" }

        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }

        let lastTwo = labels.suffix(2).joined(separator: ".")
        if twoLevelSuffixes.contains(lastTwo), labels.count >= 3 {
            return labels.suffix(3).joined(separator: ".")
        }
        return lastTwo
    }
}

// MARK: - Кэш иконок

/// Иконки доменов: favicon в памяти (NSCache) и на диске (URLCache),
/// чтобы журнал не дёргал сеть на каждой строке.
@MainActor
final class DomainIconStore {
    static let shared = DomainIconStore()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        cache.countLimit = 400
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024,
                                diskCapacity: 24 * 1024 * 1024,
                                diskPath: "domain-icons")
        session = URLSession(configuration: cfg)
    }

    func cachedImage(for root: String) -> UIImage? {
        guard !root.isEmpty else { return nil }
        return cache.object(forKey: root as NSString)
    }

    /// Сброс кэша иконок: память + диск (URLCache). Кнопка есть в «Управлении».
    func clear() {
        cache.removeAllObjects()
        inFlight.removeAll()
        session.configuration.urlCache?.removeAllCachedResponses()
        URLCache.shared.removeAllCachedResponses()
    }

    func image(for root: String) async -> UIImage? {
        guard !root.isEmpty else { return nil }
        if let hit = cachedImage(for: root) { return hit }
        if let running = inFlight[root] { return await running.value }

        let task = Task<UIImage?, Never> { [session] in
            for candidate in DomainIconStore.sources(root) {
                guard let url = URL(string: candidate) else { continue }
                do {
                    let (data, response) = try await session.data(from: url)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                          !data.isEmpty else { continue }
                    if let image = UIImage(data: data), image.size.width >= 8, image.size.height >= 8 {
                        return image
                    }
                } catch {
                    continue
                }
            }
            return nil
        }
        inFlight[root] = task
        let image = await task.value
        inFlight[root] = nil
        if let image = image {
            cache.setObject(image, forKey: root as NSString)
        }
        return image
    }

    /// Сначала DuckDuckGo (честный 404, если иконки нет), потом Google s2.
    nonisolated static func sources(_ root: String) -> [String] {
        let enc = root.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? root
        return [
            "https://icons.duckduckgo.com/ip3/\(enc).ico",
            "https://icons.duckduckgo.com/ip3/\(enc).png",
            "https://www.google.com/s2/favicons?domain=\(enc)&sz=64",
        ]
    }
}

// MARK: - Иконка домена

/// Маленькая иконка сайта для строк журнала и списков.
struct DomainIconView: View {
    let domain: String
    var size: CGFloat = 22

    @State private var image: UIImage?

    private var root: String { DomainRoot.of(domain) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.12)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .task(id: root) {
            if let hit = DomainIconStore.shared.cachedImage(for: root) {
                image = hit
                return
            }
            image = await DomainIconStore.shared.image(for: root)
        }
    }
}
