import Foundation

// MARK: - v6.7: «Ключи и CID» (`/cgi-bin/pkey`)

/// Сохранённая на SSD запись: ключ или CID.
struct PKeyItem: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String?
    var title: String?
    var key: String?
    var cid: String?
    var iid: String?
    var product: String?
    var licenseType: String?
    var type: String?
    var remaining: Int?
    var note: String?
    var createdAt: Int?
    var created: String?
}

struct PKeyFeedSummary: Decodable, Hashable {
    var ts: Int?
    var count: Int?
    var error: String?
}

struct PKeyFeedsBrief: Decodable, Hashable {
    var pkeytool: PKeyFeedSummary?
    var kichhoat: PKeyFeedSummary?
}

struct PKeyListResponse: Decodable {
    var ok: Bool?
    var ts: Int?
    var q: String?
    var count: Int?
    var items: [PKeyItem]?
    var feeds: PKeyFeedsBrief?
    var error: String?
}

struct PKeyCidResponse: Decodable {
    var ok: Bool?
    var iid: String?
    var iidFormatted: String?
    var cid: String?
    var cidFormatted: String?
    var pid: String?
    var product: String?
    var key: String?
    var source: String?
    var error: String?
}

struct PKeyCheckResponse: Decodable {
    var ok: Bool?
    var key: String?
    var product: String?
    var licenseType: String?
    var type: String?
    var remaining: Int?
    var activeCount: String?
    var alive: Bool?
    var keyConfig: String?
    var edition: String?
    var pid: String?
    var productId: String?
    var channel: String?
    var part: String?
    var showMessage: String?
    var source: String?
    var error: String?
}

struct PKeyFeedEntry: Decodable, Identifiable, Hashable {
    var key: String?
    var product: String?
    var remaining: Int?
    var count: String?
    var type: String?
    var time: String?
    var status: String?
    var author: String?
    var url: String?
    var source: String?

    var id: String {
        (key ?? "") + "|" + (product ?? "") + "|" + (time ?? "") + "|" + (source ?? "") + "|" + (url ?? "")
    }
}

struct PKeyFeedBlock: Decodable {
    var ts: Int?
    var count: Int?
    var entries: [PKeyFeedEntry]?
    var error: String?
}

struct PKeyFeedsResponse: Decodable {
    var ok: Bool?
    var ts: Int?
    var q: String?
    var pkeytool: PKeyFeedBlock?
    var kichhoat: PKeyFeedBlock?
    var jike: PKeyFeedBlock?
    var errors: [String: String]?
    var error: String?
}

/// v6.8: одна запись истории получения CID (30 дней, SSD `/agh_keys/cid_history.json`).
struct PKeyCidHistoryItem: Decodable, Identifiable, Hashable {
    var ts: Int?
    var date: String?
    var time: String?
    var created: String?
    var at: String?
    var product: String?
    var pid: String?
    var iid: String?
    var iidFormatted: String?
    var cid: String?
    var cidFormatted: String?
    var key: String?
    var source: String?

    var id: String {
        [cidFormatted ?? cid ?? "", iidFormatted ?? iid ?? "", key ?? "", created ?? at ?? date ?? "", time ?? ""]
            .joined(separator: "|")
    }

    /// Дата и время одной строкой, как их отдаёт сервер.
    var stamp: String {
        if let c = created, !c.isEmpty { return c }
        if let a = at, !a.isEmpty { return a }
        let d = (date ?? "").trimmingCharacters(in: .whitespaces)
        let t = (time ?? "").trimmingCharacters(in: .whitespaces)
        return [d, t].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

struct PKeyCidHistoryResponse: Decodable {
    var ok: Bool?
    var ts: Int?
    var count: Int?
    var days: Int?
    var items: [PKeyCidHistoryItem]?
    var error: String?
}

struct PKeySaveResponse: Decodable {
    var ok: Bool?
    var duplicate: Bool?
    var item: PKeyItem?
    var count: Int?
    var message: String?
    var error: String?
}

struct PKeyDeleteResponse: Decodable {
    var ok: Bool?
    var id: String?
    var count: Int?
    var error: String?
}

// MARK: - v6.7: двойной Speedtest (`/cgi-bin/speedtest`)

struct SpeedtestSide: Decodable, Hashable {
    var id: String?
    var title: String?
    var ok: Bool?
    var route: String?
    var server: String?
    var proxy: String?
    var pingMs: Double?
    var downMbps: Double?
    var upMbps: Double?
    var ip: String?
    var isp: String?
    var city: String?
    var country: String?
    var asn: String?
    var colo: String?
    var bytesDown: Int?
    var bytesUp: Int?
    var error: String?
}

struct SpeedtestRunResponse: Decodable {
    var ok: Bool?
    var ts: String?
    var epoch: Int?
    var elapsedMs: Int?
    var direct: SpeedtestSide?
    var vpn: SpeedtestSide?
    var error: String?
}

struct SpeedtestHistoryItem: Decodable, Identifiable, Hashable {
    var ts: Int?
    var time: String?
    var elapsedMs: Int?
    var direct: SpeedtestSide?
    var vpn: SpeedtestSide?

    var id: Int { ts ?? 0 }
}

struct SpeedtestHistoryResponse: Decodable {
    var ok: Bool?
    var count: Int?
    var items: [SpeedtestHistoryItem]?
    var error: String?
}

// MARK: - v6.7: почта @kiski.loc.cc (`/cgi-bin/tempmail`)

struct TempMailbox: Decodable, Identifiable, Hashable {
    var id: String
    var address: String?
    var local: String?
    var domain: String?
    var provider: String?
    var hidden: Bool?
    var auto: Bool?
    var createdAt: Int?
    var created: String?
    var lastMessageAt: Int?
    var lastFrom: String?
    var lastSubject: String?
    var lastCode: String?
    var count: Int?
}

struct TempMailListResponse: Decodable {
    var ok: Bool?
    var ts: Int?
    var domain: String?
    var count: Int?
    var hiddenCount: Int?
    var showHidden: Bool?
    var mailboxes: [TempMailbox]?
    var error: String?
}

struct TempMailboxResponse: Decodable {
    var ok: Bool?
    var mailbox: TempMailbox?
    var error: String?
}

struct TempMailMessageSummary: Decodable, Identifiable, Hashable {
    var id: String
    var from: String?
    var to: String?
    var subject: String?
    var date: String?
    var received: String?
    var receivedAt: Int?
    var code: String?
    var preview: String?
    var source: String?
}

struct TempMailMessagesResponse: Decodable {
    var ok: Bool?
    var mailbox: TempMailbox?
    var provider: String?
    var count: Int?
    var messages: [TempMailMessageSummary]?
    var error: String?
}

struct TempMailMessage: Decodable {
    var id: String
    var from: String?
    var to: String?
    var subject: String?
    var date: String?
    var received: String?
    var receivedAt: Int?
    var text: String?
    var html: String?
    var code: String?
    var messageId: String?
    var rawSize: Int?
    var source: String?
}

struct TempMailMessageResponse: Decodable {
    var ok: Bool?
    var mailbox: TempMailbox?
    var message: TempMailMessage?
    var error: String?
}
