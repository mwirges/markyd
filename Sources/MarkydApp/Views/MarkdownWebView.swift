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

public struct WebExportPayload: Sendable {
    public let html: String
    public let plainText: String
    public let svgs: [String]
}

/// `WKWebView` subclass injecting "Reveal in Finder" into the document context menu.
@MainActor
public final class MarkydWKWebView: WKWebView {
    public var canRevealInFinder: (() -> Bool)?
    public var onRevealInFinder: (() -> Void)?

    public override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard canRevealInFinder?() == true else { return }
        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        let item = NSMenuItem(
            title: "Reveal in Finder",
            action: #selector(handleRevealInFinder(_:)),
            keyEquivalent: ""
        )
        item.target = self
        menu.addItem(item)
    }

    @objc private func handleRevealInFinder(_ sender: Any?) {
        onRevealInFinder?()
    }
}

/// Per-tab WebKit bridge controller managing a transparent WKWebView and `window.MarkydBridge` calls.
@MainActor
public final class WebDocumentController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private static let logger = Logger(subsystem: "com.bitwarehouse.markyd", category: "WebView")

    private struct AnnotationPayload: Encodable {
        let id: String
        let sourceLine: Int
        let selectedText: String
        let note: String
    }

    private struct PendingRender {
        let document: LoadedDocument
        let options: RenderOptions
        let resolvedAppearance: String
        let preserveScroll: Bool
        let initialFragment: String?
        let initialScrollLine: Int?
        let initialScrollY: Double?
        let presentationMode: Bool
        let annotations: [AnnotationAnchor]
    }

    private struct RenderPayload: Encodable {
        let docToken: String
        let content: String
        let kind: String
        let themeId: String
        let resolvedAppearance: String
        let glassOpacity: Double
        let fontScale: Double
        let bodyFontStack: String
        let codeFontStack: String
        let contentMaxWidth: String
        let lineHeight: Double
        let customCSS: String?
        let presentationMode: Bool
        let annotations: [AnnotationPayload]
        let allowRemoteImages: Bool
        let enableMath: Bool
        let enableCallouts: Bool
        let enableFrontmatterCard: Bool
        let preserveScroll: Bool
        let initialFragment: String?
        let initialScrollLine: Int?
        let initialScrollY: Double?
    }

    private struct ThemePayload: Encodable {
        let themeId: String
        let resolvedAppearance: String
        let glassOpacity: Double
        let fontScale: Double
        let bodyFontStack: String
        let codeFontStack: String
        let contentMaxWidth: String
        let lineHeight: Double
        let customCSS: String?
    }

    public let webView: WKWebView
    private let markydWebView: MarkydWKWebView

    public var onTOCUpdated: (([TOCItem]) -> Void)?
    public var onActiveHeadingChanged: ((String?) -> Void)?
    public var onOpenLink: ((_ href: String, _ kind: WebLinkKind, _ newTab: Bool) -> Void)?
    public var onFindResults: ((_ activeIndex: Int, _ totalCount: Int) -> Void)?
    public var onRenderError: ((String) -> Void)?
    public var onOpenFind: (() -> Void)?
    public var onDidDispatchRender: (() -> Void)?
    public var onCreateAnnotation: ((_ sourceLine: Int, _ selectedText: String) -> Void)?
    public var onAnnotationSelected: ((UUID) -> Void)?
    public var onScrollPositionChanged: ((Double) -> Void)?
    public var canRevealInFinder: (() -> Bool)? {
        get { markydWebView.canRevealInFinder }
        set { markydWebView.canRevealInFinder = newValue }
    }
    public var onRevealInFinder: (() -> Void)? {
        get { markydWebView.onRevealInFinder }
        set { markydWebView.onRevealInFinder = newValue }
    }

    private var isReady = false
    private var pendingRender: PendingRender?
    private weak var userContentController: WKUserContentController?
    private var exportContinuations: [String: CheckedContinuation<WebExportPayload?, Never>] = [:]

    public init(environment: WebEnvironment) {
        let config = environment.makeWebViewConfiguration()
        let webView = MarkydWKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false

        self.markydWebView = webView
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
        for (_, continuation) in exportContinuations {
            continuation.resume(returning: nil)
        }
        exportContinuations.removeAll()
        markydWebView.canRevealInFinder = nil
        markydWebView.onRevealInFinder = nil
        userContentController?.removeScriptMessageHandler(forName: "markyd")
        webView.navigationDelegate = nil
    }

    // MARK: - Outbound Bridge Calls

    public func render(
        document: LoadedDocument,
        options: RenderOptions,
        resolvedAppearance: String,
        preserveScroll: Bool,
        initialFragment: String? = nil,
        initialScrollLine: Int? = nil,
        initialScrollY: Double? = nil,
        presentationMode: Bool = false,
        annotations: [AnnotationAnchor] = []
    ) {
        let request = PendingRender(
            document: document,
            options: options,
            resolvedAppearance: resolvedAppearance,
            preserveScroll: preserveScroll,
            initialFragment: initialFragment,
            initialScrollLine: initialScrollLine,
            initialScrollY: initialScrollY,
            presentationMode: presentationMode,
            annotations: annotations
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
                    preserveScroll: existing.preserveScroll,
                    initialFragment: existing.initialFragment,
                    initialScrollLine: existing.initialScrollLine,
                    initialScrollY: existing.initialScrollY,
                    presentationMode: existing.presentationMode,
                    annotations: existing.annotations
                )
            }
            return
        }

        let sanitizedCSS = UserCSSSanitizer.loadSanitizedCSS(from: options.customCSSPath) ?? ""
        let payload = ThemePayload(
            themeId: options.themeId,
            resolvedAppearance: resolvedAppearance,
            glassOpacity: options.glassIntensity.cssOpacity,
            fontScale: options.fontScale,
            bodyFontStack: options.bodyFont.cssStack,
            codeFontStack: options.codeFont.cssStack,
            contentMaxWidth: options.contentWidth.cssMaxWidth,
            lineHeight: options.lineHeight,
            customCSS: sanitizedCSS
        )
        evaluateBridgeCall(function: "applyTheme", encodableArgument: payload)
    }

    public func applyAnnotations(_ annotations: [AnnotationAnchor]) {
        guard isReady else { return }
        let payload = annotations.map {
            AnnotationPayload(
                id: $0.id.uuidString,
                sourceLine: $0.sourceLine,
                selectedText: $0.selectedText,
                note: $0.note
            )
        }
        evaluateBridgeCall(function: "applyAnnotations", encodableArgument: payload)
    }

    public func scrollToHeading(id: String) {
        guard isReady, let encodedID = encodeJSONString(id) else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.scrollToHeading(\(encodedID))); true;", completionHandler: nil)
    }

    public func scrollToSourceLine(_ line: Int) {
        guard isReady, line > 0 else { return }
        webView.evaluateJavaScript("void(window.MarkydBridge?.scrollToSourceLine(\(line))); true;", completionHandler: nil)
    }

    public func requestExportPayload() async -> WebExportPayload? {
        guard isReady else { return nil }
        let requestID = UUID().uuidString
        guard let encodedID = encodeJSONString(requestID) else { return nil }

        return await withCheckedContinuation { continuation in
            exportContinuations[requestID] = continuation
            webView.evaluateJavaScript(
                "void(window.MarkydBridge?.requestExportPayload(\(encodedID))); true;"
            ) { [weak self] _, error in
                if error != nil {
                    Task { @MainActor in
                        if let cont = self?.exportContinuations.removeValue(forKey: requestID) {
                            cont.resume(returning: nil)
                        }
                    }
                }
            }

            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if let cont = self?.exportContinuations.removeValue(forKey: requestID) {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    public func exportPDFData() async throws -> Data {
        let config = WKPDFConfiguration()
        return try await webView.pdf(configuration: config)
    }

    public func presentPrintPanel(on window: NSWindow?) {
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.isHorizontallyCentered = true
        let operation = webView.printOperation(with: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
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
        let sanitizedCSS = UserCSSSanitizer.loadSanitizedCSS(from: request.options.customCSSPath) ?? ""
        let annotationPayloads = request.annotations.map {
            AnnotationPayload(
                id: $0.id.uuidString,
                sourceLine: $0.sourceLine,
                selectedText: $0.selectedText,
                note: $0.note
            )
        }
        let payload = RenderPayload(
            docToken: request.document.token,
            content: request.document.content,
            kind: request.document.effectiveKind.rawValue,
            themeId: request.options.themeId,
            resolvedAppearance: request.resolvedAppearance,
            glassOpacity: request.options.glassIntensity.cssOpacity,
            fontScale: request.options.fontScale,
            bodyFontStack: request.options.bodyFont.cssStack,
            codeFontStack: request.options.codeFont.cssStack,
            contentMaxWidth: request.options.contentWidth.cssMaxWidth,
            lineHeight: request.options.lineHeight,
            customCSS: sanitizedCSS,
            presentationMode: request.presentationMode,
            annotations: annotationPayloads,
            allowRemoteImages: request.options.allowRemoteImages,
            enableMath: request.options.enableMath,
            enableCallouts: request.options.enableCallouts,
            enableFrontmatterCard: request.options.enableFrontmatterCard,
            preserveScroll: request.preserveScroll,
            initialFragment: request.initialFragment,
            initialScrollLine: request.initialScrollLine,
            initialScrollY: request.initialScrollY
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

        case "exportPayload":
            guard let requestID = body["requestId"] as? String,
                  let cont = exportContinuations.removeValue(forKey: requestID) else {
                return
            }
            let html = body["html"] as? String ?? ""
            let plainText = body["plainText"] as? String ?? ""
            let svgs = body["svgs"] as? [String] ?? []
            cont.resume(returning: WebExportPayload(html: html, plainText: plainText, svgs: svgs))

        case "createAnnotation":
            let sourceLine = body["sourceLine"] as? Int ?? 1
            let selectedText = body["selectedText"] as? String ?? ""
            if !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onCreateAnnotation?(sourceLine, selectedText)
            }

        case "annotationSelected":
            if let rawID = body["id"] as? String,
               let uuid = UUID(uuidString: rawID) {
                onAnnotationSelected?(uuid)
            }

        case "scrollPositionChanged":
            if let scrollY = body["scrollY"] as? Double {
                onScrollPositionChanged?(scrollY)
            }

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
