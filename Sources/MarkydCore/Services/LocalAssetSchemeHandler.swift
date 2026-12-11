import Foundation
import ImageIO
import os
import UniformTypeIdentifiers
import WebKit

public final class LocalAssetSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    public nonisolated static let appScheme = "markyd-app"
    public nonisolated static let localScheme = "markyd-local"
    public nonisolated static let allowedLocalImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "avif", "bmp", "ico", "heic", "heif", "tif", "tiff", "apng"
    ]
    public nonisolated static let maxLocalImageBytes = 50 * 1024 * 1024

    private nonisolated let webBundleURL: URL?
    private nonisolated let registeredDocuments = OSAllocatedUnfairLock<[String: URL?]>(initialState: [:])
    private nonisolated let stoppedTaskIDs = OSAllocatedUnfairLock<Set<ObjectIdentifier>>(initialState: [])

    public nonisolated init(webBundleURL: URL?) {
        self.webBundleURL = webBundleURL?.standardizedFileURL
        super.init()
    }

    public nonisolated func registerDocument(token: String, baseDirectory: URL?) {
        let normalized = baseDirectory?.standardizedFileURL
        registeredDocuments.withLock { docs in
            docs[token] = normalized
        }
    }

    public nonisolated func unregisterDocument(token: String) {
        registeredDocuments.withLock { docs in
            _ = docs.removeValue(forKey: token)
        }
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        stoppedTaskIDs.withLock { _ = $0.remove(taskID) }

        guard let requestURL = urlSchemeTask.request.url else {
            finishWithError(urlSchemeTask, taskID: taskID, code: .badURL)
            return
        }

        let scheme = requestURL.scheme?.lowercased()
        if scheme == Self.appScheme {
            handleAppBundleRequest(requestURL, task: urlSchemeTask, taskID: taskID)
        } else if scheme == Self.localScheme {
            handleLocalAssetRequest(requestURL, task: urlSchemeTask, taskID: taskID)
        } else {
            finishWithError(urlSchemeTask, taskID: taskID, code: .unsupportedURL)
        }
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        stoppedTaskIDs.withLock { _ = $0.insert(taskID) }
    }

    // MARK: - Bundle Resolution

    public nonisolated static func resolveBundleAssetURL(_ requestURL: URL, webBundleURL: URL?) -> URL? {
        guard let webBundleURL,
              requestURL.scheme?.lowercased() == appScheme,
              requestURL.host?.lowercased() == "bundle" else {
            return nil
        }

        let rawAbsolute = requestURL.absoluteString
        guard let bundleMarkerRange = rawAbsolute.range(of: "://bundle", options: .caseInsensitive) else {
            return nil
        }

        var rawSubpath = String(rawAbsolute[bundleMarkerRange.upperBound...])
        if let queryIdx = rawSubpath.firstIndex(of: "?") {
            rawSubpath = String(rawSubpath[..<queryIdx])
        }
        if let fragmentIdx = rawSubpath.firstIndex(of: "#") {
            rawSubpath = String(rawSubpath[..<fragmentIdx])
        }

        let decodedSubpath = rawSubpath.removingPercentEncoding ?? rawSubpath
        if decodedSubpath.contains("\0") {
            return nil
        }

        let trimmedSubpath = decodedSubpath.hasPrefix("/") ? String(decodedSubpath.dropFirst()) : decodedSubpath
        let relativePath = trimmedSubpath.isEmpty ? "index.html" : trimmedSubpath

        // Reject explicit traversal segments up front before canonicalization as well.
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        if segments.contains("..") {
            return nil
        }

        let canonicalRoot = webBundleURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = canonicalRoot.appendingPathComponent(relativePath).standardizedFileURL.resolvingSymlinksInPath()

        let rootPath = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard candidate.path.hasPrefix(rootPath) else {
            return nil
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }

        return candidate
    }

    // MARK: - Local Document Asset Resolution

    public nonisolated static func resolveLocalPath(_ rawPath: String, baseDirectory: URL?) -> URL? {
        guard !rawPath.isEmpty, !rawPath.contains("\0") else {
            return nil
        }

        // Reject remote or non-file URL schemes (e.g. http://, https://, javascript:, data:).
        if let colonRange = rawPath.range(of: ":") {
            let potentialScheme = String(rawPath[..<colonRange.lowerBound])
            let isSchemePrefix = !potentialScheme.isEmpty
                && !potentialScheme.contains("/")
                && potentialScheme.allSatisfy { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }

            if isSchemePrefix {
                guard potentialScheme.lowercased() == "file" else {
                    return nil
                }
                let encoded = rawPath.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? rawPath
                guard let fileURL = URL(string: rawPath) ?? URL(string: encoded), fileURL.isFileURL else {
                    return nil
                }
                let filePath = fileURL.path
                guard !filePath.isEmpty, !filePath.contains("\0") else {
                    return nil
                }
                return URL(fileURLWithPath: filePath).standardizedFileURL
            }
        }

        let decoded = rawPath.removingPercentEncoding ?? rawPath
        guard !decoded.isEmpty, !decoded.contains("\0") else {
            return nil
        }

        if decoded.hasPrefix("/") {
            return URL(fileURLWithPath: decoded).standardizedFileURL
        }

        guard let baseDirectory else {
            return nil
        }

        return baseDirectory.appendingPathComponent(decoded).standardizedFileURL
    }

    public nonisolated static func mimeType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "html", "htm":
            return "text/html"
        case "js", "mjs":
            return "text/javascript"
        case "css":
            return "text/css"
        case "svg":
            return "image/svg+xml"
        case "woff2":
            return "font/woff2"
        case "woff":
            return "font/woff"
        case "ttf":
            return "font/ttf"
        case "json":
            return "application/json"
        default:
            if let utType = UTType(filenameExtension: ext), let mime = utType.preferredMIMEType {
                return mime
            }
            return "application/octet-stream"
        }
    }

    public nonisolated static func loadLocalAssetData(from fileURL: URL) throws -> (data: Data, mimeType: String) {
        let resolvedURL = fileURL.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw URLError(.fileDoesNotExist)
        }

        let requestedExt = fileURL.pathExtension.lowercased()
        let resolvedExt = resolvedURL.pathExtension.lowercased()
        guard allowedLocalImageExtensions.contains(requestedExt),
              allowedLocalImageExtensions.contains(resolvedExt) else {
            throw URLError(.noPermissionsToReadFile)
        }

        let resourceValues = try resolvedURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard resourceValues.isRegularFile == true else {
            throw URLError(.noPermissionsToReadFile)
        }
        if let fileSize = resourceValues.fileSize, fileSize > maxLocalImageBytes {
            throw URLError(.noPermissionsToReadFile)
        }

        let needsPNGTranscode = ["heic", "heif", "tif", "tiff"].contains(resolvedExt)
        if needsPNGTranscode, let pngData = transcodeToPNG(url: resolvedURL) {
            guard pngData.count <= maxLocalImageBytes else {
                throw URLError(.noPermissionsToReadFile)
            }
            return (pngData, "image/png")
        }

        let data = try Data(contentsOf: resolvedURL)
        guard data.count <= maxLocalImageBytes else {
            throw URLError(.noPermissionsToReadFile)
        }
        return (data, mimeType(for: resolvedURL))
    }

    // MARK: - Private Helpers

    private func handleAppBundleRequest(_ requestURL: URL, task: any WKURLSchemeTask, taskID: ObjectIdentifier) {
        guard let assetURL = Self.resolveBundleAssetURL(requestURL, webBundleURL: webBundleURL) else {
            finishWithError(task, taskID: taskID, code: .fileDoesNotExist)
            return
        }

        do {
            let data = try Data(contentsOf: assetURL)
            let mime = Self.mimeType(for: assetURL)
            finishWithData(data, mimeType: mime, requestURL: requestURL, task: task, taskID: taskID)
        } catch {
            finishWithError(task, taskID: taskID, code: .fileDoesNotExist)
        }
    }

    private func handleLocalAssetRequest(_ requestURL: URL, task: any WKURLSchemeTask, taskID: ObjectIdentifier) {
        guard let (token, rawPath) = parseLocalDocRequest(requestURL) else {
            finishWithError(task, taskID: taskID, code: .badURL)
            return
        }

        let baseDirLookup: URL?? = registeredDocuments.withLock { docs in
            guard let found = docs[token] else { return nil }
            return .some(found)
        }

        guard let baseDirectory = baseDirLookup else {
            finishWithError(task, taskID: taskID, code: .noPermissionsToReadFile)
            return
        }

        guard let targetURL = Self.resolveLocalPath(rawPath, baseDirectory: baseDirectory) else {
            finishWithError(task, taskID: taskID, code: .unsupportedURL)
            return
        }

        do {
            let (data, mime) = try Self.loadLocalAssetData(from: targetURL)
            finishWithData(data, mimeType: mime, requestURL: requestURL, task: task, taskID: taskID)
        } catch let urlError as URLError {
            finishWithError(task, taskID: taskID, code: urlError.code)
        } catch {
            finishWithError(task, taskID: taskID, code: .fileDoesNotExist)
        }
    }

    private func parseLocalDocRequest(_ url: URL) -> (token: String, rawPath: String)? {
        guard url.scheme?.lowercased() == Self.localScheme,
              url.host?.lowercased() == "doc" else {
            return nil
        }

        let absolute = url.absoluteString
        guard let markerRange = absolute.range(of: "://doc/", options: .caseInsensitive) else {
            return nil
        }

        let remainder = String(absolute[markerRange.upperBound...])
        guard let slashIndex = remainder.firstIndex(of: "/") else {
            return nil
        }

        let encodedToken = String(remainder[..<slashIndex])
        let token = encodedToken.removingPercentEncoding ?? encodedToken
        guard !token.isEmpty, token != ".", token != "..", !token.contains("/") else {
            return nil
        }

        var rawPath = String(remainder[remainder.index(after: slashIndex)...])
        if let queryIndex = rawPath.firstIndex(of: "?") {
            rawPath = String(rawPath[..<queryIndex])
        }
        if let fragmentIndex = rawPath.firstIndex(of: "#") {
            rawPath = String(rawPath[..<fragmentIndex])
        }

        guard !rawPath.isEmpty else {
            return nil
        }

        return (token, rawPath)
    }

    private func finishWithData(
        _ data: Data,
        mimeType: String,
        requestURL: URL,
        task: any WKURLSchemeTask,
        taskID: ObjectIdentifier
    ) {
        let isStopped = stoppedTaskIDs.withLock { $0.contains(taskID) }
        guard !isStopped else { return }

        var headers = [
            "Content-Type": mimeType,
            "Content-Length": "\(data.count)",
            "Cache-Control": "no-store"
        ]
        if requestURL.scheme?.lowercased() == Self.localScheme && mimeType == "image/svg+xml" {
            headers["Content-Security-Policy"] = "default-src 'none'; sandbox"
            headers["X-Content-Type-Options"] = "nosniff"
        }
        let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) ?? URLResponse(
            url: requestURL,
            mimeType: mimeType,
            expectedContentLength: data.count,
            textEncodingName: nil
        )

        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func finishWithError(
        _ task: any WKURLSchemeTask,
        taskID: ObjectIdentifier,
        code: URLError.Code
    ) {
        let isStopped = stoppedTaskIDs.withLock { $0.contains(taskID) }
        guard !isStopped else { return }
        task.didFailWithError(URLError(code))
    }

    private nonisolated static func transcodeToPNG(url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }
}
