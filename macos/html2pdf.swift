// Convierte un HTML a PDF con WebKit (el motor de Safari). Sin dependencias.
// Uso: html2pdf <entrada.html> <salida.pdf> [letter|a4]
import Cocoa
import WebKit

let args = CommandLine.arguments
guard args.count >= 3 else { FileHandle.standardError.write(Data("uso: html2pdf in.html out.pdf [letter|a4]\n".utf8)); exit(2) }
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
let paper = args.count > 3 ? args[3].lowercased() : "letter"
let size = paper == "a4" ? NSSize(width: 595.28, height: 841.89) : NSSize(width: 612, height: 792)

final class Job: NSObject, WKNavigationDelegate {
    let window: NSWindow
    let web: WKWebView
    override init() {
        web = WKWebView(frame: NSRect(origin: .zero, size: size))
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = web
        super.init()
        web.navigationDelegate = self
    }
    func start() { web.loadFileURL(input, allowingReadAccessTo: input.deletingLastPathComponent()) }
    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        // un respiro para que carguen fuentes e imágenes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.printIt() }
    }
    func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail("\(error)") }
    func printIt() {
        let info = NSPrintInfo()
        info.paperSize = size
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = output
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = NSRect(origin: .zero, size: size)
        op.runModal(for: window, delegate: self, didRun: #selector(done(_:success:contextInfo:)), contextInfo: nil)
    }
    @objc func done(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if success { exit(0) } else { fail("la impresión falló") }
    }
    func fail(_ m: String) { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)   // sin icono en el Dock
let job = Job()
job.start()
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { job.fail("tiempo agotado") }
app.run()
