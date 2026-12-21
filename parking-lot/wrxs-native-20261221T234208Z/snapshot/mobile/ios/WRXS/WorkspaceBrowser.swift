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
    private weak var account: AccountSession?
    private var requestedPath = "/inbox"
    private var downloadedURL: URL?
    private var urlObservation: NSKeyValueObservation?

    init(account: AccountSession, store: WKWebsiteDataStore) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        let bridge = WebAccountBridge(account: account)
        config.userContentController.add(bridge, name: "wrxsAccount")
        config.userContentController.addUserScript(WKUserScript(source: Self.sessionScript(account: account, workspaceID: nil), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: Self.navigationCSS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.account = account
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isInspectable = _isDebugAssertConfiguration()
        urlObservation = view.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.currentPath = self.view.url?.path ?? ""
                if self.view.url?.host == "wrxs.cc", self.currentPath == "/auth" {
                    await self.account?.signOut()
                }
                self.canGoBack = self.view.canGoBack
            }
        }
    }

    private static let navigationCSS = "if(location.hostname==='wrxs.cc'){let s=document.createElement('style');s.textContent='nav.fixed.bottom-0{display:none!important}';document.head.appendChild(s);}"
    private var workspaceID: String?
    private static func sessionScript(account: AccountSession, workspaceID: String?) -> String {
        let workspaceSeed: String
        if let workspaceID {
            let values = ["wrxs:\(account.userID):active-workspace", workspaceID]
            let literal = String(data: try! JSONSerialization.data(withJSONObject: values), encoding: .utf8)!
            workspaceSeed = "{ const values = \(literal); localStorage.setItem(values[0], values[1]); }"
        } else { workspaceSeed = "" }
        let sessionLiteral = String(data: try! JSONSerialization.data(withJSONObject: [account.session ?? "" ]), encoding: .utf8)!
        return """
        if (location.origin === 'https://wrxs.cc') {
            \(workspaceSeed)
            const key = '\(ServiceConfiguration.storageKey)';
            const originalSet = Storage.prototype.setItem;
            const originalRemove = Storage.prototype.removeItem;
            const report = value => window.webkit.messageHandlers.wrxsAccount.postMessage(value);
            if (!localStorage.getItem(key)) originalSet.call(localStorage, key, (\(sessionLiteral))[0]);
            Storage.prototype.setItem = function(k, v) {
                originalSet.call(this, k, v);
                if (this === localStorage && k === key) report(v);
            };
            Storage.prototype.removeItem = function(k) {
                originalRemove.call(this, k);
                if (this === localStorage && k === key) report('signed-out');
            };
            addEventListener('storage', event => {
                if (event.key === key) report(event.newValue || 'signed-out');
            });
        }
        """
    }

    func updateContext(account: AccountSession, workspaceID: String?) {
        let changedWorkspace = self.workspaceID != workspaceID
        self.workspaceID = workspaceID
        let controller = view.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: Self.sessionScript(account: account, workspaceID: workspaceID), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: Self.navigationCSS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        guard view.url?.host == "wrxs.cc", let session = account.session else { return }
        let literal = String(data: try! JSONSerialization.data(withJSONObject: [ServiceConfiguration.storageKey, session]), encoding: .utf8)!
        let update = """
        if(location.origin === 'https://wrxs.cc') {
            const [key, value] = \(literal);
            const oldValue = localStorage.getItem(key);
            if (oldValue !== value) {
                localStorage.setItem(key, value);
                dispatchEvent(new StorageEvent('storage', {key, oldValue, newValue: value, storageArea: localStorage}));
            }
        }
        """
        view.evaluateJavaScript(update) { [weak self] _, _ in
            if changedWorkspace { self?.view.reload() }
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
        if navigationAction.targetFrame?.isMainFrame == true,
           url.host == "wrxs.cc", url.path == "/auth" {
            // Expired sessions return to SwiftUI, never the web login card.
            loading = false
            Task { await account?.signOut() }
            return .cancel
        }
        if navigationAction.shouldPerformDownload { return .download }
        if ["tel", "sms", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            if navigationAction.navigationType == .linkActivated { await UIApplication.shared.open(url) }
            return .cancel
        }
        guard ["https", "about", "blob"].contains(url.scheme ?? "") else { return .cancel }
        // Transitional workspace surfaces share their isolated data store. External links open in Safari.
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

// Weak reference avoids a WebKit/controller ownership cycle.
@MainActor
private final class WebAccountBridge: NSObject, WKScriptMessageHandler {
    private weak var account: AccountSession?
    private let userID: String
    init(account: AccountSession) { self.account = account; self.userID = account.userID }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard account?.userID == userID, message.frameInfo.isMainFrame,
              message.frameInfo.securityOrigin.protocol == "https",
              message.frameInfo.securityOrigin.host == "wrxs.cc",
              let value = message.body as? String else { return }
        if value == "signed-out" { Task { await account?.signOut() } }
        else { account?.receiveWebSession(value) }
    }
}
