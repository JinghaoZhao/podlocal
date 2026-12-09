import Foundation

public enum PodLocalAPIError: LocalizedError, Sendable {
    case notConfigured
    case invalidURL(String)
    case httpError(Int, String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "No PodLocal server URL configured. Add your Mac/NAS/Docker address in Settings."
        case .invalidURL(let raw):
            return "Invalid server URL: \(raw)"
        case .httpError(let code, let body):
            return "Server returned HTTP \(code): \(body)"
        case .decodingError(let msg):
            return "Could not decode server response: \(msg)"
        }
    }
}

/// Zero-dependency URLSession client for a self-hosted PodLocal server (`podlocal ui`).
public struct PodLocalAPIClient: Sendable {
    public let baseURL: String
    public let token: String

    public init(baseURL: String, token: String = "") {
        self.baseURL = SharedConfigStore.normalizeServerURL(baseURL)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func fromSharedConfig() -> PodLocalAPIClient? {
        let url = SharedConfigStore.shared.serverURL
        guard !url.isEmpty else { return nil }
        return PodLocalAPIClient(baseURL: url, token: SharedConfigStore.shared.serverToken)
    }

    private func makeURL(path: String) throws -> URL {
        guard !baseURL.isEmpty else { throw PodLocalAPIError.notConfigured }
        let joined = path.hasPrefix("/") ? "\(baseURL)\(path)" : "\(baseURL)/\(path)"
        guard let url = URL(string: joined) else {
            throw PodLocalAPIError.invalidURL(joined)
        }
        return url
    }

    private func makeRequest(path: String, method: String = "GET", jsonBody: [String: Any]? = nil, timeout: TimeInterval = 20) throws -> URLRequest {
        let url = try makeURL(path: path)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }
        return req
    }

    private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PodLocalAPIError.httpError(0, "Non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8)?.prefix(240) ?? "Unknown error"
            throw PodLocalAPIError.httpError(http.statusCode, String(msg))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PodLocalAPIError.decodingError(error.localizedDescription)
        }
    }

    public func checkHealth() async throws -> ServerHealthResponse {
        let req = try makeRequest(path: "/api/health", timeout: 8)
        return try await perform(req, as: ServerHealthResponse.self)
    }

    public func listEpisodes() async throws -> EpisodeListResponse {
        let req = try makeRequest(path: "/api/episodes", timeout: 15)
        return try await perform(req, as: EpisodeListResponse.self)
    }

    public func loadEpisode(id: String) async throws -> EpisodeDetail {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/episodes/\(encoded)", timeout: 25)
        return try await perform(req, as: EpisodeDetail.self)
    }

    public func listJobs() async throws -> [PipelineJob] {
        let req = try makeRequest(path: "/api/jobs", timeout: 10)
        return try await perform(req, as: JobListResponse.self).jobs
    }

    public func createJob(url: String, backend: String = "senko", llm: String = "auto") async throws -> PipelineJob {
        let req = try makeRequest(
            path: "/api/jobs",
            method: "POST",
            jsonBody: ["url": url, "backend": backend, "llm": llm],
            timeout: 15
        )
        return try await perform(req, as: PipelineJob.self)
    }

    public func askEpisode(episodeID: String, question: String, llm: String = "auto") async throws -> AskResponse {
        let encoded = episodeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? episodeID
        let req = try makeRequest(
            path: "/api/episodes/\(encoded)/ask",
            method: "POST",
            jsonBody: ["question": question, "llm": llm],
            timeout: 60
        )
        return try await perform(req, as: AskResponse.self)
    }

    public func askLibrary(question: String, llm: String = "auto", topK: Int = 8) async throws -> AskResponse {
        let req = try makeRequest(
            path: "/api/ask",
            method: "POST",
            jsonBody: ["question": question, "llm": llm, "top_k": topK],
            timeout: 60
        )
        return try await perform(req, as: AskResponse.self)
    }

    public func resolvedAudioURL(episodeID: String, rawAudioURL: String?) -> URL? {
        if let raw = rawAudioURL, raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw)
        }
        if let raw = rawAudioURL, raw.hasPrefix("/") {
            return try? makeURL(path: raw)
        }
        let encoded = episodeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? episodeID
        return try? makeURL(path: "/api/episodes/\(encoded)/audio")
    }

    public var audioAuthHeaders: [String: String] {
        token.isEmpty ? [:] : ["Authorization": "Bearer \(token)"]
    }
}
