import SwiftUI
import WebKit
import Combine

@MainActor
final class RichMessageController: ObservableObject {
    @Published var text = ""
    @Published var html = ""
    @Published var ready = false
    @Published var error: String?
    weak var webView: WKWebView?
    func command(_ name: String, _ value: String = "") {
        guard ready, let data = try? JSONSerialization.data(withJSONObject: [name, value]), let arguments = String(data: data, encoding: .utf8) else { return }
        webView?.evaluateJavaScript("window.wrxs.command(...\(arguments))") { [weak self] _, error in
            if error != nil { self?.error = "Unable to apply formatting. Your draft is kept." }
        }
    }
    func flush(_ completion: @escaping (Bool) -> Void) {
        guard ready else { completion(false); return }
        webView?.evaluateJavaScript("window.wrxs.snapshot()") { [weak self] value, error in
            guard error == nil, let object = value as? [String: String], let html = object["html"], let text = object["text"] else { self?.error = "Unable to read the message. Keep this editor open and try again."; completion(false); return }
            self?.text = text; self?.html = html; completion(true)
        }
    }
}

struct NativeRichMessageEditor: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = RichMessageController()
    let originalBody: String
    let originalHTML: String
    let apply: (String, String) -> Void
    @State private var dirty = false
    @State private var linkOpen = false
    @State private var linkURL = ""
    @State private var linkLabel = ""
    @State private var discard = false
    @State private var applying = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        format("Bold", "bold", "bold")
                        format("Italic", "italic", "italic")
                        format("Underline", "underline", "underline")
                        format("Bullets", "list.bullet", "insertUnorderedList")
                        format("Numbered list", "list.number", "insertOrderedList")
                        Button { controller.command("remember"); linkOpen = true } label: { Image(systemName: "link") }.accessibilityLabel("Insert link")
                        format("Remove link", "link.badge.plus", "unlink")
                        format("Undo", "arrow.uturn.backward", "undo")
                        format("Redo", "arrow.uturn.forward", "redo")
                        Menu("Personalise") {
                            ForEach(["first_name", "last_name", "name", "company", "email"], id: \.self) { token in
                                Button(token) { controller.command("insertText", "{{\(token)}}"); dirty = true }
                            }
                        }
                    }.buttonStyle(.bordered).padding(10)
                }.disabled(!controller.ready || applying)
                if let error = controller.error { Text(error).font(.caption).foregroundStyle(.red).padding(8) }
                RichMessageSurface(controller: controller, plainText: originalBody, html: originalHTML) { dirty = true }
                Text("Apply updates this campaign draft. Save the campaign separately; this editor never sends a message.").font(.caption).foregroundStyle(.secondary).padding(10)
            }
            .navigationTitle("Message").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if dirty { discard = true } else { dismiss() } }.disabled(applying) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        applying = true
                        controller.flush { success in
                            applying = false
                            guard success else { return }
                            guard controller.text.count <= 20000, controller.html.count <= 40000 else { controller.error = "Keep the message under 20,000 text characters and 40,000 HTML characters."; return }
                            // Opening and closing a message without editing preserves the original markup byte for byte.
                            if dirty { apply(controller.text, controller.html) }
                            dismiss()
                        }
                    }.disabled(!controller.ready || applying)
                }
            }
            .alert("Insert link", isPresented: $linkOpen) {
                TextField("Link label (optional)", text: $linkLabel)
                TextField("https://…", text: $linkURL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Insert") {
                    let value = linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil else { controller.error = "Use a complete HTTPS link without a username or password."; return }
                    guard let data = try? JSONSerialization.data(withJSONObject: [linkLabel, value]), let encoded = String(data: data, encoding: .utf8) else { return }
                    controller.command("link", encoded); dirty = true; linkURL = ""; linkLabel = ""
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Discard message changes?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
            }
        }.interactiveDismissDisabled(dirty || applying)
    }
    private func format(_ label: String, _ symbol: String, _ command: String) -> some View {
        Button { controller.command(command); dirty = true } label: { Image(systemName: symbol) }.accessibilityLabel(label)
    }
}

private struct RichMessageSurface: UIViewRepresentable {
    @ObservedObject var controller: RichMessageController
    let plainText: String
    let html: String
    let changed: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "message")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false; view.backgroundColor = .systemBackground
        view.scrollView.keyboardDismissMode = .interactive
        view.accessibilityLabel = "Rich-text message body"
        controller.webView = view
        view.loadHTMLString(Self.document, baseURL: nil)
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "message")
        uiView.navigationDelegate = nil; uiView.stopLoading()
    }
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: RichMessageSurface
        init(_ parent: RichMessageSurface) { self.parent = parent }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let data = try? JSONSerialization.data(withJSONObject: [parent.html, parent.plainText]), let arguments = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("window.wrxs.initialise(...\(arguments))") { [weak self] _, error in
                self?.parent.controller.ready = error == nil
                if error != nil { self?.parent.controller.error = "Unable to open the message editor. The original message is unchanged." }
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.name == "message", let value = message.body as? [String: String], let text = value["text"], let html = value["html"] else { return }
            parent.controller.text = text; parent.controller.html = html; parent.changed()
        }
    }
    static let document = #"""
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'none'; img-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'">
    <style>:root{color-scheme:light dark}body{font:17px -apple-system,sans-serif;margin:0;padding:16px;line-height:1.5}#editor{min-height:65vh;outline:none;overflow-wrap:anywhere;white-space:pre-wrap}a{color:#5865db}p{margin:0 0 1em}ul,ol{padding-left:26px}</style></head>
    <body><div id="editor" contenteditable="true" role="textbox" aria-label="Message body" aria-multiline="true"></div><script>
    (()=>{'use strict';const editor=document.getElementById('editor');let saved=null;
    const allowed=new Set(['P','DIV','BR','STRONG','B','EM','I','U','A','UL','OL','LI','SPAN']);
    const blocked=new Set(['SCRIPT','STYLE','IFRAME','OBJECT','EMBED','SVG','MATH','IMG','VIDEO','AUDIO','FORM','INPUT','BUTTON','LINK','META','BASE']);
    function safeURL(value){try{const u=new URL(value);return u.protocol==='https:'&&!u.username&&!u.password?u.href:null}catch{return null}}
    function clean(source){const parsed=document.createElement('template');parsed.innerHTML=source;const output=document.createElement('div');
      function copy(node,parent){if(node.nodeType===3){parent.append(document.createTextNode(node.textContent));return}if(node.nodeType!==1||blocked.has(node.tagName))return;
        let target=parent;if(allowed.has(node.tagName)){target=document.createElement(node.tagName.toLowerCase());if(node.tagName==='A'){const url=safeURL(node.getAttribute('href')||'');if(url){target.setAttribute('href',url);target.setAttribute('target','_blank');target.setAttribute('rel','noopener noreferrer')}}parent.append(target)}for(const child of node.childNodes)copy(child,target)}
      for(const node of parsed.content.childNodes)copy(node,output);return output.innerHTML}
    function remember(){const s=window.getSelection();if(s&&s.rangeCount&&editor.contains(s.anchorNode))saved=s.getRangeAt(0).cloneRange()}
    function restore(){editor.focus();const s=window.getSelection();if(saved&&editor.contains(saved.commonAncestorContainer)){s.removeAllRanges();s.addRange(saved)}}
    function snapshot(){return {html:clean(editor.innerHTML),text:editor.innerText}}
    function publish(){remember();window.webkit.messageHandlers.message.postMessage(snapshot())}
    window.wrxs={initialise(html,text){if(html){editor.innerHTML=clean(html)}else{editor.textContent=text}return true},snapshot,
      command(name,value){if(name==='remember'){remember();return}restore();
        if(name==='link'){const [label,url]=JSON.parse(value);const safe=safeURL(url);if(!safe)return;const a=document.createElement('a');a.href=safe;a.target='_blank';a.rel='noopener noreferrer';a.textContent=label||window.getSelection().toString()||safe;document.execCommand('insertHTML',false,a.outerHTML)}
        else if(['bold','italic','underline','insertUnorderedList','insertOrderedList','unlink','undo','redo','insertText'].includes(name)){document.execCommand(name,false,value||null)}publish()}};
    document.addEventListener('selectionchange',remember);editor.addEventListener('input',publish);editor.addEventListener('click',e=>{if(e.target.closest('a'))e.preventDefault()});
    editor.addEventListener('paste',e=>{e.preventDefault();const html=e.clipboardData.getData('text/html');restore();if(html)document.execCommand('insertHTML',false,clean(html));else document.execCommand('insertText',false,e.clipboardData.getData('text/plain'));publish()});
    editor.addEventListener('drop',e=>e.preventDefault());
    })();</script></body></html>
    """#
}
