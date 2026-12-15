import Foundation

// MARK: - v5.3.4 (build 57): защита своих правил AdGuard Home от затирания
//
// `/control/filtering/set_rules` заменяет весь список `user_rules` целиком.
// Раньше приложение строило новый список из `filtering?.user_rules ?? []`:
// если «Фильтры и правила» открывали до первой загрузки (или AdGuard Home
// не ответил), на сервер уходил пустой массив `[]` и все свои правила
// стирались — и добавление домена, и удаление, и очистка временных разрешений
// (она живёт в живом цикле и срабатывала даже без открытого экрана).
//
// Теперь любая запись идёт только через `writeUserRules`:
//  1. прямо перед записью перечитывается `/control/filtering/status`;
//  2. если правила так и не получены — `set_rules` не отправляется вообще;
//  3. новый список строится на базе свежего серверного, поэтому правила,
//     добавленные с другого устройства или из другого окна, остаются.

extension AGHClient {

    /// Перечитать `user_rules` с сервера. `true` — правила в памяти свежие.
    /// Ставит `hasLoadedFiltering`: до первой удачной загрузки запись запрещена.
    @discardableResult
    func refreshFiltering(silent: Bool = false) async -> Bool {
        guard config != nil else {
            if !silent { rulesError = "Сервер не настроен" }
            return false
        }
        do {
            let data = try await request("/control/filtering/status")
            let decoded = try JSONDecoder().decode(FilteringStatus.self, from: data)
            self.filtering = decoded
            self.hasLoadedFiltering = true
            return true
        } catch {
            if !silent {
                rulesError = "Не удалось прочитать свои правила: \(NetworkErrorFilter.message(for: error))"
                lastError = NetworkErrorFilter.message(for: error)
            }
            return false
        }
    }

    /// Записать свои правила на сервер с защитой от затирания.
    ///
    /// `transform` получает список, который сейчас лежит на сервере, и
    /// возвращает новый. Возвращает `true`, если сервер принял запись или
    /// менять было нечего; `false` — `set_rules` не отправлялся (причина в
    /// `rulesError`).
    @discardableResult
    func writeUserRules(_ transform: ([String]) -> [String]) async -> Bool {
        // 1. Всегда читаем актуальный список прямо перед записью.
        let fresh = await refreshFiltering(silent: true)
        if !fresh, filtering == nil {
            // Ни одного успешного ответа за сессию и сейчас сервер молчит:
            // писать нельзя — иначе `[]` сотрёт все правила.
            rulesError = "Правила не изменены: AdGuard Home не отдал список правил. Проверьте связь с роутером и повторите."
            lastError = rulesError
            return false
        }
        guard hasLoadedFiltering, let current = filtering?.user_rules else {
            rulesError = "Правила не изменены: список правил ещё не загружен."
            lastError = rulesError
            return false
        }

        // 2. Новый список — на базе серверного, а не локальной копии.
        let next = transform(current)
        guard next != current else {
            rulesError = nil
            return true
        }

        do {
            _ = try await request("/control/filtering/set_rules", method: "POST",
                                  body: ["rules": next])
            rulesError = nil
            // Держим память в синхроне с сервером, не дожидаясь полного refreshAll.
            await refreshFiltering(silent: true)
            return true
        } catch {
            rulesError = "Правила не изменены: \(NetworkErrorFilter.message(for: error))"
            lastError = rulesError
            return false
        }
    }
}
