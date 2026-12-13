import Foundation

// MARK: - v4.2.4: сетевые методы новых CGI
//
// Все запросы идут через транспорт ToolsClient (`get`/`post`), поэтому они
// автоматически попадают на активный маршрут (дом ↔ Tailscale) и обрабатывают
// ошибки так же, как остальные экраны.

extension ToolsClient {

    // MARK: - «С улицы»: ссылки vless:// и мульти-UUID

    func loadVlessDevices() async {
        isLoadingVless = true
        defer { isLoadingVless = false }
        do {
            let res = try await get(VLESSGenResponse.self, "/cgi-bin/vless_gen", timeout: 25)
            vlessGen = res
            if res.ok == false {
                lastError = res.error ?? "роутер не отдал устройства"
            } else {
                lastError = nil
            }
        } catch { fail("vless_gen", error) }
    }

    /// Новый UUID с именем устройства («iPhone девушки»).
    /// v5.2.5: имя для журнала, имя ссылки в клиенте, транспорт и 7 разрешений.
    @discardableResult
    func addVlessDevice(name: String, linkName: String = "", transport: String = "xhttp",
                        preset: String = "friend", perms: VLESSPerms? = nil) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 1 else {
            lastError = "нужно имя для журнала"
            return false
        }
        let link = linkName.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["action": "add_device", "name": clean,
                                   "transport": transport, "preset": preset]
        if !link.isEmpty { body["link_name"] = link }
        if let perms { body["perms"] = perms.dict }
        vlessWorking = true
        defer { vlessWorking = false }
        do {
            let res = try await post(VLESSDeviceResult.self, "/cgi-bin/vless_gen",
                                     body, timeout: 70)
            if res.ok == false {
                lastError = res.error ?? "ссылка не создалась"
                Haptics.error()
                await loadVlessDevices()
                return false
            }
            message = "Ссылка «\(res.name ?? clean)» создана"
            Haptics.success()
            await loadVlessDevices()
            return true
        } catch { fail("vless_add", error); Haptics.error(); return false }
    }

    /// Переключить разрешения ссылки: роутер сразу пересобирает правила xray
    /// и перезапускает вход на пару секунд.
    @discardableResult
    func updateVlessDevice(_ device: VLESSDevice, perms: VLESSPerms,
                           name: String? = nil, linkName: String? = nil) async -> Bool {
        let newName = (name ?? device.name).trimmingCharacters(in: .whitespacesAndNewlines)
        let newLink = (linkName ?? device.linkName ?? device.name)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["action": "update_perms", "email": device.email,
                                   "perms": perms.dict]
        if !newName.isEmpty { body["name"] = newName }
        if !newLink.isEmpty { body["link_name"] = newLink }
        vlessWorking = true
        defer { vlessWorking = false }
        do {
            let res = try await post(VLESSDeviceResult.self, "/cgi-bin/vless_gen",
                                     body, timeout: 70)
            if res.ok == false {
                lastError = res.error ?? "разрешения не применились"
                Haptics.error()
                await loadVlessDevices()
                return false
            }
            message = "Разрешения «\(res.name ?? device.name)» сохранены"
            Haptics.success()
            await loadVlessDevices()
            return true
        } catch { fail("vless_perms", error); Haptics.error(); return false }
    }

    @discardableResult
    func deleteVlessDevice(_ device: VLESSDevice) async -> Bool {
        guard !device.isPrimary else {
            lastError = "основное устройство удалить нельзя"
            return false
        }
        vlessWorking = true
        defer { vlessWorking = false }
        do {
            let res = try await post(VLESSDeviceResult.self, "/cgi-bin/vless_gen",
                                     ["action": "delete_device", "email": device.email],
                                     timeout: 60)
            if res.ok == false {
                lastError = res.error ?? "не удалилось"
                Haptics.error()
                return false
            }
            message = "Устройство «\(device.name)» удалено"
            Haptics.success()
            await loadVlessDevices()
            return true
        } catch { fail("vless_del", error); Haptics.error(); return false }
    }

    // MARK: - Режим отъезда

    func loadTravel() async {
        isLoadingTravel = true
        defer { isLoadingTravel = false }
        do {
            let res = try await get(TravelStatus.self, "/cgi-bin/travel_mode", timeout: 30)
            travel = res
            if res.ok == false { lastError = res.error ?? "режим отъезда не ответил" }
        } catch { fail("travel_mode", error) }
    }

    private func travelAction(_ body: [String: Any], note: String,
                              timeout: TimeInterval = 30) async -> Bool {
        travelWorking = true
        defer { travelWorking = false }
        do {
            let res = try await post(TravelActionResult.self, "/cgi-bin/travel_mode",
                                     body, timeout: timeout)
            if res.ok == false {
                lastError = res.error ?? "не получилось"
                Haptics.error()
                await loadTravel()
                return false
            }
            message = note
            Haptics.success()
            await loadTravel()
            return true
        } catch { fail("travel_action", error); Haptics.error(); return false }
    }

    @discardableResult
    func setTravelMode(on: Bool) async -> Bool {
        await travelAction(["action": on ? "enable" : "disable"],
                           note: on ? "Режим отъезда включён" : "Режим отъезда выключен",
                           timeout: 40)
    }

    @discardableResult
    func allowTravelDevice(_ mac: String) async -> Bool {
        await travelAction(["action": "allow", "mac": mac], note: "Устройство разрешено")
    }

    @discardableResult
    func blockTravelDevice(_ mac: String) async -> Bool {
        await travelAction(["action": "block", "mac": mac], note: "Устройство на карантине")
    }

    @discardableResult
    func setPCVNC(on: Bool) async -> Bool {
        await travelAction(["action": "vnc", "on": on],
                           note: on ? "Экран ПК включён" : "Экран ПК погашен",
                           timeout: 70)
    }

    // MARK: - Авто-доктор и аптайм 24 ч

    func loadDoctor() async {
        isLoadingDoctor = true
        defer { isLoadingDoctor = false }
        do {
            let res = try await get(DoctorStatus.self, "/cgi-bin/proxy_doctor", timeout: 35)
            doctor = res
            if res.ok == false { lastError = res.error ?? "авто-доктор не ответил" }
        } catch { fail("proxy_doctor", error) }
    }

    @discardableResult
    func doctorCheckNow() async -> Bool {
        doctorWorking = true
        defer { doctorWorking = false }
        do {
            let res = try await post(DoctorStatus.self, "/cgi-bin/proxy_doctor",
                                     ["action": "check"], timeout: 35)
            if let groups = res.groups { doctor?.groups = groups }
            if let cf = res.cf { doctor?.cf = cf }
            doctor?.state = res.state
            Haptics.success()
            await loadDoctor()
            return true
        } catch { fail("doctor_check", error); Haptics.error(); return false }
    }

    @discardableResult
    func restartTunnel() async -> Bool {
        doctorWorking = true
        defer { doctorWorking = false }
        do {
            let res = try await post(DoctorStatus.self, "/cgi-bin/proxy_doctor",
                                     ["action": "restart_cf"], timeout: 70)
            let ok = res.ok ?? false
            message = ok ? "Туннель перезапущен" : "Туннель не поднялся"
            if ok { Haptics.success() } else { Haptics.error() }
            await loadDoctor()
            return ok
        } catch { fail("doctor_restart", error); Haptics.error(); return false }
    }

    // MARK: - История температуры, CPU, RAM и SSD

    func loadMetricsHistory() async {
        isLoadingMetrics = true
        defer { isLoadingMetrics = false }
        do {
            let res = try await get(MetricsHistory.self,
                                    "/cgi-bin/metrics_history?hours=24", timeout: 25)
            metrics = res
            if res.ok == false { lastError = res.error ?? "история не пришла" }
        } catch { fail("metrics_history", error) }
    }

    // MARK: - Живые логи

    func loadLogs(source: String? = nil, filter: String? = nil) async {
        if let source { logSource = source }
        isLoadingLogs = true
        defer { isLoadingLogs = false }
        var path = "/cgi-bin/logs?source=\(logSource)&lines=300"
        let needle = (filter ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty {
            let enc = needle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            path += "&filter=\(enc)"
        }
        do {
            let res = try await get(LogsResponse.self, path, timeout: 25)
            logs = res
            if res.ok == false { lastError = res.error ?? "логи не пришли" }
        } catch { fail("logs", error) }
    }

    // MARK: - Службы ПК

    func loadPCServices() async {
        isLoadingPCServices = true
        defer { isLoadingPCServices = false }
        do {
            let res = try await get(PCServices.self, "/cgi-bin/pc?action=services", timeout: 35)
            pcServices = res
            if res.ok == false { lastError = res.error ?? "службы ПК не ответили" }
        } catch { fail("pc_services", error) }
    }

    // MARK: - Маршрут домена в 1 тап

    func loadDomainTargets() async {
        isLoadingDomainTargets = true
        defer { isLoadingDomainTargets = false }
        do {
            let res = try await get(DomainTargetsResponse.self,
                                    "/cgi-bin/openclash?action=targets", timeout: 25)
            domainTargets = res
            if res.ok == false { lastError = res.error ?? "группы не пришли" }
        } catch { fail("route_targets", error) }
    }

    /// Отправить домен в группу (DIRECT / X-Twitter / YouTube / …).
    @discardableResult
    func routeDomain(_ domain: String, target: String) async -> Bool {
        let clean = domain.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard clean.contains("."), !target.isEmpty else {
            lastError = "нужен домен и группа"
            return false
        }
        routeWorking = true
        defer { routeWorking = false }
        do {
            let res = try await post(DomainRouteResult.self, "/cgi-bin/openclash",
                                     ["action": "domain_route", "domain": clean,
                                      "target": target], timeout: 60)
            if res.ok == false {
                lastError = res.error ?? "правило не применилось"
                Haptics.error()
                return false
            }
            message = "\(clean) → \(target)"
            Haptics.success()
            await loadDomainTargets()
            return true
        } catch { fail("domain_route", error); Haptics.error(); return false }
    }

    @discardableResult
    func removeDomainRoute(_ domain: String) async -> Bool {
        routeWorking = true
        defer { routeWorking = false }
        do {
            let res = try await post(DomainRouteResult.self, "/cgi-bin/openclash",
                                     ["action": "domain_route_del", "domain": domain],
                                     timeout: 60)
            if res.ok == false {
                lastError = res.error ?? "маршрут не убрался"
                Haptics.error()
                return false
            }
            message = "Маршрут \(domain) убран"
            Haptics.success()
            await loadDomainTargets()
            return true
        } catch { fail("domain_route_del", error); Haptics.error(); return false }
    }

    /// Куда сейчас идёт домен — из сохранённых маршрутов приложения.
    func savedRoute(for domain: String) -> DomainRouteEntry? {
        let clean = domain.lowercased()
        guard let routes = domainTargets?.routes else { return nil }
        if let exact = routes[clean] { return exact }
        // DOMAIN-SUFFIX: ищем самый длинный подходящий суффикс
        var best: (String, DomainRouteEntry)?
        for (suffix, entry) in routes {
            if clean == suffix || clean.hasSuffix("." + suffix) {
                if best == nil || suffix.count > best!.0.count { best = (suffix, entry) }
            }
        }
        return best?.1
    }
}
