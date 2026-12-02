import SwiftUI

struct NextDNSSettingsView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @State private var draftKey = ""
    @State private var testing = false
    @State private var result: String?
    @State private var resultIsError = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("API-ключ NextDNS", text: $draftKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                    Button {
                        applyKey()
                    } label: {
                        if testing {
                            HStack { ProgressView(); Text("Проверяю...") }
                        } else {
                            Label("Сохранить и загрузить профили", systemImage: "arrow.down.circle")
                        }
                    }
                    .disabled(testing || draftKey.trimmingCharacters(in: .whitespaces).isEmpty)

                    if let result = result {
                        Text(result)
                            .font(.footnote)
                            .foregroundStyle(resultIsError ? .red : .green)
                    }
                } header: {
                    Text("Подключение")
                } footer: {
                    Text("Ключ берётся на my.nextdns.io → Account → API. Он даёт полный доступ к профилям, поэтому хранится в Keychain и приходит только в заголовке X-Api-Key.")
                }

                Section {
                    if nextdns.profiles.isEmpty {
                        Text("Профили ещё не загружены")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(nextdns.profiles) { profile in
                            Button {
                                nextdns.selectedProfileID = profile.id
                                Task {
                                    await nextdns.reloadAll()
                                    result = "Профиль выбран: \(profile.displayName)"
                                    resultIsError = false
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.displayName)
                                            .foregroundStyle(.primary)
                                        Text("ID \(profile.id)\(profile.role.map { " · \($0)" } ?? "")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if profile.id == nextdns.selectedProfileID {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text("Профиль")
                } footer: {
                    Text("Список профилей всегда загружается через GET /profiles — если на аккаунте их несколько, можно переключаться здесь.")
                }

                Section {
                    HStack {
                        Text("Обновлено")
                        Spacer()
                        Text(nextdns.lastUpdated?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Запросов за период")
                        Spacer()
                        Text("\(nextdns.totalQueries)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Заблокировано")
                        Spacer()
                        Text("\(nextdns.blockedQueries) (\(String(format: "%.1f", nextdns.blockedPercent))%)")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Сейчас")
                }

                Section {
                    Text("Журнал запросов в NextDNS должен быть включён (Settings → Logs). Если он выключен, вкладка «Журнал» останется пустой, а статистика продолжит работать.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                NotificationsSettingsSection()

                Section {
                    NavigationLink {
                        ThemeSettingsView()
                    } label: {
                        Label("Оформление и цвета", systemImage: "paintbrush.fill")
                    }
                }
            }
            .miniPlayerInset()
            .navigationTitle("NextDNS")
            .onAppear {
                if draftKey.isEmpty {
                    draftKey = nextdns.apiKey
                }
            }
        }
    }

    private func applyKey() {
        let key = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        testing = true
        result = nil
        Task {
            nextdns.apiKey = key
            await nextdns.loadProfiles()
            testing = false
            if let err = nextdns.lastError {
                result = err
                resultIsError = true
            } else {
                result = "Ключ принят, профилей: \(nextdns.profiles.count)"
                resultIsError = false
            }
        }
    }
}
