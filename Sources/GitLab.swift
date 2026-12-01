import Foundation
import Security

struct Configuration: Codable {
    var server = "https://gitlab.com"
    var example = true
    var cliPath = ""
    var repositories: [String: String] = [:]
    var automatedProjects: Set<String> = []
    var autopilot = false

    func projectKey(_ request: MergeRequest) -> String {
        "\(server.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(request.projectID)"
    }

    var endpoint: URL? {
        guard let url = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host() != nil, url.user() == nil,
              url.password() == nil, url.query() == nil, url.fragment() == nil else { return nil }
        return url
    }
}

enum Credentials {
    private static let service = "local.pr-tools.widget.gitlab"
    private static func query(_ server: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]
    }

    static func token(for server: URL) -> String? {
        var query = query(server)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String, for server: URL) throws {
        let query = query(server)
        let data = Data(token.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        var values = query
        values[kSecValueData as String] = data
        let result = update == errSecItemNotFound ? SecItemAdd(values as CFDictionary, nil) : update
        guard result == errSecSuccess else { throw LocalFailure("Le trousseau a refusé le jeton GitLab (\(result)).") }
    }
}

struct GitLab: Sendable {
    struct User: Decodable, Sendable { let id: Int }
    struct RemoteMR: Decodable, Sendable {
        let iid: Int
        let projectID: Int
        let title: String
        let webURL: URL
        let sha: String?
        let targetBranch: String
        let draft: Bool?
        enum CodingKeys: String, CodingKey {
            case iid, title, sha, draft
            case projectID = "project_id", webURL = "web_url", targetBranch = "target_branch"
        }
        var model: MergeRequest {
            .init(projectID: projectID, iid: iid, title: title, url: webURL, sha: sha ?? "", target: targetBranch, draft: draft ?? false)
        }
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    let base: URL
    let token: String
    private static let session = URLSession(configuration: .ephemeral, delegate: RedirectPolicy(), delegateQueue: nil)

    func user() async throws -> Int { try await get("user", as: User.self).0.id }

    func requests(_ role: Role) async throws -> [MergeRequest] {
        let scope = role == .reviewer ? "reviews_for_me" : "assigned_to_me"
        let list: [RemoteMR] = try await pages("merge_requests", query: [.init(name: "state", value: "opened"),
                                                                        .init(name: "scope", value: scope)])
        return list.map(\.model)
    }

    func discussions(_ request: MergeRequest) async throws -> [Discussion] {
        try await pages("projects/\(request.projectID)/merge_requests/\(request.iid)/discussions")
    }

    private func pages<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> [T] {
        var all: [T] = []
        var page = 1
        while true {
            try Task.checkCancellation()
            let (items, response): ([T], HTTPURLResponse) = try await get(path, as: [T].self, query: query + [
                .init(name: "per_page", value: "100"), .init(name: "page", value: String(page))
            ])
            all += items
            if let next = response.value(forHTTPHeaderField: "X-Next-Page") {
                guard let nextPage = Int(next), nextPage > page else { return all }
                page = nextPage
            } else {
                guard items.count == 100 else { return all }
                page += 1
            }
        }
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type, query: [URLQueryItem] = []) async throws -> (T, HTTPURLResponse) {
        let url = base.appending(path: "api/v4/\(path)")
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw LocalFailure("Adresse GitLab invalide.") }
        if !query.isEmpty { components.queryItems = query }
        guard let endpoint = components.url else { throw LocalFailure("Adresse GitLab invalide.") }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 20
        request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LocalFailure("Réponse GitLab invalide.") }
        guard (200..<300).contains(http.statusCode) else {
            throw LocalFailure("GitLab a renvoyé HTTP \(http.statusCode). Vérifie l’adresse et les droits du jeton.")
        }
        return (try JSONDecoder().decode(type, from: data), http)
    }
}
