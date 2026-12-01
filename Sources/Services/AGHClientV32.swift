import Foundation

// MARK: - v3.2: DNS-перезаписи, временный белый список, «почему заблокировало»

struct AGHExplain: Decodable {
    struct Rule: Decodable, Hashable {
        var text: String?
        var filter_list_id: Int?
    }

    struct Entry: Decodable {
        var time: String
        var question: DNSQuestion
        var reason: String
        var rules: [Rule]?
        var answer: [DNSAnswer]?
        var client: String
        var elapsedMs: String?
    }

    struct Envelope: Decodable {
        var data: [Entry]?
    }

    var domain: String
    var blocked: Bool
    var reason: String
    var ruleText: String?
    var filterName: String?
    var clients: [String]
    var answers: [String]
    var checkedAt: Date
}

extension AGHClient {

    // MARK: - DNS Rewrites (/control/rewrite/*)

    func loadRewrites() async {
        isLoadingRewrites = true
        defer { isLoadingRewrites = false }
        guard let data = try? await request("/control/rewrite/list"),
              let decoded = try? JSONDecoder().decode([AGHRewrite].self, from: data) else {
            return
        }
        rewrites = decoded.sorted { $0.domain.localizedCaseInsensitiveCompare($1.domain) == .orderedAscending }
    }

    @discardableResult
    func addRewrite(domain: String, answer: String) async -> Bool {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !d.isEmpty, !a.isEmpty, d.contains(".") else {
            lastError = "Нужен домен и адрес"
            return false
        }
        do {
            _ = try await request("/control/rewrite/add", method: "POST",
                                  body: ["domain": d, "answer": a])
            await loadRewrites()
            Haptics.success()
            return true
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func deleteRewrite(_ item: AGHRewrite) async -> Bool {
        do {
            _ = try await request("/control/rewrite/delete", method: "POST",
                                  body: ["domain": item.domain, "answer": item.answer])
            await loadRewrites()
            Haptics.warning()
            return true
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            Haptics.error()
            return false
        }
    }

    // MARK: - Временный белый список

    private static let tempKey = "agh_temp_rules_v32"

    func loadTempRules() {
        guard let data = UserDefaults.standard.data(forKey: Self.tempKey),
              let items = try? JSONDecoder().decode([AGHTempRule].self, from: data) else {
            tempRules = []
            return
        }
        tempRules = items.sorted { $0.until < $1.until }
    }

    private func saveTempRules(_ items: [AGHTempRule]) {
        tempRules = items.sorted { $0.until < $1.until }
        if let data = try? JSONEncoder().encode(tempRules) {
            UserDefaults.standard.set(data, forKey: Self.tempKey)
        }
    }

    /// Разрешает домен на время: правило @@||domain^ живёт в user_rules до истечения.
    @discardableResult
    func allowTemporarily(_ domain: String, minutes: Int) async -> Bool {
        let clean = domain.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        guard !clean.isEmpty, clean.contains(".") else { return false }
        let rule = "@@||\(clean)^"
        await addUserRule(rule)
        let item = AGHTempRule(rule: rule,
                               until: Date().addingTimeInterval(Double(minutes) * 60).timeIntervalSince1970,
                               domain: clean,
                               title: "Разрешено на \(minutes < 60 ? "\(minutes) мин" : "\(minutes / 60) ч")")
        var items = tempRules.filter { $0.rule != rule }
        items.append(item)
        saveTempRules(items)
        AppNotifications.shared.scheduleTempRuleEnd(at: Date(timeIntervalSince1970: item.until),
                                                   domain: clean)
        Haptics.success()
        return true
    }

    /// Убирает истёкшие разрешения — вызывается при обновлении данных.
    func pruneTempRules() async {
        loadTempRulesIfNeeded()
        let now = Date().timeIntervalSince1970
        let expired = tempRules.filter { $0.until <= now }
        guard !expired.isEmpty else { return }
        var current = filtering?.user_rules ?? []
        for item in expired {
            current.removeAll { $0 == item.rule }
        }
        do {
            _ = try await request("/control/filtering/set_rules", method: "POST",
                                  body: ["rules": current])
            saveTempRules(tempRules.filter { $0.until > now })
            if let data = try? await request("/control/filtering/status"),
               let decoded = try? JSONDecoder().decode(FilteringStatus.self, from: data) {
                filtering = decoded
            }
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func loadTempRulesIfNeeded() {
        if tempRules.isEmpty {
            loadTempRules()
        }
    }

    @discardableResult
    func cancelTempRule(_ item: AGHTempRule) async -> Bool {
        await removeUserRule(item.rule)
        saveTempRules(tempRules.filter { $0.rule != item.rule })
        Haptics.warning()
        return true
    }

    // MARK: - «Почему заблокировало?»

    /// Ищет последние запросы домена в журнале и объясняет причину блокировки.
    func explain(domain: String) async -> AGHExplain? {
        let clean = domain.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        guard !clean.isEmpty else { return nil }
        let enc = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let data = try? await request("/control/querylog?search=\(enc)&limit=50"),
              let env = try? JSONDecoder().decode(AGHExplain.Envelope.self, from: data) else {
            return nil
        }
        let entries = env.data ?? []
        let blocked = entries.first { $0.reason.hasPrefix("Filtered") || $0.reason == "SafeBrowsing" || $0.reason == "Parental" }
        let chosen = blocked ?? entries.first
        let rule = chosen?.rules?.first
        var listName: String?
        if let listID = rule?.filter_list_id {
            listName = self.filterName(for: listID)
        }
        let clients = Array(Set(entries.prefix(20).map { $0.client })).sorted()
        let answers = (chosen?.answer ?? []).compactMap { $0.value }
        return AGHExplain(domain: clean,
                          blocked: blocked != nil,
                          reason: chosen?.reason ?? "NoData",
                          ruleText: rule?.text,
                          filterName: listName,
                          clients: clients,
                          answers: answers,
                          checkedAt: Date())
    }

    // MARK: - Точные счётчики правил

    /// Сколько правил реально загружено из включённых списков (по /control/filtering/status).
    var enabledListRules: Int {
        (filtering?.filters ?? []).filter { $0.enabled }.reduce(0) { $0 + $1.rules_count }
    }

    /// Свои правила без пустых строк — именно они меняются при добавлении домена.
    var userRulesCount: Int {
        (filtering?.user_rules ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }
}
