import SwiftUI
import WebKit
import UIKit

// MARK: - v6.8: обычный встроенный браузер (без претензий на антидетект)
//
// iOS разрешает только системный движок WebKit, поэтому подменить Canvas/WebGL/TLS
// нельзя — это честный встроенный браузер:
//  • WKWebsiteDataStore.nonPersistent() — cookies изолированы от Safari и не
//    переживают закрытие экрана; кнопка «Очистить cookies» сбрасывает всё сразу;
//  • вкладки (несколько URL одновременно) и история URL за сессию;
//  • переключатель User-Agent Mobile / Desktop (как «Версия для ПК» в Safari);
//  • удобно для сайтов вроде kichhoat24h.com, ссылки из «Лент» и «Ключей и CID».

@MainActor
final class V5BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    struct Tab: Identifiable {
        let id = UUID()
        var urlString: String = ""
        var title: String = "Новая вкладка"
        var back: [String] = []
        var forward: [String] = []
    }

    struct HistoryItem: Identifiable {
        let id = UUID()
        let url: String
        let title: String
        let date: Date
    }

    @Published var tabs: [Tab] = []
    @Published var activeID: UUID?
    @Published var address = ""
    @Published var pageTitle = ""
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var desktopUA = false
    @Published var history: [HistoryItem] = []
    @Published var errorText: String?
    @Published var lastVisited = ""

    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"

    let dataStore = WKWebsiteDataStore.nonPersistent()
    weak var webView: WKWebView?
    private var pendingURL: URL?
    private var programmaticTarget: String?
    private var progressObs: NSKeyValueObservation?

    var activeTab: Tab? { tabs.first { $0.id == activeID } }

    init(initialURL: URL? = nil) {
        super.init()
        let first = Tab()
        tabs = [first]
        activeID = first.id
        if let url = initialURL {
            let target = url.absoluteString
            tabs[0].urlString = target
            address = target
            pendingURL = url
        }
    }

    // MARK: - Жизненный цикл WebView

    func attach(_ wv: WKWebView) {
        webView = wv
        wv.customUserAgent = desktopUA ? Self.desktopUserAgent : nil
        progressObs = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            let value = view.estimatedProgress
            Task { @MainActor in self?.progress = value }
        }
        if let pending = pendingURL {
            pendingURL = nil
            loadInWebView(pending)
        } else if let url = Self.normalizedURL(address) {
            loadInWebView(url)
        }
    }

    // MARK: - Вкладки

    func ensureTab() {
        if tabs.isEmpty {
            let t = Tab()
            tabs = [t]
            activeID = t.id
        }
        if activeID == nil || !tabs.contains(where: { $0.id == activeID }) {
            activeID = tabs.first?.id
        }
    }

    func newTab() {
        let t = Tab()
        tabs.append(t)
        activeID = t.id
        address = ""
        pageTitle = "Новая вкладка"
        errorText = nil
        isLoading = false
        programmaticTarget = "about:blank"
        syncNavFlags()
        if let wv = webView {
            wv.load(URLRequest(url: URL(string: "about:blank")!))
        }
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = id == activeID
        tabs.remove(at: idx)
        guard wasActive else { return }
        let next = tabs[min(idx, tabs.count - 1)]
        activeID = next.id
        address = next.urlString
        pageTitle = next.title
        errorText = nil
        syncNavFlags()
        if let url = Self.normalizedURL(next.urlString) {
            loadInWebView(url)
        } else if let wv = webView {
            programmaticTarget = "about:blank"
            wv.load(URLRequest(url: URL(string: "about:blank")!))
        }
    }

    func selectTab(_ id: UUID) {
        guard let t = tabs.first(where: { $0.id == id }) else { return }
        activeID = id
        address = t.urlString
        pageTitle = t.title
        errorText = nil
        syncNavFlags()
        if let url = Self.normalizedURL(t.urlString) {
            loadInWebView(url)
        } else if let wv = webView {
            programmaticTarget = "about:blank"
            wv.load(URLRequest(url: URL(string: "about:blank")!))
        }
    }

    // MARK: - Навигация

    static func normalizedURL(_ raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s != "about:blank" else { return URL(string: "about:blank") }
        if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://")
            || s.lowercased().hasPrefix("about:") {
            return URL(string: s)
        }
        let looksLikeHost = !s.contains(" ") && (s.contains(".") || s.contains(":"))
        if looksLikeHost {
            return URL(string: "https://" + s)
        }
        let q = s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
        return URL(string: "https://duckduckgo.com/?q=\(q)")
    }

    func open(_ raw: String) {
        ensureTab()
        guard let url = Self.normalizedURL(raw) else { return }
        guard let idx = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        let target = url.absoluteString
        let old = tabs[idx].urlString
        if !old.isEmpty, old != target, target != "about:blank" {
            tabs[idx].back.append(old)
            tabs[idx].forward = []
        }
        loadInWebView(url)
        syncNavFlags()
    }

    private func loadInWebView(_ url: URL) {
        errorText = nil
        isLoading = true
        let str = url.absoluteString
        programmaticTarget = str
        if let idx = tabs.firstIndex(where: { $0.id == activeID }) {
            tabs[idx].urlString = str
        }
        address = str
        guard let wv = webView else {
            pendingURL = url
            return
        }
        wv.customUserAgent = desktopUA ? Self.desktopUserAgent : nil
        wv.load(URLRequest(url: url))
    }

    func goBack() {
        guard let idx = tabs.firstIndex(where: { $0.id == activeID }),
              let prev = tabs[idx].back.popLast() else { return }
        if !tabs[idx].urlString.isEmpty { tabs[idx].forward.append(tabs[idx].urlString) }
        if let url = URL(string: prev) {
            loadInWebView(url)
        }
        syncNavFlags()
    }

    func goForward() {
        guard let idx = tabs.firstIndex(where: { $0.id == activeID }),
              let next = tabs[idx].forward.popLast() else { return }
        if !tabs[idx].urlString.isEmpty { tabs[idx].back.append(tabs[idx].urlString) }
        if let url = URL(string: next) {
            loadInWebView(url)
        }
        syncNavFlags()
    }

    func reload() {
        let cur = activeTab?.urlString ?? ""
        guard !cur.isEmpty, cur != "about:blank", let url = URL(string: cur) else { return }
        loadInWebView(url)
    }

    func stop() {
        webView?.stopLoading()
        isLoading = false
    }

    func setDesktopUA(_ on: Bool) {
        guard desktopUA != on else { return }
        desktopUA = on
        webView?.customUserAgent = on ? Self.desktopUserAgent : nil
        reload()
    }

    /// Сброс cookies и данных сайтов изолированного хранилища.
    func clearCookies() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await dataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
        if let store = webView?.configuration.websiteDataStore, store !== dataStore {
            await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
        history = []
        errorText = nil
        reload()
    }

    private func syncNavFlags() {
        let t = activeTab
        canGoBack = !(t?.back.isEmpty ?? true)
        canGoForward = !(t?.forward.isEmpty ?? true)
    }

    private func setTitle(_ title: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        tabs[idx].title = title
        pageTitle = title
    }

    private func recordHistory(_ urlStr: String, title: String) {
        guard !urlStr.isEmpty, urlStr != "about:blank" else { return }
        if history.first?.url == urlStr { return }
        history.insert(HistoryItem(url: urlStr,
                                   title: title.isEmpty ? urlStr : title,
                                   date: Date()), at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        lastVisited = urlStr
    }

    private func acceptUserNavigation(to urlStr: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        let old = tabs[idx].urlString
        if !old.isEmpty, old != urlStr {
            tabs[idx].back.append(old)
            tabs[idx].forward = []
        }
        tabs[idx].urlString = urlStr
        address = urlStr
        syncNavFlags()
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        errorText = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard programmaticTarget == nil else { return }
        if let urlStr = webView.url?.absoluteString, !urlStr.isEmpty, urlStr != "about:blank" {
            acceptUserNavigation(to: urlStr)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        progress = 1
        let urlStr = webView.url?.absoluteString ?? ""
        let title = (webView.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let target = programmaticTarget {
            programmaticTarget = nil
            if urlStr != target, !urlStr.isEmpty, urlStr != "about:blank" {
                if let idx = tabs.firstIndex(where: { $0.id == activeID }) {
                    tabs[idx].urlString = urlStr
                }
                address = urlStr
            }
        }
        if !title.isEmpty { setTitle(title) }
        syncNavFlags()
        recordHistory(urlStr, title: title)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        programmaticTarget = nil
        if (error as NSError).code == NSURLErrorCancelled { return }
        errorText = friendly(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        programmaticTarget = nil
        if (error as NSError).code == NSURLErrorCancelled { return }
        errorText = friendly(error)
    }

    private func friendly(_ error: Error) -> String {
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            switch e.code {
            case NSURLErrorNotConnectedToInternet: return "Нет подключения к интернету"
            case NSURLErrorCannotFindHost: return "Сайт не найден"
            case NSURLErrorTimedOut: return "Сайт не ответил вовремя"
            case NSURLErrorServerCertificateUntrusted, NSURLErrorSecureConnectionFailed:
                return "Проблема с сертификатом сайта"
            default: break
            }
        }
        return NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
    }
}

// MARK: - WKWebView в SwiftUI

private struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var model: V5BrowserModel

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = model.dataStore
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = model
        wv.uiDelegate = model
        wv.allowsBackForwardNavigationGestures = false
        wv.isOpaque = true
        wv.backgroundColor = .systemBackground
        model.attach(wv)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let ua = model.desktopUA ? V5BrowserModel.desktopUserAgent : nil
        if uiView.customUserAgent != ua { uiView.customUserAgent = ua }
    }
}

// MARK: - Экран браузера

struct V5BrowserView: View {
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: V5BrowserModel

    @State private var showHistory = false
    @State private var confirmClear = false

    init(initialURL: URL? = nil) {
        _model = StateObject(wrappedValue: V5BrowserModel(initialURL: initialURL))
    }

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabsStrip
                addressBar
                if model.isLoading {
                    ProgressView(value: max(0.02, min(1, model.progress)))
                        .progressViewStyle(.linear)
                        .tint(accent)
                        .frame(height: 2)
                } else {
                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 0.5)
                }
                toolsRow
                ZStack(alignment: .top) {
                    BrowserWebView(model: model)
                    if let error = model.errorText, !error.isEmpty {
                        Text(error)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.red.opacity(0.9), in: Capsule())
                            .padding(.top, 10)
                    }
                }
            }
            .background(Color(.systemBackground))
            .navigationTitle("Браузер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .sheet(isPresented: $showHistory) {
                historySheet
                    .environmentObject(theme)
            }
            .confirmationDialog("Очистить cookies и данные сайтов?",
                                isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Очистить", role: .destructive) {
                    Haptics.warning()
                    Task { await model.clearCookies() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Изолированное хранилище браузера опустеет: все cookies, кэш и история этой сессии.")
            }
            .task { model.ensureTab() }
        }
    }

    // MARK: - Вкладки

    private var tabsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.tabs) { tab in
                    let active = tab.id == model.activeID
                    HStack(spacing: 4) {
                        Button {
                            Haptics.tap()
                            model.selectTab(tab.id)
                        } label: {
                            Text(tabTitle(tab))
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .lineLimit(1)
                                .frame(maxWidth: 130, alignment: .leading)
                                .foregroundStyle(active ? accent : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        if model.tabs.count > 1 {
                            Button {
                                Haptics.tap()
                                model.closeTab(tab.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .glassPill(tint: accent, active: active)
                }
                Button {
                    Haptics.tap()
                    model.newTab()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .glassPill(tint: accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Новая вкладка")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
    }

    private func tabTitle(_ tab: V5BrowserModel.Tab) -> String {
        let t = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t != "Новая вкладка" { return t }
        if let host = URL(string: tab.urlString)?.host, !host.isEmpty { return host }
        return "Новая вкладка"
    }

    // MARK: - Адресная строка

    private var addressBar: some View {
        HStack(spacing: 6) {
            Button {
                Haptics.tap()
                model.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 32)
                    .foregroundStyle(model.canGoBack ? accent : Color.secondary.opacity(0.45))
            }
            .buttonStyle(.plain)
            .disabled(!model.canGoBack)

            Button {
                Haptics.tap()
                model.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 32)
                    .foregroundStyle(model.canGoForward ? accent : Color.secondary.opacity(0.45))
            }
            .buttonStyle(.plain)
            .disabled(!model.canGoForward)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Адрес сайта или поиск", text: $model.address)
                    .font(.system(size: 12.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit {
                        model.open(model.address)
                    }
                if !model.address.isEmpty {
                    Button {
                        model.address = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            Button {
                Haptics.tap()
                if model.isLoading { model.stop() } else { model.reload() }
            } label: {
                Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 32)
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    // MARK: - UA, история, cookies

    private var toolsRow: some View {
        HStack(spacing: 6) {
            V5Chip(title: "Mobile", icon: "iphone", tint: accent, active: !model.desktopUA) {
                model.setDesktopUA(false)
            }
            V5Chip(title: "Desktop", icon: "desktopcomputer", tint: accent, active: model.desktopUA) {
                model.setDesktopUA(true)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                showHistory = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                    Text("История")
                        .font(.system(size: 10.5, weight: .semibold))
                    if !model.history.isEmpty {
                        Text("\(model.history.count)")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .opacity(0.75)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .glassPill(tint: .blue)
            }
            .buttonStyle(.plain)
            Button {
                Haptics.tap()
                confirmClear = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Cookies")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.red.opacity(0.85))
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .glassPill(tint: .red)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial)
    }

    private var historySheet: some View {
        NavigationStack {
            List {
                if model.history.isEmpty {
                    Text("История этой сессии пуста — открой любой сайт.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.history) { item in
                        Button {
                            Haptics.tap()
                            showHistory = false
                            model.open(item.url)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                Text(item.url)
                                    .font(.system(size: 10, design: .monospaced))
                                    .lineLimit(1)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("История URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { showHistory = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
