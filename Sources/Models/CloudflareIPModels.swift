import Foundation

/// Один адрес края Cloudflare из `/cgi-bin/cf_ips`.
///
/// `vless` уже собран на роутере: UUID и путь XHTTP берутся из боевого конфига
/// `xray_sr`, поэтому в исходниках приложения (и в публичном GitHub) их нет.
struct CloudflareEdge: Decodable, Identifiable, Hashable {
    let ip: String
    let label: String?
    let primary: Bool?
    let vless: String

    var id: String { ip }

    /// Подпись как в Shadowrocket: «Flint4-XHTTP-172.64.155.209».
    var shownLabel: String { label ?? "Flint4-XHTTP-\(ip)" }
}

/// Ответ `GET /cgi-bin/cf_ips`.
struct CloudflareIPsResponse: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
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
}
