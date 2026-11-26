import SwiftUI

struct LoginView: View {
    @EnvironmentObject var client: AGHClient

    @State private var authMode: AuthMode = .glinet
    @State private var routerURL = "http://192.168.8.1"
    @State private var baseURL = "http://192.168.8.1:3000"
    @State private var username = "root"
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Режим подключения") {
                    Picker("Тип сервера", selection: $authMode) {
                        ForEach(AuthMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Section("Адреса") {
                    if authMode == .glinet {
                        TextField("Адрес роутера GL.iNet", text: $routerURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    TextField("Адрес AdGuard Home", text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Учётные данные (сохраняются в Keychain)") {
                    TextField("Логин", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Пароль от роутера / AGH", text: $password)
                }

                if let err = errorMessage {
                    Section {
                        Text(err)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            Spacer()
                            if isConnecting {
                                ProgressView().padding(.trailing, 6)
                            }
                            Text(isConnecting ? "Подключаюсь..." : "Войти и сохранить навсегда")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(isConnecting || password.isEmpty)
                }
            }
            .navigationTitle("AdGuard Home")
        }
    }

    private func connect() async {
        isConnecting = true
        errorMessage = nil
        let cfg = ServerConfig(
            baseURL: baseURL,
            routerURL: routerURL,
            username: username,
            password: password,
            authMode: authMode
        )
        do {
            try await client.saveAndConnect(cfg)
        } catch {
            errorMessage = error.localizedDescription
        }
        isConnecting = false
    }
}
