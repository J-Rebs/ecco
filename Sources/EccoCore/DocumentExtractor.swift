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
    public static let defaultMaxChars = 10_000

    public static func clipText(_ text: String, maxChars: Int = defaultMaxChars) -> (clipped: String, wasTruncated: Bool) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > maxChars else {
            return (normalized, false)
        }
        let headCount = min(6_000, (maxChars * 2) / 3)
        let tailCount = max(0, maxChars - headCount)
        let head = String(normalized.prefix(headCount))
        let tail = String(normalized.suffix(tailCount))
        return ("\(head)\n\n... [middle section omitted for speed] ...\n\n\(tail)", true)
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
