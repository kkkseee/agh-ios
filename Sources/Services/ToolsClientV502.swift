import Foundation

// MARK: - v5.0.2: Wi-Fi-журнал и слепки конфигов
//
// Два новых CGI на uhttpd :8089, оба только читают и не трогают ничего лишнего:
//  * `/cgi-bin/wifi_events` — кто в Wi-Fi и лента подключений (сервер build 40);
//  * `/cgi-bin/safety` — список слепков `/root/safety/snap`, проверка сумм,
//    откат `rollback.sh` в фоне (build 41, сделан в этом релизе).
//
// Ошибки в фоне (опрос после откатa, тихое обновление ленты) не пишутся в
// `lastError`, чтобы не мигало красным, когда роутер просто перезагружается.

extension ToolsClient {

    // MARK: - Wi-Fi-журнал

    /// Полная загрузка (since == nil) или догрузка новых событий (since = последний epoch).
    /// `limit` не больше 500 — больше CGI всё равно отрежет.
    @discardableResult
    func loadWifiJournal(since: Int? = nil, limit: Int = 200, silent: Bool = false) async -> Bool {
        if !silent { isLoadingWifiJournal = true }
        defer { if !silent { isLoadingWifiJournal = false } }
        var path = "/cgi-bin/wifi_events?limit=\(min(max(limit, 1), 500))"
        if let since, since > 0 { path += "&since=\(since)" }
        do {
            let res = try await get(WifiJournalResponse.self, path, timeout: 25)
            guard res.ok != false else {
                if !silent { lastError = "журнал Wi-Fi не ответил" }
                return false
            }
            if let incoming = res.events {
                if since == nil || since == 0 || wifiJournal == nil {
                    wifiJournal = WifiJournalResponse(ok: res.ok, updated: res.updated,
                                                      pollOk: res.pollOk, count: res.count,
                                                      total: res.total,
                                                      events: Self.uniqueEvents(incoming),
                                                      clients: res.clients)
                } else {
                    let old = wifiJournal?.events ?? []
                    let merged = Self.uniqueEvents(incoming + old)
                    wifiJournal = WifiJournalResponse(ok: res.ok, updated: res.updated,
                                                      pollOk: res.pollOk,
                                                      count: merged.count,
                                                      total: res.total,
                                                      events: merged,
                                                      clients: res.clients ?? wifiJournal?.clients)
                }
            } else if since == nil || since == 0 {
                wifiJournal = res
            } else if let clients = res.clients {
                // Догрузка без новых событий: свежий список клиентов всё равно нужен.
                let old = wifiJournal?.events ?? []
                wifiJournal = WifiJournalResponse(ok: res.ok, updated: res.updated,
                                                  pollOk: res.pollOk, count: old.count,
                                                  total: res.total, events: old, clients: clients)
            }
            return true
        } catch {
            if !silent { fail("wifi_events", error) }
            return false
        }
    }

    /// Последний epoch в ленте — с него просим «только новое».
    var wifiJournalLastEpoch: Int? {
        let epochs = (wifiJournal?.events ?? []).compactMap { $0.epoch }.filter { $0 > 0 }
        return epochs.max()
    }

    /// Убирает дубли из ленты (сборщик может записать одно и то же событие дважды:
    /// строка hostapd и минутный опрос) и сохраняет порядок «свежее сверху».
    static func uniqueEvents(_ events: [WifiJournalEvent]) -> [WifiJournalEvent] {
        var seen = Set<String>()
        var out: [WifiJournalEvent] = []
        for event in events {
            let key = "\(event.epoch ?? 0)|\(event.mac ?? "")|\(event.event)"
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(event)
        }
        return out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    // MARK: - Слепки и восстановление

    /// `GET ?action=list` — слепки, MemAvailable и состояние отката.
    @discardableResult
    func loadSafety(silent: Bool = false) async -> Bool {
        if !silent { isLoadingSafety = true }
        defer { if !silent { isLoadingSafety = false } }
        do {
            let res = try await get(SafetyListResponse.self, "/cgi-bin/safety?action=list", timeout: 25)
            guard res.ok != false else {
                if !silent { lastError = res.error ?? "слепки не ответили" }
                return false
            }
            safetyList = res
            return true
        } catch {
            if !silent { fail("safety_list", error) }
            return false
        }
    }

    /// `GET ?action=verify&ts=…` — sha256sum -c по манифесту одного слепка.
    @discardableResult
    func verifySafety(_ ts: String) async -> SafetyVerifyResponse? {
        safetyWorkingTs = ts
        defer { safetyWorkingTs = nil }
        do {
            let res = try await get(SafetyVerifyResponse.self,
                                    "/cgi-bin/safety?action=verify&ts=\(ts)", timeout: 60)
            safetyVerify[ts] = res
            if res.ok == true { Haptics.success() } else { Haptics.warning() }
            await loadSafety(silent: true)
            return res
        } catch {
            fail("safety_verify", error)
            return nil
        }
    }

    /// `GET ?action=failed` — сохранённые «сломанные» состояния (только просмотр).
    func loadSafetyFailed() async -> [SafetySnapshot] {
        do {
            let res = try await get(SafetyListResponse.self,
                                    "/cgi-bin/safety?action=failed", timeout: 25)
            return res.items ?? []
        } catch {
            fail("safety_failed", error)
            return []
        }
    }

    /// `POST ?action=restore&ts=…&confirm=RESTORE&code=…` — только POST, откат идёт в фоне.
    /// `code` — последние 8 символов ключа восстановления: без верного кода сервер
    /// отвечает `bad_code` и ничего не запускает.
    /// Ответ `started: true` означает, что rollback.sh запущен, а не что он закончился.
    @discardableResult
    func restoreSafety(_ ts: String, code: String) async -> SafetyRestoreResponse? {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        let encoded = clean.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? clean
        do {
            let res = try await post(SafetyRestoreResponse.self,
                                     "/cgi-bin/safety?action=restore&ts=\(ts)&confirm=RESTORE&code=\(encoded)",
                                     [:], timeout: 40)
            safetyRestore = res
            if res.ok == true {
                Haptics.success()
            } else {
                lastError = res.error ?? "откат не запустился"
                Haptics.error()
            }
            return res
        } catch {
            fail("safety_restore", error)
            Haptics.error()
            return nil
        }
    }
}
