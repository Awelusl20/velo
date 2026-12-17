import UIKit
import WebKit

typealias Message = [String: Any]

/// Carries messages between the web page and the native code.
/// While the app is in the background (phone locked) iOS freezes the page, but Bluetooth packets
/// still arrive here. They are kept with their timestamps and replayed when the page is back.
final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private weak var web: WKWebView?
    private let health = Health()
    private let store = RideStore()
    private var pageReady = false
    private var inBackground = false
    private var pending: [Message] = []
    private lazy var bluetooth: BikeLink = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fakeBike") { return FakeBike(emit: { [weak self] in self?.send($0) }) }
        #endif
        return Bluetooth(emit: { [weak self] in self?.send($0) })
    }()

    func attach(_ web: WKWebView) {
        self.web = web
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(foreground), name: UIApplication.willEnterForegroundNotification, object: nil)
        load()
    }

    private func load() {
        pageReady = false
        web?.load(URLRequest(url: URL(string: "velo://app/")!))
    }

    // MARK: native -> page

    private func send(_ event: Message) {
        var event = event
        event["ts"] = Date().timeIntervalSince1970 * 1000
        if inBackground || !pageReady { pending.append(event) } else { call("veloNative.event(e)", ["e": event]) }
    }

    private func call(_ js: String, _ arguments: Message) {
        web?.callAsyncJavaScript(js, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result { print("page call failed: \(js): \(error)") }
        }
    }

    @objc private func background() {
        guard !inBackground else { return }
        inBackground = true
        guard pageReady, let web else { return }
        var task = UIBackgroundTaskIdentifier.invalid
        let end = { if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid } }
        task = UIApplication.shared.beginBackgroundTask(expirationHandler: end)
        web.callAsyncJavaScript("await veloNative.suspend()", arguments: [:], in: nil, in: .page) { _ in end() }
    }

    @objc private func foreground() {
        inBackground = false
        guard pageReady else { return load() }
        let events = pending
        pending = []
        call("veloNative.resume(list)", ["list": events])
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false
        if !inBackground { load() }
    }

    /// The app's own page stays inside; web links (like the privacy policy) open in Safari.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, url.scheme != "velo", url.scheme != "about" else { return .allow }
        if url.scheme == "https" { await UIApplication.shared.open(url) }
        return .cancel
    }

    // MARK: page -> native

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? Message, let command = body["cmd"] as? String else { return }
        let id = body["id"] as? String ?? "", kind = body["kind"] as? String ?? "bike"
        switch command {
        case "ready":
            let events = pending
            pending = []
            pageReady = true
            call("veloNative.restore(info)", ["info": ["ids": store.ids(), "links": bluetooth.connected(), "pending": events] as Message])
        case "scan": bluetooth.scan(kind: kind)
        case "stopScan": bluetooth.stopScan()
        case "connect": bluetooth.connect(kind: kind, id: id)
        case "disconnect": bluetooth.disconnect(kind: kind)
        case "awake": UIApplication.shared.isIdleTimerDisabled = body["on"] as? Bool ?? false
        case "store": if let json = body["json"] as? String { store.write(id: id, json: json) }
        case "remove": store.remove(id: id)
        case "fetch":
            for ride in body["ids"] as? [String] ?? [] {
                if let json = store.read(id: ride) { send(["ev": "fetched", "json": json]) }
            }
        case "share": share(name: body["name"] as? String ?? "velo.txt", text: body["text"] as? String ?? "")
        case "health":
            Task { @MainActor in
                var result = await health.save(body)
                result["ev"] = "health"
                result["id"] = id
                send(result)
            }
        default: print("unknown command \(command)")
        }
    }

    private func share(name: String, text: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent((name as NSString).lastPathComponent)
        guard let web, (try? Data(text.utf8).write(to: file)) != nil else { return }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = web
        sheet.popoverPresentationController?.sourceRect = CGRect(x: web.bounds.midX, y: web.bounds.midY, width: 1, height: 1)
        var top = web.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(sheet, animated: true)
    }
}

/// A second copy of every ride, as files, because iOS may clear a web page's database when storage runs low.
/// These files are part of the phone's normal backup.
struct RideStore {
    private let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("rides")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private func file(_ id: String) -> URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return folder.appendingPathComponent(id + ".json")
    }

    func ids() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
    }

    func read(id: String) -> String? { file(id).flatMap { try? String(contentsOf: $0, encoding: .utf8) } }

    func write(id: String, json: String) {
        guard let url = file(id) else { return }
        do { try Data(json.utf8).write(to: url, options: .atomic) } catch { print("ride file not written: \(error)") }
    }

    func remove(id: String) { if let url = file(id) { try? FileManager.default.removeItem(at: url) } }
}
