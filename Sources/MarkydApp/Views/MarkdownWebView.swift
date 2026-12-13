import AppKit
import MarkydCore
import os
import SwiftUI
@preconcurrency import WebKit

public enum WebLinkKind: String, Sendable {
    case external
    case localDocument
    case wikilink
}

/// Shared WebKit resources across all Markyd tabs and windows to keep memory footprint lean.
/// Note: On macOS 12+ (including macOS 26), WebKit automatically uses a single shared
/// process pool across WKWebViews, so sharing `nonPersistent()` dataStore + `schemeHandler`
/// avoids deprecated `WKProcessPool` usage while maintaining lean shared memory.
@MainActor
public final class WebEnvironment {
    public let dataStore: WKWebsiteDataStore
    public let schemeHandler: LocalAssetSchemeHandler

    public init(webBundleURL: URL? = Bundle.main.resourceURL?.appendingPathComponent("WebBundle")) {
        self.dataStore = WKWebsiteDataStore.nonPersistent()
        self.schemeHandler = LocalAssetSchemeHandler(webBundleURL: webBundleURL)
    }

    public func makeWebViewConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.setURLSchemeHandler(schemeHandler, forURLScheme: LocalAssetSchemeHandler.appScheme)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: LocalAssetSchemeHandler.localScheme)
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        return config
    }
}

/// Per-tab WebKit bridge controller managing a transparent WKWebView and `window.MarkydBridge` calls.
@MainActor
public final class WebDocumentController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private static let logger = Logger(subsystem: "com.bitwarehouse.markyd", category: "WebView")

    private struct PendingRender {
        let document: LoadedDocument
        let options: RenderOptions
        let resolvedAppearance: String
        let preserveScroll: Bool
    }

    private struct RenderPayload: Encodable {
        let docToken: String
        let content: String
        let kind: String
        let themeId: String
        let resolvedAppearance: String
        let glassOpacity: Double
        let fontScale: Double
        let allowRemoteImages: Bool
        let enableMath: Bool
        let enableCallouts: Bool
        let enableFrontmatterCard: Bool
        let preserveScroll: Bool
    }

    private struct ThemePayload: Encodable {
        let themeId: String
        let resolvedAppearance: String
        let glassOpacity: Double
        let fontScale: Double
    }

    public let webView: WKWebView

    public var onTOCUpdated: (([TOCItem]) -> Void)?
    public var onActiveHeadingChanged: ((String?) -> Void)?
    public var onOpenLink: ((_ href: String, _ kind: WebLinkKind, _ newTab: Bool) -> Void)?
    public var onFindResults: ((_ activeIndex: Int, _ totalCount: Int) -> Void)?
    public var onRenderError: ((String) -> Void)?
    public var onOpenFind: (() -> Void)?
    public var onDidDispatchRender: (() -> Void)?

    private var isReady = false
    private var pendingRender: PendingRender?
    private weak var userContentController: WKUserContentController?

    public init(environment: WebEnvironment) {
        let config = environment.makeWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false

        self.webView = webView
        self.userContentController = config.userContentController
        super.init()

        config.userContentController.add(WeakScriptMessageHandler(delegate: self), name: "markyd")
        webView.navigationDelegate = self

        if let initialURL = URL(string: "\(LocalAssetSchemeHandler.appScheme)://bundle/index.html") {
            webView.load(URLRequest(url: initialURL))
        }
    }

    public func teardown() {
        userContentController?.removeScriptMessageHandler(forName: "markyd")
        webView.navigationDelegate = nil
    }

    // MARK: - Outbound Bridge Calls

    public func render(
        document: LoadedDocument,
        options: RenderOptions,
        resolvedAppearance: String,
        preserveScroll: Bool
    ) {
        let request = PendingRender(
            document: document,
            options: options,
            resolvedAppearance: resolvedAppearance,
            preserveScroll: preserveScroll
        )

        guard isReady else {
            pendingRender = request
            return
        }

        pendingRender = nil
        dispatchRender(request)
    }

    public func applyTheme(options: RenderOptions, resolvedAppearance: String) {
        guard isReady else {
            if let existing = pendingRender {
                pendingRender = PendingRender(
                    document: existing.document,
                    options: options,
                    resolvedAppearance: resolvedAppearance,
                    preserveScroll: existing.preserveScroll
                )
            }
            return
        }

        let payload = ThemePayload(
            themeId: options.themeId,
            resolvedAppearance: resolvedAppearance,
            glassOpacity: options.glassIntensity.cssOpacity,
            fontScale: options.fontScale
        )
        evaluateBridgeCall(function: "applyTheme", encodableArgument: payload)
    }

    public func scrollToHeading(id: String) {
        guard isReady, let encodedID = encodeJSONString(id) else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.scrollToHeading(\(encodedID))); true;", completionHandler: nil)
    }

    public func findInPage(query: String, forward: Bool) {
        guard isReady, let encodedQuery = encodeJSONString(query) else { return }
        let forwardLiteral = forward ? "true" : "false"
        webView.evaluateJavaScript(
            "void(window.MarkydBridge?.findInPage(\(encodedQuery), \(forwardLiteral))); true;",
            completionHandler: nil
        )
    }

    public func clearFind() {
        guard isReady else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.clearFind()); true;", completionHandler: nil)
    }

    public func scrollBy(dx: Double, dy: Double) {
        guard isReady else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.scrollBy(\(dx), \(dy))); true;", completionHandler: nil)
    }

    public func scrollPages(_ pages: Double) {
        guard isReady else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.scrollPages(\(pages))); true;", completionHandler: nil)
    }

    public func scrollToEdge(_ edge: String) {
        guard isReady, let encodedEdge = encodeJSONString(edge) else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.scrollToEdge(\(encodedEdge))); true;", completionHandler: nil)
    }

    public func jumpHeading(delta: Int) {
        guard isReady else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.jumpHeading(\(delta))); true;", completionHandler: nil)
    }

    public func focusIfPossible() {
        guard let window = webView.window, window.isKeyWindow else { return }
        if window.firstResponder !== webView {
            window.makeFirstResponder(webView)
        }
    }

    // MARK: - Private JS Dispatch

    private func dispatchRender(_ request: PendingRender) {
        let payload = RenderPayload(
            docToken: request.document.token,
            content: request.document.content,
            kind: request.document.effectiveKind.rawValue,
            themeId: request.options.themeId,
            resolvedAppearance: request.resolvedAppearance,
            glassOpacity: request.options.glassIntensity.cssOpacity,
            fontScale: request.options.fontScale,
            allowRemoteImages: request.options.allowRemoteImages,
            enableMath: request.options.enableMath,
            enableCallouts: request.options.enableCallouts,
            enableFrontmatterCard: request.options.enableFrontmatterCard,
            preserveScroll: request.preserveScroll
        )
        evaluateBridgeCall(function: "renderDocument", encodableArgument: payload)
    }

    private func evaluateBridgeCall<T: Encodable>(function: String, encodableArgument: T) {
        guard let data = try? JSONEncoder().encode(encodableArgument),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        // Return primitive `true` because async JS bridge methods return a Promise,
        // which WKWebView.evaluateJavaScript rejects as an unsupported return type.
        let script = "void(window.MarkydBridge?.\(function)(\(json))); true;"
        webView.evaluateJavaScript(script) { [weak self] _, error in
            if let error {
                Task { @MainActor in
                    self?.logWebViewError("evaluateJavaScript(\(function)) failed: \(error.localizedDescription)")
                    self?.onRenderError?(error.localizedDescription)
                }
            } else if function == "renderDocument" {
                Task { @MainActor in
                    self?.onDidDispatchRender?()
                }
            }
        }
    }

    private func logWebViewError(_ message: String) {
        Self.logger.error("\(message, privacy: .public)")

        let env = ProcessInfo.processInfo.environment
        #if DEBUG
        let writeStderr = true
        #else
        let writeStderr = env["MARKYD_DEBUG_LOG"] == "1"
        #endif

        let line = "[MarkydWebView] \(message)\n"
        if writeStderr, let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }

        if let logPath = env["MARKYD_LOG_FILE"], !logPath.isEmpty,
           let data = line.data(using: .utf8) {
            let logURL = URL(fileURLWithPath: logPath)
            if FileManager.default.fileExists(atPath: logURL.path) {
                if let handle = try? FileHandle(forWritingTo: logURL) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: logURL, options: .atomic)
            }
        }
    }

    private func encodeJSONString(_ value: String) -> String? {
        guard let data = try? JSONEncoder().encode(value),
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }

    // MARK: - WKScriptMessageHandler

    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "markyd",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }

        switch type {
        case "ready":
            isReady = true
            if let pending = pendingRender {
                pendingRender = nil
                dispatchRender(pending)
            }

        case "tocUpdated":
            let rawItems = body["items"] as? [[String: Any]] ?? []
            let items: [TOCItem] = rawItems.compactMap { dict in
                guard let id = dict["id"] as? String,
                      let level = dict["level"] as? Int,
                      let title = dict["title"] as? String else {
                    return nil
                }
                let sourceLine = dict["sourceLine"] as? Int ?? 0
                return TOCItem(id: id, level: level, title: title, sourceLine: sourceLine)
            }
            onTOCUpdated?(items)

        case "activeHeadingChanged":
            let headingID = body["id"] as? String
            onActiveHeadingChanged?(headingID)

        case "openLink":
            guard let href = body["href"] as? String else { return }
            let rawKind = body["kind"] as? String ?? "external"
            let kind = WebLinkKind(rawValue: rawKind) ?? .external
            let newTab = body["newTab"] as? Bool ?? false
            onOpenLink?(href, kind, newTab)

        case "findResults":
            let activeIndex = body["activeIndex"] as? Int ?? 0
            let totalCount = body["totalCount"] as? Int ?? 0
            onFindResults?(activeIndex, totalCount)

        case "renderError":
            let errMessage = body["message"] as? String ?? "Unknown rendering error"
            logWebViewError("renderError: \(errMessage)")
            onRenderError?(errMessage)

        case "consoleError":
            let errMessage = body["message"] as? String ?? "Unknown console error"
            logWebViewError("consoleError: \(errMessage)")

        case "openFind":
            onOpenFind?()

        default:
            break
        }
    }

    // MARK: - WKNavigationDelegate

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == LocalAssetSchemeHandler.appScheme {
            decisionHandler(.allow)
            return
        }

        if scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.cancel)
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - SwiftUI Wrapper

/// Hosts the active tab's `WKWebView` inside a transparent container NSView so
/// switching tabs preserves scroll position, Mermaid pan/zoom, and WebKit state.
@MainActor
public struct MarkdownWebView: NSViewRepresentable {
    public let controller: WebDocumentController

    public init(controller: WebDocumentController) {
        self.controller = controller
    }

    public func makeNSView(context: Context) -> WebContainerNSView {
        let container = WebContainerNSView()
        container.attach(webView: controller.webView)
        return container
    }

    public func updateNSView(_ nsView: WebContainerNSView, context: Context) {
        nsView.attach(webView: controller.webView)
    }
}

@MainActor
public final class WebContainerNSView: NSView {
    private weak var currentWebView: WKWebView?

    public override var isOpaque: Bool { false }

    public func attach(webView: WKWebView) {
        guard currentWebView !== webView else { return }
        currentWebView?.removeFromSuperview()
        currentWebView = webView

        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}
