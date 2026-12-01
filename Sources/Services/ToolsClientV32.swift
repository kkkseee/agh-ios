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
            let res = try await get(TailscaleInfo.self, "/cgi-bin/sysinfo?action=tailscale",
                                    timeout: 25)
            if res.ok == false {
                lastError = res.error ?? "Tailscale не ответил"
                tailscale = res
                return
            }
            tailscale = res
        } catch { fail("tailscale", error) }
    }

    var tailscaleAdminURL: URL? {
        URL(string: "https://login.tailscale.com/admin/machines")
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
}

struct CablesOnlyResponse: Decodable {
    var ok: Bool?
    var ports: [CablePort]?
    var error: String?
}
