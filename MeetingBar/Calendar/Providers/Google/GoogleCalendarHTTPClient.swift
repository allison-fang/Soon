import Foundation

/// Runs Google Calendar list requests through the production status and pagination
/// policies. Only the network boundary and access-token source are replaceable.
/// The app passes URLSession and AppAuth; tests provide deterministic responses.
@MainActor
struct GoogleCalendarHTTPClient {
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)
    typealias AccessToken = @MainActor (_ forceRefresh: Bool) async throws -> String

    private let transport: Transport
    private let accessToken: AccessToken

    init(transport: @escaping Transport, accessToken: @escaping AccessToken) {
        self.transport = transport
        self.accessToken = accessToken
    }

    func fetchJSON(_ url: URL, calendarID: String? = nil) async throws -> [[String: Any]] {
        try await GoogleCalendarPagination.fetchAll(from: url) { pageURL in
            try await fetchJSONPage(pageURL, calendarID: calendarID)
        }
    }

    /// One resource, such as a single event, under the same status policy as lists.
    func fetchObject(_ url: URL, calendarID: String? = nil) async throws -> [String: Any] {
        let data = try await fetchData(url, calendarID: calendarID)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return object
    }

    /// Sends one invitation answer. Throws `GoogleEventResponseError`.
    func sendResponse(_ request: URLRequest, retrying: Bool = false) async throws {
        let token = try await accessToken(false)
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport(request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch GoogleEventResponsePolicy.classify(statusCode: statusCode, retrying: retrying, responseData: data) {
        case .proceed:
            return
        case .retryWithForcedTokenRefresh:
            _ = try await accessToken(true)
            try Task.checkCancellation()
            try await sendResponse(request, retrying: true)
        case .needsReconnect:
            throw GoogleEventResponseError.needsReconnect
        case let .failed(statusCode, reason):
            throw GoogleEventResponseError.failed(statusCode: statusCode, reason: reason)
        }
    }

    private func fetchJSONPage(_ url: URL, calendarID: String?) async throws -> GoogleCalendarPage {
        try GoogleCalendarPage(data: try await fetchData(url, calendarID: calendarID), url: url)
    }

    private func fetchData(_ url: URL, calendarID: String?, retrying: Bool = false) async throws -> Data {
        let token = try await accessToken(false)
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await transport(request)
        if let http = response as? HTTPURLResponse {
            switch GoogleHTTPStatusPolicy.classify(
                statusCode: http.statusCode,
                url: url,
                calendarID: calendarID,
                retrying: retrying,
                responseData: data
            ) {
            case .proceed:
                break
            case .retryWithForcedTokenRefresh:
                _ = try await accessToken(true)
                try Task.checkCancellation()
                return try await fetchData(url, calendarID: calendarID, retrying: true)
            case .throwAuthRequired:
                // A Calendar API rejection must not delete the persisted grant.
                throw AuthError.notSignedIn
            case let .throwError(error):
                throw error
            }
        }

        return data
    }
}
