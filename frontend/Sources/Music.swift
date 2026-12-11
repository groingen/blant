import SwiftUI
import WebKit

@MainActor final class MusicBrowser: NSObject, ObservableObject, WKUIDelegate, WKNavigationDelegate {
    lazy var web: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.underPageBackgroundColor = .black
        return web
    }()
    @Published var opened = false
    @Published var expanded = false
    @Published var error: String?
    @Published var title = "Яндекс Музыка"
    @Published var artist = "Выберите музыку в своей библиотеке"
    @Published var playing = false
    private var poll: Timer?
    deinit { poll?.invalidate() }
    func refresh() {
        guard opened, web.url?.host?.contains("music.yandex") == true else { return }
        web.evaluateJavaScript("""
        (() => {const m=navigator.mediaSession?.metadata;const media=[...document.querySelectorAll('audio,video')];const state=navigator.mediaSession?.playbackState;return {title:m?.title||'', artist:m?.artist||'', playing:media.length?media.some(a=>!a.paused&&!a.ended):state==='none'?null:state==='playing'};})()
        """) { [weak self] value, _ in
            guard let self, let value = value as? [String: Any] else { return }
            if let title = value["title"] as? String, !title.isEmpty { self.title = title }
            if let artist = value["artist"] as? String, !artist.isEmpty { self.artist = artist }
            if let playing = value["playing"] as? Bool { self.playing = playing }
        }
    }
    func control(_ action: String) {
        guard opened else { connect(); return }
        // Click the official player's visible controls; no private playback API or token extraction.
        let terms = action == "next" ? ["следующ", "next"] : action == "previous" ? ["предыдущ", "previous"] : ["пауза", "pause", "воспроизвед", "play"]
        let json = String(data: try! JSONEncoder().encode(terms), encoding: .utf8)!
        web.evaluateJavaScript("""
        (() => {const words=\(json); const buttons=[...document.querySelectorAll('button')].reverse(); const b=buttons.find(b=>{const r=b.getBoundingClientRect(); const s=((b.getAttribute('aria-label')||'')+' '+(b.title||'')+' '+(b.getAttribute('data-test-id')||'')).toLowerCase();return !b.disabled&&r.width>0&&r.height>0&&words.some(w=>s.includes(w));});if(b){b.click();return true;}return false;})()
        """) { [weak self] value, _ in
            guard let self else { return }
            if value as? Bool != true { self.expanded = true; self.error = "Выберите трек в Яндекс Музыке. Если управление недоступно, используйте кнопки официального плеера." }
            else { self.error = nil; if action == "play" { self.playing.toggle() }; self.refresh() }
        }
    }
    func connect() {
        expanded.toggle()
        if !opened {
            opened = true
            web.load(URLRequest(url: URL(string: "https://music.yandex.ru/")!))
            poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { error = nil; refresh() }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }; return nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { self.error = error.localizedDescription }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if ["https", "http", "about"].contains(url.scheme ?? "") { decisionHandler(.allow) }
        else { decisionHandler(.cancel) }
    }
}
struct MusicPage: NSViewRepresentable {
    let browser: MusicBrowser
    func makeNSView(context: Context) -> WKWebView { browser.web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
struct MusicDock: View {
    @ObservedObject var browser: MusicBrowser
    @AppStorage("glassOpacity", store: UserDefaults(suiteName: WidgetSnapshot.group)) private var glassOpacity = 0.55
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "music.note").font(.system(size: 21)).foregroundStyle(Theme.green).frame(width: 42, height: 42).background(Theme.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text(browser.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(browser.artist).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                }.frame(maxWidth: 300, alignment: .leading)
                Spacer()
                Button { browser.control("previous") } label: { Image(systemName: "backward.end.fill").frame(width: 24) }.buttonStyle(SoftButton()).help("Предыдущий трек").accessibilityLabel("Предыдущий трек")
                Button { browser.control("play") } label: { Image(systemName: browser.playing ? "pause.fill" : "play.fill").frame(width: 28) }.buttonStyle(PrimaryButton()).help("Воспроизвести / пауза").accessibilityLabel("Воспроизвести / пауза")
                Button { browser.control("next") } label: { Image(systemName: "forward.end.fill").frame(width: 24) }.buttonStyle(SoftButton()).help("Следующий трек").accessibilityLabel("Следующий трек")
                Spacer()
                if browser.expanded {
                    Button { browser.web.goBack() } label: { Image(systemName: "chevron.left") }.buttonStyle(SoftButton()).help("Назад в музыке")
                    Button { browser.web.reload() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(SoftButton()).help("Обновить плеер")
                }
                Button { browser.connect() } label: { Label(LocalizedStringKey(browser.expanded ? "Свернуть" : "Яндекс Музыка"), systemImage: browser.expanded ? "chevron.down" : "arrow.up.left.and.arrow.down.right") }.buttonStyle(SoftButton())
            }.padding(.horizontal, 25).padding(.vertical, 12)
        }.briefingGlass().padding(.horizontal, 10).padding(.vertical, 3).overlay(alignment: .top) {
            if let error = browser.error, browser.expanded { Text(error).font(.caption).foregroundStyle(.primary).padding(8).background(.regularMaterial).offset(y: -46) }
        }
    }
}
