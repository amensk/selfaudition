import Foundation

struct CloudSpeechRequest {
    let text: String
    let model: String
    let speed: Double
    let apiKey: String
}

enum CloudTTSError: LocalizedError {
    case invalidAPIKey
    case inputTooLong
    case serverError(String)
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .invalidAPIKey:
            return "Missing Deepgram API key."
        case .inputTooLong:
            return "Deepgram supports up to 2000 characters per TTS request."
        case .serverError(let message):
            return message
        case .emptyAudio:
            return "Cloud voice returned empty audio."
        }
    }
}

final class CloudTTSService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func synthesize(_ request: CloudSpeechRequest) async throws -> URL {
        let apiKey = request.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw CloudTTSError.invalidAPIKey
        }
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 2000 else {
            throw CloudTTSError.inputTooLong
        }

        var components = URLComponents(string: "https://api.deepgram.com/v1/speak")!
        components.queryItems = [
            URLQueryItem(name: "model", value: request.model),
            URLQueryItem(name: "encoding", value: "mp3"),
            URLQueryItem(name: "speed", value: String(format: "%.2f", max(0.7, min(1.5, request.speed))))
        ]

        guard let endpoint = components.url else {
            throw CloudTTSError.serverError("Deepgram request URL could not be created.")
        }

        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")

        let payload: [String: Any] = ["text": text]

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CloudTTSError.serverError("Cloud voice request failed.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            if let message = parseAPIErrorMessage(from: data) {
                throw CloudTTSError.serverError("Cloud voice error: \(message)")
            }
            throw CloudTTSError.serverError("Cloud voice failed with status \(httpResponse.statusCode).")
        }

        guard !data.isEmpty else {
            throw CloudTTSError.emptyAudio
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("speech-\(UUID().uuidString)")
            .appendingPathExtension("mp3")

        try data.write(to: outputURL, options: .atomic)
        return outputURL
    }

    private func parseAPIErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let message = object["err_msg"] as? String {
            return message
        }
        if let message = object["message"] as? String {
            return message
        }
        if let error = object["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }

        return nil
    }
}
