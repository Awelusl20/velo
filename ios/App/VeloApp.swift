import SwiftUI
import WebKit

@main
struct VeloApp: App {
    var body: some Scene {
        WindowGroup {
            ZStack {
                Color(uiColor: .plane).ignoresSafeArea()
                WebScreen().ignoresSafeArea(edges: [.bottom, .horizontal])
            }
        }
    }
}

extension UIColor {
    /// Same background as the web page (--plane), in light and dark.
    static let plane = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x0e / 255, green: 0x14 / 255, blue: 0x11 / 255, alpha: 1)
            : UIColor(red: 0xe9 / 255, green: 0xed / 255, blue: 0xe7 / 255, alpha: 1)
    }
}

struct WebScreen: UIViewRepresentable {
    func makeCoordinator() -> Bridge { Bridge() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(PageLoader(), forURLScheme: "velo")
        config.userContentController.add(context.coordinator, name: "velo")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .plane
        web.scrollView.backgroundColor = .plane
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.navigationDelegate = context.coordinator
        #if DEBUG
        if #available(iOS 16.4, *) { web.isInspectable = true }
        #endif
        context.coordinator.attach(web)
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Serves the bundled page from velo://app/, which gives it a stable origin for its database.
final class PageLoader: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.path == "/" || url.path == "/index.html",
              let file = Bundle.main.url(forResource: "index", withExtension: "html"),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
