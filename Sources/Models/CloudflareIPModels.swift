import Foundation

/// Один адрес края Cloudflare из `/cgi-bin/cf_ips`.
///
/// `vless` уже собран на роутере: UUID и путь туннеля берутся из боевого
/// конфига `xray_sr`, поэтому в исходниках приложения (и в публичном GitHub)
/// их нет. v6.22: `?transport=ws` отдаёт ссылки `Flint4-WS-…`, без параметра —
/// прежние `Flint4-XHTTP-…`.
struct CloudflareEdge: Decodable, Identifiable, Hashable {
    let ip: String
    let label: String?
    let primary: Bool?
    let vless: String

    var id: String { ip }

    /// Подпись как в Shadowrocket: «Flint4-WS-172.64.155.209».
    var shownLabel: String { label ?? "Flint4-\(ip)" }
}

/// Ответ `GET /cgi-bin/cf_ips` (v6.22: `?transport=ws|xhttp`).
struct CloudflareIPsResponse: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
    var transport: String?
    var host: String?
    var sni: String?
    var port: Int?
    var inbound: String?
    var inboundPort: Int?
    var path: String?
    var serverMode: String?
    var mode: String?
    var checked: String?
    var count: Int?
    var ips: [CloudflareEdge]?
    var template: String?
    /// v6.23: UUID основного клиента входа с роутера — только в памяти,
    /// для сквозного VLESS-запроса внутри WebSocket (в исходниках не хранится).
    var uuid: String?
}

// MARK: - v6.21: пул подсетей Cloudflare и генератор случайной выборки

/// Подсеть Cloudflare, из которой сканер берёт случайные IPv4.
struct CloudflareSubnet: Hashable, Identifiable, Sendable {
    let cidr: String          // «141.101.183.0/24»
    let network: UInt32       // сетевой адрес как 32-битное целое
    let prefix: Int           // длина маски
    let priority: Bool        // приоритетная подсеть с форумов
    let note: String?         // короткая подпись: «RU whitelist», «теневая AS13335», …

    var id: String { cidr }

    init?(cidr: String, priority: Bool, note: String? = nil) {
        let parts = cidr.split(separator: "/")
        guard parts.count == 2,
              let prefix = Int(parts[1]), (0...32).contains(prefix),
              let raw = CloudflareSubnet.ipv4Value(String(parts[0])) else { return nil }
        let mask: UInt32 = prefix == 0 ? 0 : (UInt32.max << UInt32(32 - prefix))
        self.cidr = cidr
        self.network = raw & mask
        self.prefix = prefix
        self.priority = priority
        self.note = note
    }

    /// Сколько адресов в подсети (2^(32-prefix)).
    var hostCount: UInt32 {
        (prefix >= 32) ? 1 : (UInt32(1) << UInt32(32 - prefix))
    }

    /// Случайный адрес внутри подсети: сетевой `.0` пропускаем, остальные
    /// равновероятно (у Cloudflare anycast отвечает любой адрес из блока).
    func randomIP(using generator: inout SystemRandomNumberGenerator) -> String {
        let count = hostCount
        let offset: UInt32 = (count > 1) ? UInt32.random(in: 1..<count, using: &generator) : 0
        return CloudflareSubnet.string(from: network &+ offset)
    }

    static func ipv4Value(_ ip: String) -> UInt32? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let octet = UInt32(part), octet < 256 else { return nil }
            value = (value << 8) | octet
        }
        return value
    }

    static func string(from value: UInt32) -> String {
        "\((value >> 24) & 255).\((value >> 16) & 255).\((value >> 8) & 255).\(value & 255)"
    }
}

/// Один сгенерированный адрес выборки вместе с его подсетью.
struct CloudflareSampleIP: Hashable, Sendable {
    let ip: String
    let subnet: String
    let priority: Bool
    let note: String?
}

/// Пул подсетей Cloudflare для сканера.
enum CloudflareIPPool {
    /// Приоритетные подсети с форумов (проверяются первыми):
    /// - `141.101.183.0/24` — единственная подсеть CF из объединённых RU whitelist
    ///   (`kort0881/russia-whitelist`);
    /// - `8.6.112.0/24`, `8.47.69.0/24` — «теневые» подсети AS13335 (`ntc.party`, тред 17013);
    /// - `162.159.192.0/24`, `162.159.195.0/24` — edge-узлы `dme`/`fra`.
    static let forumSubnets: [CloudflareSubnet] = [
        CloudflareSubnet(cidr: "141.101.183.0/24", priority: true, note: "RU whitelist"),
        CloudflareSubnet(cidr: "8.6.112.0/24", priority: true, note: "теневая AS13335"),
        CloudflareSubnet(cidr: "8.47.69.0/24", priority: true, note: "теневая AS13335"),
        CloudflareSubnet(cidr: "162.159.192.0/24", priority: true, note: "edge dme/fra"),
        CloudflareSubnet(cidr: "162.159.195.0/24", priority: true, note: "edge dme/fra"),
    ].compactMap { $0 }

    /// Все 15 официальных IPv4 CIDR Cloudflare (`https://www.cloudflare.com/ips-v4/`).
    static let officialCIDRs: [String] = [
        "103.21.244.0/22",
        "103.22.200.0/22",
        "103.31.4.0/22",
        "104.16.0.0/13",
        "104.24.0.0/14",
        "108.162.192.0/18",
        "131.0.72.0/22",
        "141.101.64.0/18",
        "162.158.0.0/15",
        "172.64.0.0/13",
        "173.245.48.0/20",
        "188.114.96.0/20",
        "190.93.240.0/20",
        "197.234.240.0/22",
        "198.41.128.0/17",
    ]

    static let officialSubnets: [CloudflareSubnet] = officialCIDRs.compactMap {
        CloudflareSubnet(cidr: $0, priority: false)
    }

    static let allSubnets: [CloudflareSubnet] = forumSubnets + officialSubnets

    /// Случайная выборка из `count` адресов:
    /// - приоритетные подсети с форумов — первыми (≈ 3/10 выборки, по кругу);
    /// - остальные — равномерно по всем 15 официальным блокам (по кругу), чтобы
    ///   ни один CIDR не остался без проверки.
    static func sample(count: Int, excluding: Set<String> = []) -> [CloudflareSampleIP] {
        guard count > 0, !forumSubnets.isEmpty, !officialSubnets.isEmpty else { return [] }
        var generator = SystemRandomNumberGenerator()
        var used = excluding
        var result: [CloudflareSampleIP] = []

        let priorityCount = min(count, max(forumSubnets.count, count * 3 / 10))
        let officialCount = count - priorityCount

        var pIndex = 0
        var pAdded = 0
        var pAttempts = 0
        let pLimit = priorityCount * 20 + 40
        while pAdded < priorityCount && pAttempts < pLimit {
            pAttempts += 1
            let subnet = forumSubnets[pIndex % forumSubnets.count]
            pIndex += 1
            if let ip = uniqueIP(in: subnet, used: &used, using: &generator) {
                result.append(CloudflareSampleIP(ip: ip, subnet: subnet.cidr,
                                                 priority: true, note: subnet.note))
                pAdded += 1
            }
        }

        var oIndex = 0
        var oAdded = 0
        var oAttempts = 0
        let oLimit = officialCount * 20 + 40
        while oAdded < officialCount && oAttempts < oLimit {
            oAttempts += 1
            let subnet = officialSubnets[oIndex % officialSubnets.count]
            oIndex += 1
            if let ip = uniqueIP(in: subnet, used: &used, using: &generator) {
                result.append(CloudflareSampleIP(ip: ip, subnet: subnet.cidr,
                                                 priority: false, note: nil))
                oAdded += 1
            }
        }
        return result
    }

    private static func uniqueIP(in subnet: CloudflareSubnet, used: inout Set<String>,
                                 using generator: inout SystemRandomNumberGenerator) -> String? {
        for _ in 0..<64 {
            let ip = subnet.randomIP(using: &generator)
            if used.insert(ip).inserted { return ip }
        }
        return nil
    }
}

// MARK: - v6.21: ссылка vless:// для произвольного адреса Cloudflare

/// UUID и путь туннеля живут только на роутере (`/cgi-bin/cf_ips`): здесь мы
/// подставляем новый адрес в шаблон с роутера, не храня секретов в приложении.
enum CloudflareLinkBuilder {
    /// UUID из готовой ссылки профиля с роутера (у WS и XHTTP свои UUID),
    /// а если ссылок нет — из основного устройства `vless_gen`.
    static func uuid(response: CloudflareIPsResponse?, primary: VLESSDevice?) -> String? {
        if let link = response?.ips?.first?.vless, let id = uuid(fromLink: link) { return id }
        if let uuid = primary?.uuid, !uuid.isEmpty { return uuid }
        return nil
    }

    /// v6.23: строка UUID (`xxxxxxxx-xxxx-…`) → 16 байт для VLESS-запроса.
    static func uuidBytes(from string: String) -> [UInt8]? {
        let hex = string.replacingOccurrences(of: "-", with: "").lowercased()
        guard hex.count == 32 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let value = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(value)
            index = next
        }
        return bytes
    }

    static func uuid(fromLink link: String) -> String? {
        guard let scheme = link.range(of: "vless://") else { return nil }
        let rest = link[scheme.upperBound...]
        guard let at = rest.firstIndex(of: "@") else { return nil }
        let id = String(rest[..<at])
        return id.isEmpty ? nil : id
    }

    /// Готовая `vless://` для нового адреса: подстановка в шаблон роутера
    /// (`{id}` / `{ip}`), а если шаблона нет — замена хоста в готовой ссылке.
    static func vlessLink(for ip: String, response: CloudflareIPsResponse?,
                          primary: VLESSDevice?) -> String? {
        guard let response else { return nil }
        if let template = response.template, !template.isEmpty, template.contains("{ip}") {
            var link = template.replacingOccurrences(of: "{ip}", with: ip)
            if link.contains("{id}") {
                guard let id = uuid(response: response, primary: primary) else { return nil }
                link = link.replacingOccurrences(of: "{id}", with: id)
            }
            if !link.contains("{") { return link }
        }
        let sample = response.ips?.first(where: { $0.primary == true })?.vless
            ?? response.ips?.first?.vless
        if let sample {
            return replacingHost(in: sample, with: ip)
        }
        return nil
    }

    /// `vless://<uuid>@<старый ip>:443?…#…<старый ip>` → адрес заменяется на новый
    /// (и в хосте, и в метке `#…`).
    static func replacingHost(in link: String, with ip: String) -> String? {
        guard let scheme = link.range(of: "://") else { return nil }
        let afterScheme = link[scheme.upperBound...]
        guard let at = afterScheme.firstIndex(of: "@") else { return nil }
        let hostStart = afterScheme.index(after: at)
        guard let hostEnd = afterScheme[hostStart...].firstIndex(where: { $0 == ":" || $0 == "/" || $0 == "?" || $0 == "#" }) else { return nil }
        let oldHost = String(afterScheme[hostStart..<hostEnd])
        guard !oldHost.isEmpty, oldHost != ip else { return link }
        var out = String(link[..<hostStart]) + ip + String(link[hostEnd...])
        if let hash = out.firstIndex(of: "#") {
            let fragment = String(out[out.index(after: hash)...])
            if fragment.contains(oldHost) {
                out = String(out[..<hash]) + "#" + fragment.replacingOccurrences(of: oldHost, with: ip)
            }
        }
        return out
    }
}
