import Foundation

// MARK: - v3.2: сервисы OpenClash, Tailscale, порты, MAC, диск, пинг, тумблеры

extension ToolsClient {

    // MARK: Группы и узлы сервисов

    func loadProxyGroups() async {
        isLoadingGroups = true
        defer { isLoadingGroups = false }
        do {
            let res = try await get(ProxyGroupsResponse.self,
                                    "/cgi-bin/openclash?action=groups", timeout: 25)
            if res.ok == false {
                lastError = res.error ?? "группы не пришли"
                return
            }
            proxyGroups = res.groups ?? []
            lastError = nil
        } catch { fail("groups", error) }
    }

    /// Переключение узла внутри группы (сервиса) с бэкапом прежнего выбора.
    @discardableResult
    func setGroupNode(group: String, node: String) async -> Bool {
        workingNode = group
        defer { workingNode = nil }
        do {
            let res = try await post(NodeSwitchResult.self, "/cgi-bin/openclash",
                                     ["action": "node", "group": group, "node": node],
                                     timeout: 40)
            if res.ok == false {
                lastError = res.error ?? "узел не переключился"
                Haptics.error()
                return false
            }
            message = "\(group): \(res.now ?? node)"
            Haptics.success()
            await loadProxyGroups()
            return true
        } catch { fail("group_node", error); Haptics.error(); return false }
    }

    @discardableResult
    func restoreGroupNode(_ group: String) async -> Bool {
        do {
            let res = try await post(NodeSwitchResult.self, "/cgi-bin/openclash",
                                     ["action": "restore_group", "group": group], timeout: 40)
            if res.ok == false {
                lastError = res.error ?? "не вернулось"
                return false
            }
            Haptics.success()
            await loadProxyGroups()
            return true
        } catch { fail("group_restore", error); return false }
    }

    // MARK: Любой узел для любой группы (v3.2.1)

    /// Все доступные серверы: подписка + свои узлы, с задержками.
    func loadAvailableNodes() async {
        isLoadingNodes = true
        defer { isLoadingNodes = false }
        do {
            let res = try await get(AllNodesResponse.self,
                                    "/cgi-bin/openclash?action=nodes", timeout: 25)
            if res.ok == false {
                lastError = res.error ?? "серверы не пришли"
                return
            }
            availableNodes = res.nodes ?? []
            manualGroups = res.manual ?? [:]
            lastError = nil
        } catch { fail("nodes", error) }
    }

    /// Любой узел в любую группу: сервер сам переводит группу в ручной режим,
    /// проверяет конфиг (clash_meta -t) и перечитывает его без перезапуска.
    @discardableResult
    func setAnyGroupNode(group: String, node: String) async -> Bool {
        workingNode = group
        defer { workingNode = nil }
        do {
            let res = try await post(NodeSwitchResult.self, "/cgi-bin/openclash",
                                     ["action": "group_set_node",
                                      "group": group, "node": node], timeout: 150)
            if res.ok == false {
                lastError = res.error ?? "узел не переключился"
                Haptics.error()
                return false
            }
            message = "\(group): \(res.now ?? node)"
            Haptics.success()
            await loadProxyGroups()
            await loadAvailableNodes()
            return true
        } catch { fail("group_set_node", error); Haptics.error(); return false }
    }

    /// Вернуть этой группе её автоподбор (остальные группы не затрагиваются).
    @discardableResult
    func restoreGroupAuto(_ group: String) async -> Bool {
        workingNode = group
        defer { workingNode = nil }
        do {
            let res = try await post(NodeSwitchResult.self, "/cgi-bin/openclash",
                                     ["action": "group_restore", "group": group], timeout: 150)
            if res.ok == false {
                lastError = res.error ?? "автоподбор не вернулся"
                Haptics.error()
                return false
            }
            message = "\(group): автоподбор"
            Haptics.success()
            await loadProxyGroups()
            await loadAvailableNodes()
            return true
        } catch { fail("group_restore_auto", error); Haptics.error(); return false }
    }

    // MARK: Правила маршрутизации

    func loadRules() async {
        isLoadingRules = true
        defer { isLoadingRules = false }
        do {
            let res = try await get(ClashRulesResponse.self,
                                    "/cgi-bin/openclash?action=rules", timeout: 20)
            if res.ok == false {
                lastError = res.error ?? "правила не пришли"
                return
            }
            clashRules = res.rules ?? []
        } catch { fail("rules", error) }
    }

    /// Добавить правило. apply=false — только записать в файл (применится при
    /// следующем перезапуске OpenClash), apply=true — перезапустить сразу.
    @discardableResult
    func addRule(_ rule: String, apply: Bool) async -> Bool {
        do {
            let res = try await post(RuleActionResult.self, "/cgi-bin/openclash",
                                     ["action": "rule_add", "rule": rule, "apply": apply],
                                     timeout: 130)
            if res.ok == false {
                lastError = res.error ?? "правило не добавилось"
                Haptics.error()
                return false
            }
            message = apply ? "Правило добавлено и применено" : "Правило записано"
            Haptics.success()
            await loadRules()
            return true
        } catch { fail("rule_add", error); Haptics.error(); return false }
    }

    @discardableResult
    func deleteRule(_ rule: ClashRule, apply: Bool) async -> Bool {
        do {
            let res = try await post(RuleActionResult.self, "/cgi-bin/openclash",
                                     ["action": "rule_del", "index": rule.index,
                                      "apply": apply], timeout: 130)
            if res.ok == false {
                lastError = res.error ?? "правило не удалилось"
                Haptics.error()
                return false
            }
            Haptics.warning()
            await loadRules()
            return true
        } catch { fail("rule_del", error); Haptics.error(); return false }
    }

    /// Какой группой/узлом сейчас обслуживается домен («почему так»).
    func whyBlockedOrRouted(domain: String) async -> WhyResult? {
        let enc = domain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        do {
            return try await get(WhyResult.self,
                                 "/cgi-bin/openclash?action=why&domain=\(enc)", timeout: 25)
        } catch {
            fail("why", error)
            return nil
        }
    }

    // MARK: Tailscale

    func loadTailscale() async {
        isLoadingTailscale = true
        defer { isLoadingTailscale = false }
        do {
            let res = try await get(TailscaleInfo.self, "/cgi-bin/tailscale?action=devices",
                                    timeout: 30)
            if res.ok == false {
                lastError = res.error ?? "Tailscale не ответил"
                tailscale = res
                return
            }
            tailscale = res
            lastError = nil
        } catch {
            // Старый CGI без Cloud API — показываем хотя бы локальный статус
            do {
                let res = try await get(TailscaleInfo.self, "/cgi-bin/sysinfo?action=tailscale",
                                        timeout: 25)
                tailscale = res
                if res.ok == false { lastError = res.error ?? "Tailscale не ответил" }
            } catch { fail("tailscale", error) }
        }
    }

    // MARK: Cloudflare IP «с улицы»

    /// Список адресов Cloudflare и готовые `vless://` ссылки для входа «с улицы».
    /// UUID, путь и хост живут в конфиге на роутере — приложение их только получает.
    /// v6.22: `transport` = "ws" → `/cgi-bin/cf_ips?transport=ws` (inbound in_ws_sr,
    /// ссылки `Flint4-WS-…`); "xhttp" (по умолчанию) — прежний ответ роутера.
    func loadCloudflareIPs(transport: String = "xhttp") async {
        isLoadingCfIPs = true
        defer { isLoadingCfIPs = false }
        let isWS = transport.lowercased() == "ws"
        let path = isWS ? "/cgi-bin/cf_ips?transport=ws" : "/cgi-bin/cf_ips"
        do {
            let res = try await get(CloudflareIPsResponse.self, path, timeout: 20)
            if isWS { cfIPsWS = res } else { cfIPs = res }
            if res.ok == false {
                lastError = res.error ?? "Роутер не отдал список адресов"
            } else {
                lastError = nil
            }
        } catch { fail("cf_ips", error) }
    }

    /// Одобрить устройство из списка ожидающих (`authorized == false`).
    @discardableResult
    func authorizeTailscaleDevice(_ device: TailscaleDevice) async -> Bool {
        tailscaleWorking = device.id
        defer { tailscaleWorking = nil }
        do {
            let res = try await post(TailscaleAction.self, "/cgi-bin/tailscale",
                                     ["action": "authorize", "device_id": device.id],
                                     timeout: 30)
            guard res.ok != false else {
                lastError = res.error ?? "Не удалось одобрить"
                Haptics.error()
                return false
            }
            message = "Устройство «\(device.name)» одобрено"
            Haptics.success()
            await loadTailscale()
            return true
        } catch {
            fail("tailscale-authorize", error); Haptics.error(); return false
        }
    }

    /// Удалить узел из тайлнета (тот же шаг, что и в админке Tailscale).
    @discardableResult
    func deleteTailscaleDevice(_ device: TailscaleDevice) async -> Bool {
        tailscaleWorking = device.id
        defer { tailscaleWorking = nil }
        do {
            let res = try await post(TailscaleAction.self, "/cgi-bin/tailscale",
                                     ["action": "delete", "device_id": device.id],
                                     timeout: 30)
            guard res.ok != false else {
                lastError = res.error ?? "Не удалось удалить устройство"
                Haptics.error()
                return false
            }
            message = "Устройство «\(device.name)» удалено из сети"
            Haptics.success()
            await loadTailscale()
            return true
        } catch {
            fail("tailscale-delete", error); Haptics.error(); return false
        }
    }

    /// Сгенерировать одноразовый Auth Key на роутере (ключ живёт только на нём).
    func createTailscaleKey(seconds: Int) async -> TailscaleAuthKey? {
        isCreatingTailscaleKey = true
        defer { isCreatingTailscaleKey = false }
        do {
            let res = try await post(TailscaleAction.self, "/cgi-bin/tailscale",
                                     ["action": "create_key", "expiry_seconds": seconds],
                                     timeout: 30)
            guard res.ok != false, let key = res.key, !key.isEmpty else {
                lastError = res.error ?? "Не удалось создать ключ"
                Haptics.error()
                return nil
            }
            Haptics.success()
            return TailscaleAuthKey(id: res.id ?? key, key: key,
                                    expires: res.expires ?? "",
                                    seconds: res.expirySeconds ?? seconds)
        } catch {
            fail("tailscale-key", error); Haptics.error(); return nil
        }
    }

    var tailscaleAdminURL: URL? {
        URL(string: tailscale?.adminUrl ?? "https://login.tailscale.com/admin/machines")
    }

    // MARK: Порты, MAC, диск, пинг

    func loadSysInfo() async {
        do {
            let res = try await get(SysInfo.self, "/cgi-bin/sysinfo", timeout: 25)
            sysInfo = res
            if let c = res.cables { cables = c }
            if let m = res.mac { mac = m }
            if let s = res.ssd { ssd = s }
        } catch { fail("sysinfo", error) }
    }

    func loadCables() async {
        do {
            let res = try await get(CablesOnlyResponse.self, "/cgi-bin/sysinfo?action=cables")
            cables = res.ports ?? []
        } catch { fail("cables", error) }
    }

    func loadMac() async {
        do {
            mac = try await get(WanMacInfo.self, "/cgi-bin/sysinfo?action=mac")
        } catch { fail("mac", error) }
    }

    @discardableResult
    func setMac(random: Bool, value: String = "") async -> Bool {
        isSwitchingMac = true
        defer { isSwitchingMac = false }
        do {
            let body: [String: Any] = random
                ? ["action": "mac_random"]
                : ["action": "mac_set", "mac": value]
            let res = try await post(WanMacInfo.self, "/cgi-bin/sysinfo", body, timeout: 60)
            if res.ok == false {
                lastError = res.error ?? "MAC не сменился"
                Haptics.error()
                return false
            }
            message = "MAC WAN: \(res.requested ?? res.mac ?? "")"
            Haptics.success()
            await loadMac()
            return true
        } catch { fail("mac_set", error); Haptics.error(); return false }
    }

    @discardableResult
    func resetMac() async -> Bool {
        isSwitchingMac = true
        defer { isSwitchingMac = false }
        do {
            let res = try await post(WanMacInfo.self, "/cgi-bin/sysinfo",
                                     ["action": "mac_reset"], timeout: 60)
            if res.ok == false {
                lastError = res.error ?? "MAC не сбросился"
                return false
            }
            Haptics.warning()
            await loadMac()
            return true
        } catch { fail("mac_reset", error); return false }
    }

    func loadSSD() async {
        do { ssd = try await get(SSDInfo.self, "/cgi-bin/sysinfo?action=smart") }
        catch { fail("smart", error) }
    }

    func runPingMonitor() async {
        isPinging = true
        defer { isPinging = false }
        do {
            let res = try await get(PingResponse.self, "/cgi-bin/sysinfo?action=ping",
                                    timeout: 40)
            pingItems = res.items ?? []
        } catch { fail("ping", error) }
    }

    // MARK: Тумблеры устройства: VPN и Интернет

    @discardableResult
    func setDeviceInternet(_ device: RouterDevice, on: Bool) async -> Bool {
        workingDevice = device.id
        defer { workingDevice = nil }
        do {
            _ = try await post(DevicesResponseV32.self, "/cgi-bin/devices",
                               ["action": "internet", "mac": device.mac,
                                "ip": device.ip, "on": on], timeout: 40)
            await loadDevices()
            if on { Haptics.success() } else { Haptics.warning() }
            return true
        } catch { fail("internet_toggle", error); Haptics.error(); return false }
    }

    @discardableResult
    func setDeviceVPN(_ device: RouterDevice, on: Bool) async -> Bool {
        workingDevice = device.id
        defer { workingDevice = nil }
        do {
            _ = try await post(DevicesResponseV32.self, "/cgi-bin/devices",
                               ["action": "vpn", "mac": device.mac,
                                "ip": device.ip, "on": on], timeout: 150)
            await loadDevices()
            Haptics.success()
            return true
        } catch { fail("vpn_toggle", error); Haptics.error(); return false }
    }

    // MARK: - v6.11: правила OpenClash, списки GitHub и группы прокси
    //
    // CGI `/cgi-bin/openclash` (CONTRACT_AGH_611.md). Все POST-действия идут
    // через `_v424.write_gate("openclash")`: токен `X-AGH-Token` и `?token=`
    // подставляет общий `send()` → `AGHTokenStore`.
    //   • provider_update — мгновенное обновление списка GitHub без рестарта;
    //   • provider_add, rule_update/delete/add2/move, group_create — тест
    //     `clash_meta -t`, бэкап на SSD, перезапуск OpenClash (5–15 с),
    //     при ошибке — откат.

    /// Единый снимок: правила в боевом порядке + списки GitHub + цели.
    func loadAllClashRules() async {
        isLoadingAllClashRules = true
        defer { isLoadingAllClashRules = false }
        do {
            let res = try await get(ClashAllRulesResponse.self,
                                    "/cgi-bin/openclash?action=rules_all", timeout: 30)
            if res.ok == false {
                lastError = res.error ?? "правила не пришли"
                return
            }
            clashAllRules = res
            lastError = nil
        } catch { fail("rules_all", error) }
    }

    /// Предпросмотр содержимого списка из `/etc/openclash/rule_provider/`.
    func loadRuleProviderContent(name: String) async -> RuleProviderContent? {
        let enc = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        do {
            let res = try await get(RuleProviderContent.self,
                                    "/cgi-bin/openclash?action=provider_rules&name=\(enc)",
                                    timeout: 25)
            if res.ok == false {
                lastError = res.error ?? "список не пришёл"
                return res
            }
            lastError = nil
            return res
        } catch { fail("provider_rules", error); return nil }
    }

    /// Мгновенное обновление списка GitHub (`PUT /providers/rules/<name>`) —
    /// без перезапуска OpenClash. Сервер сам опрашивает mihomo до 25 с.
    @discardableResult
    func updateRuleProvider(name: String) async -> ClashRuleActionResult? {
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     ["action": "provider_update", "name": name],
                                     timeout: 45)
            if res.ok == false {
                lastError = res.failureText ?? "список не обновился"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            return res
        } catch { fail("provider_update", error); return nil }
    }

    /// Добавить список GitHub: скачивание, запись модуля AGHProviders.txt,
    /// `clash_meta -t`, бэкап на SSD и полный перезапуск OpenClash.
    @discardableResult
    func addRuleProvider(name: String, url: String,
                         interval: Int?) async -> ClashRuleActionResult? {
        var body: [String: Any] = ["action": "provider_add", "name": name, "url": url]
        if let interval { body["interval"] = interval }
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     body, timeout: 150)
            if res.ok == false {
                lastError = res.failureText ?? "список не добавился"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            return res
        } catch { fail("provider_add", error); return nil }
    }

    @discardableResult
    func updateClashRule(source: String, file: String, line: Int, newRule: String,
                         apply: Bool) async -> ClashRuleActionResult? {
        let body: [String: Any] = [
            "action": "rule_update", "source": source, "file": file,
            "line": line, "new_rule": newRule, "apply": apply,
        ]
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     body, timeout: 150)
            if res.ok == false {
                lastError = res.failureText ?? "правило не изменилось"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            return res
        } catch { fail("rule_update", error); return nil }
    }

    @discardableResult
    func deleteClashRule(source: String, file: String, line: Int,
                         apply: Bool) async -> ClashRuleActionResult? {
        let body: [String: Any] = [
            "action": "rule_delete", "source": source, "file": file,
            "line": line, "apply": apply,
        ]
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     body, timeout: 150)
            if res.ok == false {
                lastError = res.failureText ?? "правило не удалилось"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            return res
        } catch { fail("rule_delete", error); return nil }
    }

    /// Добавить правило в свои (`openclash_custom_rules.list`); `beforeLine`
    /// nil — наверх своих правил, иначе — перед правилом с этой строкой.
    @discardableResult
    func addClashRuleV2(rule: String, beforeLine: Int?,
                        apply: Bool) async -> ClashRuleActionResult? {
        var body: [String: Any] = ["action": "rule_add2", "rule": rule, "apply": apply]
        if let beforeLine { body["before_line"] = beforeLine }
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     body, timeout: 150)
            if res.ok == false {
                lastError = res.failureText ?? "правило не добавилось"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            return res
        } catch { fail("rule_add2", error); return nil }
    }

    /// Переставить правило `line` перед правилом `toLine` (активные строки
    /// одного файла; слоты строк сохраняются).
    @discardableResult
    func moveClashRule(source: String, file: String, line: Int, toLine: Int,
                       apply: Bool) async -> ClashRuleActionResult? {
        let body: [String: Any] = [
            "action": "rule_move", "source": source, "file": file,
            "line": line, "to_line": toLine, "apply": apply,
        ]
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     body, timeout: 150)
            if res.ok == false {
                lastError = res.failureText ?? "правило не переместилось"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            return res
        } catch { fail("rule_move", error); return nil }
    }

    /// Создать группу прокси (select | fallback | url-test) в AGHGroups.txt:
    /// `clash_meta -t`, бэкап на SSD, перезапуск OpenClash, проверка в `/proxies`.
    @discardableResult
    func createProxyGroup(name: String, type: String, members: [String],
                          url: String?, interval: Int?) async -> ClashRuleActionResult? {
        var body: [String: Any] = ["action": "group_create", "name": name,
                                   "type": type, "members": members]
        if let url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["url"] = url
        }
        if let interval { body["interval"] = interval }
        do {
            let res = try await post(ClashRuleActionResult.self, "/cgi-bin/openclash",
                                     body, timeout: 150)
            if res.ok == false {
                lastError = res.failureText ?? "группа не создалась"
                return res
            }
            lastError = nil
            await loadAllClashRules()
            await loadProxyGroups()
            return res
        } catch { fail("group_create", error); return nil }
    }
}

struct CablesOnlyResponse: Decodable {
    var ok: Bool?
    var ports: [CablePort]?
    var error: String?
}
