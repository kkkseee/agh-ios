import SwiftUI
import UIKit

// MARK: - Корневой домен (eTLD+1)

/// Приводит любой домен к корню: `api.apple.com` → `apple.com`,
/// `vk-analytics.ru` → `vk-analytics.ru`, `a.b.co.uk` → `b.co.uk`.
/// IP-адреса (IPv4 и IPv6) отбрасываются: у них нет favicon → "".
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

    /// `1.2.3.4` (каждая часть 0…255).
    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isNumber)
                && (Int(part).map { $0 <= 255 } ?? false)
        }
    }

    static func of(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }

        let hasScheme = trimmed.contains("://")
        let candidate = hasScheme ? trimmed : "https://" + trimmed
        var host = URLComponents(string: candidate)?.host ?? ""
        if host.isEmpty {
            // Запасной разбор для строк, которые URLComponents не принял.
            var fallback = trimmed
            if let scheme = fallback.range(of: "://") {
                fallback = String(fallback[scheme.upperBound...])
            }
            if let slash = fallback.firstIndex(of: "/") { fallback = String(fallback[..<slash]) }
            if let query = fallback.firstIndex(of: "?") { fallback = String(fallback[..<query]) }
            if let hash = fallback.firstIndex(of: "#") { fallback = String(fallback[..<hash]) }
            host = fallback
        }

        while host.hasPrefix(".") { host.removeFirst() }
        while host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host.removeFirst()
            host.removeLast()
        }
        // IPv6 (двоеточие) и IPv4: иконки нет, не пытаемся.
        if host.contains(":") || isIPv4(host) { return "" }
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

// MARK: - Бренды для CDN и служебных доменов

/// CDN/служебный домен → сайт бренда, у которого есть узнаваемая иконка
/// (`cdninstagram.com` → `instagram.com`, `ytimg.com` → `youtube.com` и т. д.).
private let domainBrandAliases: [String: String] = [
    "oneme.ru": "max.ru",
    "cdninstagram.com": "instagram.com",
    "fbcdn.net": "facebook.com",
    "twimg.com": "x.com",
    "ytimg.com": "youtube.com",
    "googlevideo.com": "youtube.com",
    "mzstatic.com": "apple.com",
    "cdn-apple.com": "apple.com",
    "edge.apple": "apple.com",
    "itunes-nocookie.com": "apple.com",
    "icloud-content.com": "apple.com",
    "googleapis.com": "google.com",
    "gstatic.com": "google.com",
    "googleusercontent.com": "google.com",
    "ggpht.com": "google.com",
    "app-measurement.com": "google.com",
    "app-analytics-services.com": "google.com",
    "firebaseio.com": "google.com",
    "google-analytics.com": "google.com",
    "googlesyndication.com": "google.com",
    "crashlytics.com": "google.com",
    "githubusercontent.com": "github.com",
    "spotifycdn.com": "spotify.com",
    "scdn.co": "spotify.com",
    "tospotify.com": "spotify.com",
    "vk-analytics.ru": "vk.com",
    "userapi.com": "vk.com",
    "vk-cdn.net": "vk.com",
    "okcdn.ru": "vk.com",
    "avito.st": "avito.ru",
    "t-bank-app.ru": "tbank.ru",
    "argotunnel.com": "cloudflare.com",
    "whatsapp.net": "whatsapp.com",
    "wa.me": "whatsapp.com",
    "telegram-cdn.org": "telegram.org",
    "telesco.pe": "telegram.org",
    "wbbasket.ru": "wildberries.ru",
    "imgsmail.ru": "mail.ru",
    "mycdn.me": "mail.ru",
    "a2z.com": "amazon.com",
    "amazon-adsystem.com": "amazon.com",
    "myqcloud.com": "tencent.com",
    "appsflyersdk.com": "appsflyer.com",
    "wiselg.com": "lge.com",
    "featureassets.org": "statsig.com",
    "prodregistryv2.org": "statsig.com",
    "beyondwickedmapping.org": "statsig.com",
    "restream-media.net": "wink.ru",
    "mediavitrina.ru": "wink.ru",
    "vitrinabeat.ru": "wink.ru",
    "jsdelivr.net": "jsdelivr.com",
    "datadoghq.com": "datadoghq.com",
]

// MARK: - Кэш иконок

/// Иконки доменов: favicon в памяти (NSCache) и на диске (URLCache),
/// чтобы журнал не дёргал сеть на каждой строке.
/// Неизвестный домен (не нашлось ни одного источника) запоминается на 18 ч,
/// чтобы не повторять 404 на каждой строке журнала.
@MainActor
final class DomainIconStore {
    static let shared = DomainIconStore()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    /// Отрицательный кэш: канонический домен → когда не нашли иконку.
    private var misses: [String: Date] = [:]
    private let negativeTTL: TimeInterval = 18 * 60 * 60
    private let session: URLSession
    /// v6.20: кэш `canonicalDomain(for:)` — `TrackerLookup.find` не дёргается
    /// на каждый показ иконки (словари + join + URL — десятки аллокаций).
    private var canonicalCache: [String: String] = [:]
    /// v6.20: не больше 5 сетевых загрузок иконок одновременно — иначе
    /// первое пролистывание Журнала создаёт сотни параллельных запросов.
    private let maxConcurrentLoads = 5
    private var activeLoads = 0
    private var waitingLoads: [CheckedContinuation<Void, Never>] = []

    private init() {
        // v6.20: 600 → 1500 — прокрутка длинной ленты не перекачивает иконки заново.
        cache.countLimit = 1500
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        // v6.17: иконки — фоновая нагрузка, не конкурируют с запросами UI.
        cfg.networkServiceType = .background
        cfg.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024,
                                diskCapacity: 24 * 1024 * 1024,
                                diskPath: "domain-icons")
        session = URLSession(configuration: cfg)
    }

    /// v6.29: дешёвый канонический домен для главного потока — только готовые
    /// алиасы CDN → бренд (словарь, O(1)). Без TrackerLookup и без
    /// декодирования trackers.json.
    nonisolated static func fastCanonicalDomain(for root: String) -> String {
        if let brand = domainBrandAliases[root] { return brand }
        if root == "datadoghq.com" || root.hasSuffix(".datadoghq.com") { return "datadoghq.com" }
        return root
    }

    /// Канонический домен для иконки: алиас CDN → бренд, затем резерв через
    /// TrackerLookup (сайт бренда из trackers.json), иначе сам корень.
    /// v6.29: TrackerLookup здесь может декодировать trackers.json — звать
    /// только из фоновой задачи (`canonicalKeyAsync`/`prefetch`), не с main.
    nonisolated static func canonicalDomain(for root: String) -> String {
        let fast = fastCanonicalDomain(for: root)
        if fast != root { return fast }
        if let info = TrackerLookup.find(root), let site = info.site, !site.isEmpty, site != root {
            return site
        }
        return root
    }

    /// v6.29: быстрый путь для главного потока — только известный из кэша
    /// канонический ключ или дешёвый алиас бренда (O(1), без TrackerLookup и
    /// без декодирования trackers.json). Промах RAM-кэша — nil, загрузка
    /// уйдёт в фоновую задачу `image(for:)`.
    func cachedImage(for root: String) -> UIImage? {
        guard !root.isEmpty else { return nil }
        let key: String
        if let cached = canonicalCache[root] {
            key = cached
        } else {
            let fast = DomainIconStore.fastCanonicalDomain(for: root)
            if fast != root { canonicalCache[root] = fast }
            key = fast
        }
        return cache.object(forKey: key as NSString)
    }

    /// v6.29: канонический ключ с кэшем. Полное разрешение (TrackerLookup)
    /// уходит в фоновую задачу — главный поток не ждёт декодирования
    /// trackers.json и не парсит домены в кадре прокрутки.
    func canonicalKeyAsync(for root: String) async -> String {
        if let cached = canonicalCache[root] { return cached }
        let fast = DomainIconStore.fastCanonicalDomain(for: root)
        if fast != root {
            canonicalCache[root] = fast
            return fast
        }
        let resolved = await Task.detached(priority: .utility) {
            DomainIconStore.canonicalDomain(for: root)
        }.value
        canonicalCache[root] = resolved
        return resolved
    }

    private func acquireSlot() async {
        if activeLoads < maxConcurrentLoads {
            activeLoads += 1
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waitingLoads.append(cont)
        }
    }

    private func releaseSlot() {
        if waitingLoads.isEmpty {
            activeLoads = max(0, activeLoads - 1)
        } else {
            let next = waitingLoads.removeFirst()
            next.resume()
        }
    }

    /// v6.20: тёплая загрузка иконки из prefetch коллекции — без ожидания.
    /// v6.29: неизвестный корень разрешается в фоне (TrackerLookup не на main).
    func prefetch(for root: String) {
        guard !root.isEmpty else { return }
        if let key = canonicalCache[root] {
            prefetchResolved(root: root, key: key)
            return
        }
        Task.detached(priority: .utility) { [weak self] in
            let key = DomainIconStore.canonicalDomain(for: root)
            await self?.prefetchResolved(root: root, key: key)
        }
    }

    private func prefetchResolved(root: String, key: String) {
        canonicalCache[root] = key
        if cache.object(forKey: key as NSString) != nil { return }
        if isNegative(root: key) { return }
        if inFlight[key] != nil { return }
        Task { _ = await self.image(for: root) }
    }

    private func isNegative(root key: String) -> Bool {
        guard let when = misses[key] else { return false }
        if Date().timeIntervalSince(when) < negativeTTL { return true }
        misses[key] = nil
        return false
    }

    /// Сброс кэша иконок: память, отрицательный кэш и диск (URLCache сессии).
    /// Кнопка есть в «Управлении» / «Другое → Сбросить кэш иконок».
    func clear() {
        cache.removeAllObjects()
        inFlight.removeAll()
        misses.removeAll()
        canonicalCache.removeAll()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func image(for root: String) async -> UIImage? {
        guard !root.isEmpty else { return nil }
        let key = await canonicalKeyAsync(for: root)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if isNegative(root: key) { return nil }
        if let running = inFlight[key] { return await running.value }

        let task = Task<UIImage?, Never> { [session] in
            await self.acquireSlot()
            defer { self.releaseSlot() }
            // v6.26: иконка, почти целиком белая на прозрачном фоне
            // (Google s2 для signal.org отдаёт белый логотип), невидима на
            // светлой подложке. Такую картинку источника пропускаем и пробуем
            // следующий (Yandex favicon v2 — синий #3B45FD). Если светлее
            // нет ни у кого — оставляем её: в тёмной теме она читается.
            var paleFallback: UIImage?
            for candidate in DomainIconStore.sources(key) {
                guard let url = URL(string: candidate) else { continue }
                do {
                    let (data, response) = try await session.data(from: url)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                          !data.isEmpty else { continue }
                    // v6.27: UIImage(data:), уменьшение и preparingForDisplay()
                    // — целиком в nonisolated-функции, то есть в фоновой задаче,
                    // а не на главном акторе: PNG не распаковывается на главном
                    // потоке при появлении строки.
                    if let prepared = await DomainIconStore.prepareCandidate(data: data) {
                        if prepared.pale {
                            if paleFallback == nil { paleFallback = prepared.image }
                            continue
                        }
                        return prepared.image
                    }
                } catch {
                    continue
                }
            }
            return paleFallback
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image = image {
            cache.setObject(image, forKey: key as NSString)
        } else {
            misses[key] = Date()
        }
        return image
    }

    /// v6.27: распаковка favicon целиком в фоне (nonisolated async — уходит
    /// с главного актора): `UIImage(data:)` → миниатюра → `preparingForDisplay()`
    /// → проверка «белой на прозрачном». В кэш и в ячейку попадает уже
    /// готовая к показу картинка.
    nonisolated static func prepareCandidate(data: Data, maxPx: CGFloat = 96) async -> (image: UIImage, pale: Bool)? {
        guard let image = UIImage(data: data),
              image.size.width >= 8, image.size.height >= 8 else { return nil }
        let ready = await decoded(image, maxPx: maxPx)
        return (ready, isPaleOnTransparent(ready))
    }

    /// v6.16: готовая для экрана иконка — миниатюра до 96×96 px (с запасом
    /// под 32 pt на 3× Retina), заранее декодированная в фоне. В строке Журнала
    /// (иконка 24 pt) `UIImage` больше не декодирует PNG/ICO на главном потоке.
    nonisolated static func decoded(_ image: UIImage, maxPx: CGFloat = 96) async -> UIImage {
        let side = max(image.size.width, image.size.height)
        var current = image
        if side > maxPx {
            let scale = maxPx / side
            let target = CGSize(width: max(image.size.width * scale, 1),
                                height: max(image.size.height * scale, 1))
            if let thumb = await image.byPreparingThumbnail(ofSize: target) {
                current = thumb
            }
        }
        if let ready = await current.byPreparingForDisplay() {
            return ready
        }
        return current
    }

    /// v6.26: почти белая (или пустая) иконка на прозрачном фоне — средняя
    /// яркость видимых пикселей ≥ 0.90 и нет ни одного тёмного/насыщенного
    /// пикселя. Нужна, чтобы не показывать белый логотип `signal.org` из
    /// Google s2 на светлой карточке, а взять цветной из Yandex.
    nonisolated static func isPaleOnTransparent(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let w = 16, h = 16
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return false
        }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var visible = 0
        var darkOrColorful = 0
        var lumSum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[i + 3]) / 255.0
            guard a > 0.15 else { continue }
            visible += 1
            let r = min(1.0, Double(pixels[i]) / 255.0 / a)
            let g = min(1.0, Double(pixels[i + 1]) / 255.0 / a)
            let b = min(1.0, Double(pixels[i + 2]) / 255.0 / a)
            let mx = max(r, g, b), mn = min(r, g, b)
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if lum < 0.82 || (mx - mn) > 0.22 { darkOrColorful += 1 }
            lumSum += lum
        }
        guard visible > 0 else { return true }
        return (lumSum / Double(visible)) >= 0.90 && darkOrColorful == 0
    }

    /// Google s2 (128 px) → DuckDuckGo (.ico) → Yandex favicon v2 (32 px).
    nonisolated static func sources(_ domain: String) -> [String] {
        let enc = domain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? domain
        return [
            "https://www.google.com/s2/favicons?domain=\(enc)&sz=128",
            "https://icons.duckduckgo.com/ip3/\(enc).ico",
            "https://favicon.yandex.net/favicon/v2/\(enc)?size=32",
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
            if root.isEmpty {
                if image != nil { image = nil }
                return
            }
            if let hit = DomainIconStore.shared.cachedImage(for: root) {
                if image !== hit { image = hit }
                return
            }
            let loaded = await DomainIconStore.shared.image(for: root)
            // v6.16: строка ушла с экрана или сменила домен — не трогаем её состояние.
            guard !Task.isCancelled else { return }
            if image !== loaded { image = loaded }
        }
    }
}
