import Foundation

public enum ChatClientError: LocalizedError {
    case invalidEndpoint
    case httpError(Int, String)
    case contextLengthExceeded(promptTokens: Int, contextTokens: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Could not connect to the local assistant endpoint."
        case .httpError(let code, let body):
            return "Local model returned HTTP \(code): \(body)"
        case .contextLengthExceeded(let promptTokens, let contextTokens):
            return "This message and its attachments (\(promptTokens) tokens) exceeded the local model's \(contextTokens)-token memory window. Try a shorter excerpt or start a new chat."
        }
    }
}

public final class ChatClient {
    public init() {}

    public static func parseContextOverflowError(from body: String) -> (promptTokens: Int, contextTokens: Int)? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let errObj = (json["error"] as? [String: Any]) ?? json
        let type = errObj["type"] as? String
        let message = errObj["message"] as? String ?? ""
        guard type == "exceed_context_size_error" || message.contains("exceeds the available context size") else {
            return nil
        }
        guard let promptTokens = errObj["n_prompt_tokens"] as? Int,
              let contextTokens = errObj["n_ctx"] as? Int,
              promptTokens > 0,
              contextTokens > 0 else {
            return nil
        }
        return (promptTokens, contextTokens)
    }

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
        let payload: [[String: Any]] = messages.map { $0 }
        return try await streamCompletion(
            port: port,
            payloadMessages: payload,
            temperature: 0.25,
            onUpdate: onUpdate
        )
    }

    public func streamCompletion(
        port: UInt16,
        payloadMessages: [[String: Any]],
        temperature: Double = 0.25,
        onUpdate: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else {
            throw ChatClientError.invalidEndpoint
        }

        let bodyObj: [String: Any] = [
            "model": "local-model",
            "messages": payloadMessages,
            "stream": true,
            "temperature": temperature,
            "top_k": temperature > 0 ? 40 : 1,
            "top_p": 0.9,
            "repeat_penalty": 1.1,
            "repeat_last_n": 512,
            "presence_penalty": 0.1,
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
                if errText.count > 1024 { break }
            }
            let trimmedErr = errText.trimmingCharacters(in: .whitespacesAndNewlines)
            if http.statusCode == 400, let overflow = Self.parseContextOverflowError(from: trimmedErr) {
                throw ChatClientError.contextLengthExceeded(
                    promptTokens: overflow.promptTokens,
                    contextTokens: overflow.contextTokens
                )
            }
            throw ChatClientError.httpError(http.statusCode, trimmedErr)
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

    public func fetchServerVoices(port: UInt16) async -> [String] {
        guard let url = URL(string: "http://127.0.0.1:\(port)/props") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let voices = json["voices"] as? [String] else {
                return []
            }
            return voices
        } catch {
            return []
        }
    }

    public func transcribeAudio(
        port: UInt16,
        wavData: Data,
        language: String = "en"
    ) async throws -> String {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/audio/transcriptions") else {
            throw ChatClientError.invalidEndpoint
        }

        let boundary = "EccoBoundary-\(UUID().uuidString)"
        var body = Data()

        func appendField(name: String, value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(wavData)
        body.append(Data("\r\n".utf8))

        appendField(name: "response_format", value: "json")
        appendField(name: "language", value: language)
        body.append(Data("--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        req.timeoutInterval = 60

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw ChatClientError.httpError(http.statusCode, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawText = json["text"] as? String else {
            return ""
        }
        return Self.stripThinking(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func synthesizeSpeech(
        port: UInt16,
        text: String,
        voice: String
    ) async throws -> Data {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/audio/speech") else {
            throw ChatClientError.invalidEndpoint
        }

        let bodyObj: [String: Any] = [
            "input": text,
            "voice": voice,
            "response_format": "wav"
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        req.timeoutInterval = 90

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw ChatClientError.httpError(http.statusCode, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard !data.isEmpty else {
            throw ChatClientError.httpError(500, "Empty audio response from local voice engine.")
        }
        return data
    }

    public static func shouldGenerateLLMSummary(for markdown: String) -> Bool {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.count > 165
            || trimmed.contains("\n")
            || trimmed.contains("•")
            || trimmed.contains("|")
    }

    public static func cleanGeneratedSpokenSummary(_ raw: String) -> String {
        var cleaned = stripThinking(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let quotePairs: [(String, String)] = [("\"", "\""), ("“", "”"), ("'", "'")]
        for (open, close) in quotePairs {
            if cleaned.hasPrefix(open) && cleaned.hasSuffix(close) && cleaned.count > open.count + close.count {
                cleaned = String(cleaned.dropFirst(open.count).dropLast(close.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return SpeechTextFormatter.normalizeForNeuralTTS(cleaned)
    }

    public func generateSpokenSummary(
        port: UInt16,
        userQuestion: String,
        assistantReply: String
    ) async throws -> String {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else {
            throw ChatClientError.invalidEndpoint
        }

        let clippedReply = assistantReply.count > 1_800
            ? String(assistantReply.prefix(1_800))
            : assistantReply

        let systemPrompt = """
        Summarize the assistant reply into 1 or 2 short natural spoken sentences (under 30 words) for a voice assistant, like a helpful friend talking out loud.
        Rules:
        - Capture the overall takeaway of the whole reply, not a cut-off opening.
        - Write numbers and units in plain spoken English words ("fifty-nine degrees", "ninety-four percent", "twenty-four miles per hour").
        - Never use Markdown, bullet points, street addresses, phone numbers, URLs, or symbols like °, %, $, or —.
        - Never invent facts not in the reply. Output ONLY the spoken sentence(s).
        """

        let userContent = """
        User asked: \(userQuestion)

        Written reply in chat:
        \(clippedReply)
        """

        let bodyObj: [String: Any] = [
            "model": "local-model",
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userContent]
            ],
            "stream": false,
            "temperature": 0.2,
            "top_k": 40,
            "top_p": 0.9,
            "repeat_penalty": 1.08,
            "max_tokens": 65
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        req.timeoutInterval = 20

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw ChatClientError.httpError(http.statusCode, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return ""
        }
        return Self.cleanGeneratedSpokenSummary(content)
    }
}
