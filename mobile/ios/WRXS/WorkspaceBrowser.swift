import SwiftUI
import WebKit

struct DownloadedFile: Identifiable { let id = UUID(); let url: URL }

@MainActor
final class WorkspaceBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var loading = false
    @Published var canGoBack = false
    @Published var currentPath = ""
    @Published var error: String?
    @Published var download: DownloadedFile?
    let view: WKWebView
    private var requestedPath = "/inbox"
    private var downloadedURL: URL?
    private var urlObservation: NSKeyValueObservation?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        // Native navigation replaces only the web mobile tab bar. Desktop/web stays unchanged.
        let css = "if(location.hostname==='wrxs.cc'){let s=document.createElement('style');s.textContent='nav.fixed.bottom-0{display:none!important}';document.head.appendChild(s);}"
        config.userContentController.addUserScript(WKUserScript(source: css, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isInspectable = _isDebugAssertConfiguration()
        urlObservation = view.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.currentPath = self.view.url?.path ?? ""
                self.canGoBack = self.view.canGoBack
            }
        }
    }

    func open(_ path: String) {
        requestedPath = path
        guard let url = URL(string: "https://wrxs.cc" + path), view.url != url else { return }
        error = nil
        view.load(URLRequest(url: url))
    }
    func reload() {
        error = nil
        if view.url != nil { view.reload() } else { open(requestedPath) }
    }
    func goBack() { view.goBack() }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { loading = true; error = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading = false; canGoBack = view.canGoBack }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed(error) }
    private func failed(_ cause: any Error) {
        loading = false
        if (cause as NSError).code != NSURLErrorCancelled { error = "Check your internet connection and try again. Your local meetings remain available." }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.shouldPerformDownload { return .download }
        if ["tel", "sms", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            if navigationAction.navigationType == .linkActivated { await UIApplication.shared.open(url) }
            return .cancel
        }
        guard ["https", "about", "blob"].contains(url.scheme ?? "") else { return .cancel }
        // Keep WRXS login and redirects in one persistent cookie store. External user links open in Safari.
        if navigationAction.navigationType == .linkActivated, url.scheme == "https", url.host != "wrxs.cc" {
            await UIApplication.shared.open(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
        return nil
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return nil }
        let url = folder.appendingPathComponent(URL(fileURLWithPath: suggestedFilename).lastPathComponent)
        downloadedURL = url
        return url
    }
    func downloadDidFinish(_ download: WKDownload) {
        if let url = downloadedURL { self.download = DownloadedFile(url: url) }
        loading = false
    }
    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        self.error = "The download failed. Try again."; loading = false
    }
}

struct WorkspaceWebView: UIViewRepresentable {
    @ObservedObject var browser: WorkspaceBrowser
    func makeUIView(context: Context) -> WKWebView { browser.view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
