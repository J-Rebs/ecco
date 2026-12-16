import AppKit
import Foundation
import PDFKit

public enum DocumentError: LocalizedError {
    case unreadable(String)
    case emptyDocument(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "Could not open \"\(name)\"."
        case .emptyDocument(let name):
            return "\"\(name)\" did not contain any readable text."
        }
    }
}

public enum DocumentExtractor {
    public static let defaultMaxChars = 24_000
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "webp", "bmp", "tiff", "tif", "gif"
    ]

    public static func isImageURL(_ url: URL) -> Bool {
        supportedImageExtensions.contains(url.pathExtension.lowercased())
    }

    public static func extractImage(from url: URL, maxDimension: CGFloat = 1024) throws -> AttachedImage {
        let fileName = url.lastPathComponent
        guard let image = NSImage(contentsOf: url) else {
            throw DocumentError.unreadable(fileName)
        }

        // Determine pixel dimensions cleanly from the largest representation or image size.
        let repSize: CGSize
        if let bestRep = image.representations.max(by: { ($0.pixelsWide * $0.pixelsHigh) < ($1.pixelsWide * $1.pixelsHigh) }),
           bestRep.pixelsWide > 0, bestRep.pixelsHigh > 0 {
            repSize = CGSize(width: bestRep.pixelsWide, height: bestRep.pixelsHigh)
        } else {
            repSize = image.size
        }

        guard repSize.width > 0, repSize.height > 0 else {
            throw DocumentError.unreadable(fileName)
        }

        let longest = max(repSize.width, repSize.height)
        let scale = longest > maxDimension ? (maxDimension / longest) : 1.0
        let targetWidth = max(1, Int((repSize.width * scale).rounded()))
        let targetHeight = max(1, Int((repSize.height * scale).rounded()))

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetWidth,
            pixelsHigh: targetHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw DocumentError.unreadable(fileName)
        }
        bitmap.size = NSSize(width: targetWidth, height: targetHeight)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else {
            throw DocumentError.unreadable(fileName)
        }

        return AttachedImage(
            fileName: fileName,
            mimeType: "image/jpeg",
            base64Data: jpegData.base64EncodedString(),
            width: targetWidth,
            height: targetHeight
        )
    }

    public static func clipText(_ text: String, maxChars: Int = defaultMaxChars) -> (clipped: String, wasTruncated: Bool) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > maxChars else {
            return (normalized, false)
        }
        guard maxChars > 0 else {
            return ("", true)
        }
        let marker = "\n\n... [middle section omitted for speed] ...\n\n"
        if maxChars <= marker.count + 40 {
            return (String(normalized.prefix(maxChars)), true)
        }
        let contentBudget = maxChars - marker.count
        let headCount = (contentBudget * 2) / 3
        let tailCount = max(0, contentBudget - headCount)
        let head = String(normalized.prefix(headCount))
        let tail = String(normalized.suffix(tailCount))
        return ("\(head)\(marker)\(tail)", true)
    }

    public static func extract(from url: URL, maxChars: Int = defaultMaxChars) throws -> AttachedDocument {
        let fileName = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        let rawText: String
        var pageCount: Int? = nil

        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url) else {
                throw DocumentError.unreadable(fileName)
            }
            pageCount = pdf.pageCount
            var pages: [String] = []
            for idx in 0..<pdf.pageCount {
                if let pageText = pdf.page(at: idx)?.string,
                   !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pages.append("--- Page \(idx + 1) ---\n\(pageText)")
                }
            }
            rawText = pages.joined(separator: "\n\n")
        } else if ext == "rtf" || ext == "rtfd" || ext == "html" || ext == "htm" {
            let docType: NSAttributedString.DocumentType = (ext == "html" || ext == "htm") ? .html : .rtf
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: docType]
            guard let attributed = try? NSAttributedString(url: url, options: options, documentAttributes: nil) else {
                throw DocumentError.unreadable(fileName)
            }
            rawText = attributed.string
        } else {
            do {
                rawText = try String(contentsOf: url, encoding: .utf8)
            } catch {
                if let latin = try? String(contentsOf: url, encoding: .isoLatin1) {
                    rawText = latin
                } else {
                    throw DocumentError.unreadable(fileName)
                }
            }
        }

        let (clipped, truncated) = clipText(rawText, maxChars: maxChars)
        guard !clipped.isEmpty else {
            throw DocumentError.emptyDocument(fileName)
        }

        return AttachedDocument(
            fileName: fileName,
            pageCount: pageCount,
            extractedText: clipped,
            charCount: clipped.count,
            wasTruncated: truncated
        )
    }
}
