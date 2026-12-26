import SwiftUI
import UIKit
import WebKit

private let kMuseURL = URL(string: "https://muse.ai")!
private let kBridgeName = "museTheme"

private let kSafariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

private let kThemeScript = #"""
(function(){
  if (window.__museThemeBridge) return;
  window.__museThemeBridge = true;
  let last = null, timer = null;
  function parseRGB(v){
    if(!v) return null;
    v = String(v).trim();
    let m = v.match(/rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)(?:[,\/]\s*([\d.]+))?\)/);
    if(m){
      if(m[4] !== undefined && parseFloat(m[4]) === 0) return null;
      return [m[1],m[2],m[3]].map(Number);
    }
    m = v.match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i);
    if(m){
      let h = m[1];
      if(h.length === 3) h = h.split('').map(c=>c+c).join('');
      return [0,2,4].map(i=>parseInt(h.slice(i,i+2),16));
    }
    return null;
  }
  function pick(){
    const meta = document.querySelector('meta[name="theme-color"]');
    const candidates = [
      meta && meta.getAttribute('content'),
      getComputedStyle(document.body || document.documentElement).backgroundColor,
      getComputedStyle(document.documentElement).backgroundColor
    ];
    for(const c of candidates){
      const rgb = parseRGB(c);
      if(rgb) return rgb;
    }
    return null;
  }
  function send(){
    timer = null;
    const rgb = pick();
    if(!rgb) return;
    const key = rgb.join(',');
    if(key === last) return;
    last = key;
    try{ window.webkit.messageHandlers.museTheme.postMessage({type:'theme', r:rgb[0], g:rgb[1], b:rgb[2]}); }catch(e){}
  }
  function schedule(){
    if(timer) return;
    timer = setTimeout(send, 120);
  }
  function start(){
    send();
    const head = document.head || document.documentElement;
    if(head){
      new MutationObserver(schedule).observe(head, {childList:true, subtree:true, attributes:true, attributeFilter:['content','style','class']});
    }
    new MutationObserver(schedule).observe(document.documentElement, {attributes:true, attributeFilter:['style','class']});
    setTimeout(send, 300);
    setTimeout(send, 1000);
  }
  if(document.readyState === 'loading'){
    document.addEventListener('DOMContentLoaded', start, {once:true});
  } else {
    start();
  }
})();
"""#

private let kFirstPaintScript = #"""
(function(){
  let sent = false;
  function done(){
    if(sent) return;
    sent = true;
    try{ window.webkit.messageHandlers.museTheme.postMessage({type:'firstPaint'}); }catch(e){}
  }
  function check(){
    const root = document.getElementById('root') || document.body;
    if(root && (root.childElementCount > 0 || (root.innerText || '').trim().length > 0)){
      done();
      return true;
    }
    return false;
  }
  function start(){
    if(check()) return;
    const target = document.body || document.documentElement;
    if(!target){ setTimeout(start, 50); return; }
    const obs = new MutationObserver(function(){
      if(check()) obs.disconnect();
    });
    obs.observe(target, {childList:true});
    setTimeout(function(){ obs.disconnect(); done(); }, 4000);
  }
  if(document.readyState === 'loading'){
    document.addEventListener('DOMContentLoaded', start, {once:true});
  } else {
    start();
  }
})();
"""#

private let kDarkPrePaintScript = """
(function(){
  if (!window.matchMedia || !window.matchMedia('(prefers-color-scheme: dark)').matches) return;
  var style = document.createElement('style');
  style.textContent = 'html,body{color-scheme:dark;background-color:#0c0e12;}';
  (document.head || document.documentElement).appendChild(style);
  document.documentElement.classList.add('dark');
  document.documentElement.setAttribute('data-theme','dark');
})();
"""

// The web bottom sheet needs a drag past halfway to dismiss, which feels
// heavy compared with native iOS sheets. A short downward swipe or flick
// starting on the sheet's handle area closes it instead.
private let kSheetSwipeScript = #"""
(function(){
  var startY = null, startT = 0, sheet = null, fired = false;
  function findSheet(target, y){
    var el = target;
    while (el && el !== document.body) {
      var r = el.getBoundingClientRect();
      var pos = getComputedStyle(el).position;
      if ((pos === 'fixed' || pos === 'absolute') &&
          r.height > window.innerHeight * 0.4 &&
          r.bottom > window.innerHeight - 80 &&
          y - r.top >= 0 && y - r.top < 70) {
        return el;
      }
      el = el.parentElement;
    }
    return null;
  }
  function closeSheet(){
    if (fired) return;
    fired = true;
    ['keydown','keyup'].forEach(function(type){
      document.dispatchEvent(new KeyboardEvent(type, {key:'Escape', code:'Escape', keyCode:27, bubbles:true}));
    });
    var overlay = document.querySelector('[data-radix-dialog-overlay],[data-vaul-overlay]');
    if (overlay) { overlay.click(); return; }
    var nodes = document.querySelectorAll('div');
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (sheet && (el === sheet || el.contains(sheet))) continue;
      var r = el.getBoundingClientRect();
      if (getComputedStyle(el).position === 'fixed' &&
          r.width >= window.innerWidth * 0.9 && r.height >= window.innerHeight * 0.9) {
        el.click();
        return;
      }
    }
  }
  document.addEventListener('touchstart', function(e){
    fired = false;
    sheet = null;
    startY = null;
    if (e.touches.length !== 1) return;
    var t = e.touches[0];
    sheet = findSheet(e.target, t.clientY);
    if (sheet) { startY = t.clientY; startT = Date.now(); }
  }, {passive:true, capture:true});
  document.addEventListener('touchmove', function(e){
    if (startY === null || !sheet || e.touches.length !== 1) return;
    var dy = e.touches[0].clientY - startY;
    if (dy > 10) e.preventDefault();
    if (dy > 56) closeSheet();
  }, {passive:false, capture:true});
  document.addEventListener('touchend', function(e){
    if (startY === null || !sheet) return;
    var t = e.changedTouches[0];
    var dy = t.clientY - startY;
    var dt = Math.max(1, Date.now() - startT);
    if (dy > 28 && dy / dt > 0.5) closeSheet();
    startY = null;
    sheet = null;
  }, {passive:true, capture:true});
})();
"""#

final class AppState: ObservableObject {
    @Published var isDark: Bool = UITraitCollection.current.userInterfaceStyle == .dark
    @Published var backgroundColor: UIColor = .systemBackground
}

@main
struct MuseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            MuseWebContainer(state: state)
                .ignoresSafeArea(.all, edges: .bottom)
                .background(Color(state.backgroundColor))
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private(set) static var sharedWebView: WKWebView?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                   diskCapacity: 128 * 1024 * 1024,
                                   diskPath: "muse-web-cache")
        Self.prewarm()
        return true
    }

    static func prewarm() {
        guard sharedWebView == nil else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = false
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        let userContent = WKUserContentController()
        userContent.addUserScript(WKUserScript(source: kDarkPrePaintScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        userContent.addUserScript(WKUserScript(source: kThemeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        userContent.addUserScript(WKUserScript(source: kFirstPaintScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        userContent.addUserScript(WKUserScript(source: kSheetSwipeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = userContent
        let webView = WKWebView(frame: UIScreen.main.bounds, configuration: config)
        webView.customUserAgent = kSafariUA
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.underPageBackgroundColor = UIColor(named: "LaunchBackground") ?? .systemBackground
        webView.load(URLRequest(url: kMuseURL, timeoutInterval: 30))
        sharedWebView = webView
    }
}

struct MuseWebContainer: UIViewControllerRepresentable {
    let state: AppState
    func makeUIViewController(context: Context) -> MuseWebViewController {
        MuseWebViewController(state: state)
    }
    func updateUIViewController(_ uiViewController: MuseWebViewController, context: Context) {}
}

final class MuseWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private let state: AppState
    private var webView: WKWebView!
    private var popupWebView: WKWebView?
    private var popupContainer: UIView?
    private var splashView: UIView?
    private var splashDismissed = false
    private let isFirstLaunch = !UserDefaults.standard.bool(forKey: "hasLaunchedBefore")
    private var progressView: UIProgressView!
    private var progressObservation: NSKeyValueObservation?
    private var percentLabel: UILabel?

    init(state: AppState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "LaunchBackground") ?? .systemBackground
        if AppDelegate.sharedWebView == nil { AppDelegate.prewarm() }
        webView = AppDelegate.sharedWebView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.configuration.userContentController.removeScriptMessageHandler(forName: kBridgeName)
        webView.configuration.userContentController.add(self, name: kBridgeName)
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        setupProgressView()
        setupSplashView()
        syncIconAppearance()
        // Drop the cached screenshot older builds used as a splash image.
        let oldSnapshot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("last-snapshot.png")
        try? FileManager.default.removeItem(at: oldSnapshot)
        DispatchQueue.main.asyncAfter(deadline: .now() + (isFirstLaunch ? 20 : 5)) { [weak self] in
            self?.dismissSplash()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncIconAppearance()
        }
        if webView.url == nil {
            webView.load(URLRequest(url: kMuseURL, timeoutInterval: 30))
        }
    }

    private func setupProgressView() {
        progressView = UIProgressView(progressViewStyle: .bar)
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        progressView.progressTintColor = .systemBlue
        progressView.alpha = 0
        view.addSubview(progressView)
        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            guard let self = self else { return }
            DispatchQueue.main.async {
                let progress = Float(webView.estimatedProgress)
                self.progressView.setProgress(progress, animated: true)
                self.progressView.alpha = progress > 0 && progress < 1 ? 1 : 0
                self.percentLabel?.text = "\(Int(progress * 100))%"
                if progress >= 0.35 { self.dismissSplash() }
            }
        }
    }

    private func setupSplashView() {
        let splash = UIView()
        splash.backgroundColor = UIColor(named: "LaunchBackground") ?? .systemBackground
        splash.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(splash)
        NSLayoutConstraint.activate([
            splash.topAnchor.constraint(equalTo: view.topAnchor),
            splash.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            splash.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splash.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        splash.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: splash.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: splash.centerYAnchor, constant: -30)
        ])
        let label = UILabel()
        label.text = isFirstLaunch
            ? "首次加载请稍等\nFirst launch, please wait\n初回読み込み中です。少々お待ちください\n첫 실행 로딩 중입니다. 잠시만 기다려 주세요"
            : "正在加载 Muse…"
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 14)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        splash.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: splash.centerXAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: splash.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: splash.trailingAnchor, constant: -24),
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12)
        ])
        let percent = UILabel()
        percent.text = "0%"
        percent.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        percent.textColor = .label
        percent.translatesAutoresizingMaskIntoConstraints = false
        splash.addSubview(percent)
        NSLayoutConstraint.activate([
            percent.centerXAnchor.constraint(equalTo: splash.centerXAnchor),
            percent.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 16)
        ])
        percentLabel = percent
        splashView = splash
        view.bringSubviewToFront(progressView)
    }

    private func dismissSplash() {
        guard !splashDismissed, let splash = splashView else { return }
        splashDismissed = true
        UserDefaults.standard.set(true, forKey: "hasLaunchedBefore")
        UIView.animate(withDuration: 0.25, animations: {
            splash.alpha = 0
        }) { _ in
            splash.removeFromSuperview()
            self.splashView = nil
        }
    }


    // MARK: - Dark / light app icon sync

    private func syncIconAppearance() {
        guard UIApplication.shared.supportsAlternateIcons,
              UIApplication.shared.applicationState == .active else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let target: String? = dark ? "AppIconDark" : nil
        guard UIApplication.shared.alternateIconName != target else { return }
        UIApplication.shared.setAlternateIconName(target) { error in
            if let error { NSLog("Alternate icon switch failed: %@", error.localizedDescription) }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.syncIconAppearance() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            syncIconAppearance()
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == kBridgeName, let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "firstPaint" {
            dismissSplash()
            return
        }
        guard type == "theme",
              let r = (body["r"] as? NSNumber)?.doubleValue,
              let g = (body["g"] as? NSNumber)?.doubleValue,
              let b = (body["b"] as? NSNumber)?.doubleValue else { return }
        let color = UIColor(red: CGFloat(r / 255), green: CGFloat(g / 255), blue: CGFloat(b / 255), alpha: 1)
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        let systemDark = self.traitCollection.userInterfaceStyle == .dark
        guard systemDark == (luminance < 128) else { return }
        DispatchQueue.main.async {
            self.view.backgroundColor = color
            self.state.backgroundColor = color
            self.state.isDark = systemDark
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if !["http", "https", "about", "blob", "data"].contains(scheme) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.dismissSplash() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        progressView.alpha = 0
        dismissSplash()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        progressView.alpha = 0
        dismissSplash()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        progressView.alpha = 0
        dismissSplash()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        closePopup()
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.customUserAgent = kSafariUA
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.allowsBackForwardNavigationGestures = true
        let container = UIView()
        container.backgroundColor = .systemBackground
        container.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: view.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        let bar = UIView()
        bar.backgroundColor = .secondarySystemBackground
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44)
        ])
        let closeButton = UIButton(type: .system)
        closeButton.setTitle("关闭", for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        closeButton.addTarget(self, action: #selector(closePopup), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
            closeButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor)
        ])
        popup.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(popup)
        NSLayoutConstraint.activate([
            popup.topAnchor.constraint(equalTo: bar.bottomAnchor),
            popup.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            popup.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            popup.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        popupWebView = popup
        popupContainer = container
        if let url = navigationAction.request.url {
            popup.load(URLRequest(url: url))
        }
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === popupWebView { closePopup() }
    }

    @objc private func closePopup() {
        popupWebView?.stopLoading()
        popupContainer?.removeFromSuperview()
        popupWebView = nil
        popupContainer = nil
    }

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }
}
