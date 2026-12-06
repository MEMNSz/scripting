// Scripting para macOS: ventana propia (WKWebView) que levanta server.py y lo apaga al salir.
// Equivalente a ventana/Program.cs de Windows. Se arma con macos/armar.sh.
import Cocoa
import WebKit

let port = 5170
let pageURL = URL(string: "http://127.0.0.1:\(port)/index.html")!

func portOpen() -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    if fd < 0 { return false }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = in_port_t(port).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let r = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    return r == 0
}

func bundledAppDir() -> URL? {
    guard let r = Bundle.main.resourceURL?.appendingPathComponent("app"),
          FileManager.default.fileExists(atPath: r.appendingPathComponent("server.py").path) else { return nil }
    return r
}

func findAppDir() -> URL? {
    if let b = bundledAppDir() { return b }
    var c = [Bundle.main.bundleURL.deletingLastPathComponent()]
    if let p = Bundle.main.object(forInfoDictionaryKey: "ScriptingDir") as? String { c.append(URL(fileURLWithPath: p)) }
    return c.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server.py").path) }
}

func findPython(_ dir: URL) -> String? {
    let c = [dir.appendingPathComponent(".venv/bin/python3").path, "/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
    return c.first { FileManager.default.isExecutableFile(atPath: $0) }
}

func alert(_ title: String, _ text: String) {
    let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
}

// Puente que imita window.chrome.webview (WebView2): la página lo detecta y activa el modo "glass",
// los botones propios de la ventana y la barra de pestañas como zona para arrastrar.
let bridgeJS = """
(function(){
  if (window.chrome && window.chrome.webview) return;
  const L = [];
  const post = m => window.webkit.messageHandlers.host.postMessage(String(m));
  window.chrome = window.chrome || {};
  window.chrome.webview = {
    postMessage: post,
    addEventListener: (t, f) => { if (t === "message") L.push(f); },
    removeEventListener: (t, f) => { const i = L.indexOf(f); if (i >= 0) L.splice(i, 1); }
  };
  window.__hostMsg = d => L.forEach(f => f({data: d}));
  const dragZone = e => { const r = e.target.closest && e.target.closest(".tabrow");
    return r && (e.target === r || e.target.closest(".status")); };
  addEventListener("mousedown", e => { if (e.button === 0 && e.detail === 1 && dragZone(e)) post("drag"); }, true);
  addEventListener("dblclick", e => { if (dragZone(e)) post("max"); }, true);
  // en macOS los botones son los nativos (semáforo, a la izquierda): se oculta winctl y se deja lugar en la barra
  const st = document.createElement("style");
  st.textContent = "#winctl{display:none!important}html.glass .tabrow{padding-left:80px!important;padding-right:14px!important}";
  document.documentElement.appendChild(st);
  document.documentElement.classList.add("glass");
})();
"""

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var web: WKWebView!
    var server: Process?
    var retried = false
    var titleObs: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        let cfg = WKWebViewConfiguration()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        cfg.userContentController.addUserScript(WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController.add(self, name: "host")
        web = WKWebView(frame: .zero, configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")      // fondo transparente: se ve el blur de macOS detrás
        web.underPageBackgroundColor = .clear
        web.navigationDelegate = self
        web.uiDelegate = self
        let size = NSSize(width: 1600, height: 950)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Scripting"
        window.isReleasedWhenClosed = false
        // sin barra de título: la barra de pestañas de la página hace de título (igual que en Windows)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // translúcida: blur nativo detrás de la página
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        window.contentView = blur
        web.frame = blur.bounds
        web.autoresizingMask = [.width, .height]
        blur.addSubview(web)
        titleObs = web.observe(\.title) { [weak self] w, _ in if let t = w.title, !t.isEmpty { self?.window.title = t } }
        NotificationCenter.default.addObserver(self, selector: #selector(sendState), name: NSWindow.didResizeNotification, object: window)
        for n in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didEndLiveResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(placeTrafficLights), name: n, object: window)
        }
        if let s = NSScreen.main?.visibleFrame { window.setFrame(NSRect(x: s.minX, y: s.minY, width: min(size.width, s.width), height: min(size.height, s.height)), display: false) }
        window.center()
        window.setFrameAutosaveName("ScriptingMain")
        window.makeKeyAndOrderFront(nil)
        placeTrafficLights()
        NSApp.activate(ignoringOtherApps: true)
        startServerAndLoad()
    }

    func startServerAndLoad() {
        if !portOpen() {
            guard let dir = findAppDir() else { return alert("No encuentro server.py", "Armá la app dentro de la carpeta de Scripting (macos/armar.sh).") }
            guard let py = findPython(dir) else { return alert("Falta Python 3", "Instalalo con: xcode-select --install") }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: py)
            p.arguments = ["server.py", "--no-window"]
            p.currentDirectoryURL = dir
            if bundledAppDir() != nil {   // .app autocontenida: datos del usuario fuera del paquete
                let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Scripting")
                try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
                var env = ProcessInfo.processInfo.environment
                env["SCRIPTING_BUNDLED"] = "1"; env["SCRIPTING_DATA"] = data.path
                p.environment = env
            }
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            do { try p.run(); server = p } catch { return alert("No pude iniciar el servidor", "\(error)") }
        }
        var tries = 0
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { t in
            tries += 1
            if portOpen() { t.invalidate(); self.web.load(URLRequest(url: pageURL)) }
            else if tries > 80 { t.invalidate(); alert("El servidor no arrancó", "Probá abrir Scripting.command desde la Terminal para ver el error.") }
        }
    }

    // ---- mensajes de la página (min / max / close / state / drag)
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        switch m.body as? String ?? "" {
        case "min": window.miniaturize(nil)
        case "max": window.zoom(nil)
        case "close": window.close()
        case "state": sendState()
        case "drag": if let e = NSApp.currentEvent { window.performDrag(with: e) }
        default: break
        }
    }
    // centra el semáforo en la barra de pestañas (42 px de alto)
    @objc func placeTrafficLights() {
        guard !window.styleMask.contains(.fullScreen), let bar = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
        let h: CGFloat = 42
        bar.setFrameSize(NSSize(width: bar.frame.width, height: h))
        bar.setFrameOrigin(NSPoint(x: 0, y: window.frame.height - h + 4.5))  // +4.5: sube el semáforo al centro de los íconos
    }
    @objc func sendState() {
        let maxed = window.isZoomed || window.styleMask.contains(.fullScreen)
        web.evaluateJavaScript("window.__hostMsg && window.__hostMsg('\(maxed ? "max" : "normal")')", completionHandler: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { if let s = server, s.isRunning { s.terminate() } }

    // ---- navegación
    func isLocal(_ u: URL) -> Bool { u.host == "127.0.0.1" || u.host == "localhost" }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if a.shouldPerformDownload { return decisionHandler(.download) }
        if a.navigationType == .linkActivated, let u = a.request.url, u.scheme?.hasPrefix("http") == true, !isLocal(u) {
            NSWorkspace.shared.open(u); return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let attach = ((r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().hasPrefix("attachment")
        decisionHandler(r.canShowMIMEType && !attach ? .allow : .download)
    }
    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        if !retried { retried = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.web.load(URLRequest(url: pageURL)) } }
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url, u.scheme?.hasPrefix("http") == true, !isLocal(u) { NSWorkspace.shared.open(u) }
        return nil
    }

    // ---- descargas (Guardar como…)
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let p = NSSavePanel()
        p.nameFieldStringValue = suggestedFilename
        p.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Guiones")
        p.begin { resp in completionHandler(resp == .OK ? p.url : nil) }
    }
    func downloadDidFinish(_ d: WKDownload) { }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { alert("No se pudo guardar el archivo", e.localizedDescription) }

    // ---- diálogos de JavaScript y selector de archivos
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = m; a.runModal(); completionHandler()
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = m; a.addButton(withTitle: "Aceptar"); a.addButton(withTitle: "Cancelar")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = p; a.addButton(withTitle: "Aceptar"); a.addButton(withTitle: "Cancelar")
        let t = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); t.stringValue = defaultText ?? ""
        a.accessoryView = t
        completionHandler(a.runModal() == .alertFirstButtonReturn ? t.stringValue : nil)
    }
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let o = NSOpenPanel(); o.allowsMultipleSelection = p.allowsMultipleSelection; o.canChooseDirectories = p.allowsDirectories
        o.begin { r in completionHandler(r == .OK ? o.urls : nil) }
    }

    // ---- menú (sin esto no andan Cmd+C/V/Z/Q/W)
    @objc func zoomIn() { web.pageZoom += 0.1 }
    @objc func zoomOut() { web.pageZoom = max(0.4, web.pageZoom - 0.1) }
    @objc func zoomReset() { web.pageZoom = 1 }
    @objc func reload() { web.reload() }

    func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(); main.addItem(top)
            let m = NSMenu(title: title); items.forEach { m.addItem($0) }; top.submenu = m
        }
        func item(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; i.target = target; return i
        }
        add("Scripting", [item("Ocultar Scripting", #selector(NSApplication.hide(_:)), "h"), .separator(), item("Salir de Scripting", #selector(NSApplication.terminate(_:)), "q")])
        add("Edición", [item("Deshacer", Selector(("undo:")), "z"), item("Rehacer", Selector(("redo:")), "z", [.command, .shift]), .separator(),
                        item("Cortar", #selector(NSText.cut(_:)), "x"), item("Copiar", #selector(NSText.copy(_:)), "c"),
                        item("Pegar", #selector(NSText.paste(_:)), "v"), item("Seleccionar todo", #selector(NSText.selectAll(_:)), "a")])
        add("Ver", [item("Recargar", #selector(reload), "r", target: self), .separator(),
                    item("Acercar", #selector(zoomIn), "+", target: self), item("Alejar", #selector(zoomOut), "-", target: self),
                    item("Tamaño real", #selector(zoomReset), "0", target: self)])
        add("Ventana", [item("Minimizar", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
                        item("Cerrar", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
