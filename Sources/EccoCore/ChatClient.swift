import Foundation

public enum ChatClientError: LocalizedError {
    case invalidEndpoint
    case httpError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Could not connect to the local assistant endpoint."
        case .httpError(let code, let body):
            return "Local model returned HTTP \(code): \(body)"
        }
    }
}

public final class ChatClient {
    public init() {}

    public static func stripThinking(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var output = text
        let markers = [
            ("<think>", "</think>"),
            ("[think]", "[/think]")
        ]
        for (openTag, closeTag) in markers {
            while let openRange = output.range(of: openTag, options: .caseInsensitive) {
                if let closeRange = output.range(
                    of: closeTag,
                    options: .caseInsensitive,
                    range: openRange.upperBound..<output.endIndex
                ) {
                    output.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
                } else {
                    output.removeSubrange(openRange.lowerBound..<output.endIndex)
                    break
                }
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseSSEDelta(from line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.isEmpty || payload == "[DONE]" {
            return nil
        }
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }
        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String {
            return content
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }
        return nil
    }

    public func streamCompletion(
        port: UInt16,
        messages: [[String: String]],
        onUpdate: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else {
            throw ChatClientError.invalidEndpoint
        }

        let bodyObj: [String: Any] = [
            "model": "local-model",
            "messages": messages,
            "stream": true,
            "temperature": 0.4,
            "max_tokens": 768
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        req.timeoutInterval = 180

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var errText = ""
            for try await line in bytes.lines {
                errText += line + "\n"
                if errText.count > 400 { break }
            }
            throw ChatClientError.httpError(http.statusCode, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var rawAccumulated = ""
        var lastVisible = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if let delta = Self.parseSSEDelta(from: line) {
                rawAccumulated.append(delta)
                let visible = Self.stripThinking(rawAccumulated)
                if visible != lastVisible {
                    lastVisible = visible
                    await onUpdate(visible)
                }
            }
        }
        let final = Self.stripThinking(rawAccumulated)
        await onUpdate(final)
        return final
    }
}
