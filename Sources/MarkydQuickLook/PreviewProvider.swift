import Foundation
import MarkydCore
import QuickLookUI
import UniformTypeIdentifiers

public enum QuickLookPreviewError: Error, LocalizedError {
    case unreadableFile(URL)
    case fileTooLarge(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let url):
            return "Unable to read \(url.lastPathComponent) for Quick Look."
        case .fileTooLarge(let url):
            return "\(url.lastPathComponent) exceeds the 5 MB Quick Look preview limit."
        }
    }
}

public final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    private static let maxPreviewBytes = 5 * 1024 * 1024

    public func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let fileURL = request.fileURL
        let maxBytes = Self.maxPreviewBytes

        let reply = QLPreviewReply(
            dataOfContentType: .html,
            contentSize: CGSize(width: 920, height: 1120)
        ) { reply in
            if let fileSize = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               fileSize > maxBytes {
                throw QuickLookPreviewError.fileTooLarge(fileURL)
            }

            let data = try Data(contentsOf: fileURL)
            guard data.count <= maxBytes else {
                throw QuickLookPreviewError.fileTooLarge(fileURL)
            }

            guard let content = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16)
                ?? String(data: data, encoding: .isoLatin1) else {
                throw QuickLookPreviewError.unreadableFile(fileURL)
            }

            let kind = DocumentKind.detect(url: fileURL, content: content)
            let html = QuickLookHTMLRenderer.render(
                title: fileURL.lastPathComponent,
                content: content,
                kind: kind,
                fileExtension: fileURL.pathExtension
            )
            reply.stringEncoding = .utf8
            reply.title = fileURL.lastPathComponent
            return Data(html.utf8)
        }

        return reply
    }
}
