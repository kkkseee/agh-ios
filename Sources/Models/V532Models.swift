import Foundation

// MARK: - v5.3.2 (build 55): маршрут запроса и реальный выходной IP
//
// Данные приходят из CGI `/cgi-bin/route_map`: он смотрит живые правила и узлы
// OpenClash и замеряет настоящий выходной IP (у DIRECT — внешний IP МТС, у
// узла — его собственный, как на сайтах определения IP). Поэтому здесь нет
// ни одного адреса в коде: что вернул роутер, то и показываем.

/// Одна цель маршрута: группа OpenClash, одиночный узел или DIRECT.
struct RouteTargetInfo: Codable, Equatable {
    var type: String?
    var now: String?
    var node: String?
    var nodeFull: String?
    var chain: [String]?
    var exitIP: String?
    var exitAt: Double?

    enum CodingKeys: String, CodingKey {
        case type, now, node, chain
        case nodeFull = "node_full"
        case exitIP = "exit_ip"
        case exitAt = "exit_at"
    }
}

/// Куда уйдёт запрос: какое правило поймало домен, какая группа, какой узел и
/// какой у него сейчас реальный выходной IP.
struct RouteMatch: Codable, Equatable {
    var domain: String?
    var rule: String?
    var target: String?
    /// group | proxy | direct | reject | none
    var kind: String?
    var node: String?
    var nodeFull: String?
    var chain: [String]?
    var exitIP: String?
    var exitAt: Double?

    enum CodingKeys: String, CodingKey {
        case domain, rule, target, kind, node, chain
        case nodeFull = "node_full"
        case exitIP = "exit_ip"
        case exitAt = "exit_at"
    }

    var isDirect: Bool { kind == "direct" }
    var isRejected: Bool { kind == "reject" || kind == "reject-drop" }

    /// «DIRECT · МТС», «YouTube → Albania-AWG», «FALLBACK → SE #1».
    var routeTitle: String {
        if isDirect { return "DIRECT · МТС" }
        let group = (target ?? "").trimmingCharacters(in: .whitespaces)
        let live = (node ?? "").trimmingCharacters(in: .whitespaces)
        if group.isEmpty && live.isEmpty { return "—" }
        if live.isEmpty || group == live { return live.isEmpty ? group : live }
        return "\(group) → \(live)"
    }

    /// Цепочка целиком, если она длиннее двух звеньев: «FALLBACK → Auto-Fallback
    /// → SE1-Main → SE #1». Для короткой хватает `routeTitle`.
    var chainTitle: String? {
        guard let chain, chain.count > 2 else { return nil }
        return chain.joined(separator: " → ")
    }

    /// v6.8: короткая метка для строки журнала — «DIRECT», «SE #1», «Albania-AWG».
    var shortLabel: String? {
        if isDirect { return "DIRECT" }
        if isRejected { return "REJECT" }
        if kind == "none" { return nil }
        let live = (node ?? "").trimmingCharacters(in: .whitespaces)
        if !live.isEmpty { return live }
        let group = (target ?? "").trimmingCharacters(in: .whitespaces)
        if !group.isEmpty { return group }
        return nil
    }
}

/// Ответ `/cgi-bin/route_map`.
struct RouteMapResponse: Codable {
    var ok: Bool?
    var now: Double?
    var updatedAt: Double?
    var ttl: Double?
    var direct: RouteTargetInfo?
    var groups: [String: RouteTargetInfo]?
    var match: RouteMatch?

    enum CodingKeys: String, CodingKey {
        case ok, now, direct, groups, match, ttl
        case updatedAt = "updated_at"
    }
}
