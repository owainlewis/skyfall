import Foundation

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct Compatible: Planner {
    static let local = "http://127.0.0.1:11434/v1/chat/completions"
    static let example = "qwen3-vl:8b"
    let endpoint: URL
    let model: String
    private let key: String?
    var destination: String { "\(model) · \(endpoint.absoluteString)" }

    init(endpoint: String, model: String, environment: [String: String] = ProcessInfo.processInfo.environment)
        throws
    {
        guard Commands.safe(endpoint, limit: 300),
            let url = URL(string: endpoint, encodingInvalidCharacters: false), let host = url.host,
            !host.isEmpty,
            url.user == nil, url.password == nil, url.fragment == nil, url.query == nil,
            url.scheme == "https"
                || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
            Commands.safe(model, limit: 100)
        else {
            throw Failure(
                "Use a model ID and a complete HTTPS or loopback HTTP chat completions URL without credentials."
            )
        }
        self.endpoint = url
        self.model = model
        self.key = environment["SKYFALL_ENDPOINT"] == endpoint ? environment["SKYFALL_API_KEY"] : nil
    }

    func message(_ request: PlanRequest) throws -> URLRequest {
        let content: [JSON] = [
            ["type": "image_url", "image_url": ["url": request.imageURL]],
            ["type": "text", "text": request.prompt],
        ]
        let messages: [JSON] = [
            ["role": "system", "content": PlanRequest.rules], ["role": "user", "content": content],
        ]
        let payload: JSON = [
            "model": model, "stream": false, "messages": messages,
            "response_format": ["type": "json_object"],
        ]
        var http = URLRequest(url: endpoint, timeoutInterval: 35)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key, !key.isEmpty { http.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        http.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return http
    }

    static func content(_ data: Data, status: Int) throws -> String {
        guard (200..<300).contains(status) else {
            throw Failure("Model server returned HTTP \(status). Check URL, model and access.")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? JSON,
            let choices = json["choices"] as? [JSON], choices.count == 1,
            let message = choices[0]["message"] as? JSON,
            message["tool_calls"] == nil, message["function_call"] == nil,
            let text = message["content"] as? String
        else { throw Failure("Expected one chat completion from a vision model.") }
        return text
    }

    func plan(_ request: PlanRequest) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: message(request))
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw Failure("Model response too large.") }
            data.append(byte)
        }
        return try Self.content(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
