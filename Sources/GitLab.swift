import Foundation
import Security

struct Configuration: Codable {
    var server = "https://gitlab.com"
    var example = true
    var cliPath = ""
    var copilotHost: String?
    var repositories: [String: String] = [:]
    var repositoryNames: [String: String]?
    var automatedProjects: Set<String> = []
    var autopilot = false
    var useGlab: Bool?

    func projectKey(_ request: MergeRequest) -> String {
        "\(server.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(request.projectID)"
    }

    func repositoryProjects(for requests: [MergeRequest]) -> [RepositoryProject] {
        var projects = repositories.mapValues { path in URL(fileURLWithPath: path).lastPathComponent }
        for key in projects.keys {
            if let name = repositoryNames?[key] { projects[key] = name }
        }
        for request in requests { projects[projectKey(request)] = request.project }
        return projects.map { RepositoryProject(id: $0.key, name: $0.value) }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    mutating func setRepository(_ url: URL, for project: RepositoryProject) {
        repositories[project.id] = url.path
        var names = repositoryNames ?? [:]
        names[project.id] = project.name
        repositoryNames = names
    }

    var endpoint: URL? {
        guard let url = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host() != nil, url.user() == nil,
              url.password() == nil, url.query() == nil, url.fragment() == nil else { return nil }
        return url
    }

    var copilotEndpoint: URL? {
        guard let host = copilotHost, !host.isEmpty else { return nil }
        let address = host.contains("://") ? host : "https://\(host)"
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              let hostname = url.host()?.lowercased(), !hostname.isEmpty,
              url.user() == nil, url.password() == nil, url.port == nil,
              url.path.isEmpty || url.path == "/", url.query() == nil, url.fragment() == nil else { return nil }
        return URL(string: "https://\(hostname)")
    }
}

struct RepositoryProject: Identifiable {
    let id: String
    let name: String
    var host: String? { URL(string: id)?.host() }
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
        let workInProgress: Bool?
        let state: String?
        enum CodingKeys: String, CodingKey {
            case iid, title, sha, draft, state
            case projectID = "project_id", webURL = "web_url", targetBranch = "target_branch", workInProgress = "work_in_progress"
        }
        var model: MergeRequest {
            .init(projectID: projectID, iid: iid, title: title, url: webURL, sha: sha ?? "", target: targetBranch,
                  draft: draft ?? workInProgress ?? false)
        }
    }

    private struct Reviewer: Decodable {
        let user: User
        let state: String
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    enum Authentication: Sendable {
        case token(String)
        case glab(URL)
    }

    let base: URL
    let authentication: Authentication
    private static let session = URLSession(configuration: .ephemeral, delegate: RedirectPolicy(), delegateQueue: nil)

    static func glabClient(base: URL) throws -> Self {
        guard base.port == nil, base.path.isEmpty || base.path == "/" else {
            throw LocalFailure("Pour utiliser glab, saisis l’adresse HTTPS de l’instance sans port ni sous-chemin.")
        }
        let paths = ["/opt/homebrew/bin/glab", "/usr/local/bin/glab", "\(NSHomeDirectory())/.local/bin/glab"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/glab" }
        guard let executable = paths.first(where: { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw LocalFailure("glab est introuvable. Installe la CLI GitLab ou utilise un jeton de lecture.")
        }
        return Self(base: base, authentication: .glab(URL(fileURLWithPath: executable)))
    }

    func user() async throws -> Int { try await get("user", as: User.self).0.id }

    func requests(_ role: Role, user: Int) async throws -> [MergeRequest] {
        let filter = role == .reviewer ? "reviewer_id" : "assignee_id"
        let list: [RemoteMR] = try await pages("merge_requests", query: [.init(name: "state", value: "opened"),
                                                                        .init(name: "scope", value: "all"),
                                                                        .init(name: filter, value: String(user))])
        return list.map(\.model)
    }

    func discussions(_ request: MergeRequest) async throws -> [Discussion] {
        try await pages(Self.route(request) + "/discussions")
    }

    func reviewerState(for request: MergeRequest, user: Int) async throws -> String? {
        let reviewers = try await get(Self.route(request) + "/reviewers", as: [Reviewer].self).0
        return reviewers.first { $0.user.id == user }?.state
    }

    private static func route(_ request: MergeRequest) -> String {
        "projects/\(request.projectID)/merge_requests/\(request.iid)"
    }

    func isFirstReview(_ request: MergeRequest, user: Int, discussions: [Discussion]) async throws -> Bool {
        let alreadyCommented = discussions.flatMap(\.notes).contains { $0.author.id == user && !$0.system }
        guard !alreadyCommented else { return false }
        return try await reviewerState(for: request, user: user) == "unreviewed"
    }

    func currentReviewRequest(_ request: MergeRequest) async throws -> MergeRequest {
        guard base.host()?.lowercased() == request.url.host()?.lowercased() else {
            throw LocalFailure("L’instance GitLab de la MR a changé.")
        }
        let current = try await get(Self.route(request), as: RemoteMR.self).0
        let latest = current.model
        guard current.state == "opened", latest.id == request.id, request.draft || !latest.draft else {
            throw LocalFailure("La MR a été fermée ou remise en brouillon. Actualise GitLab avant de relancer la review.")
        }
        return latest
    }

    func validateReviewTarget(_ request: MergeRequest, user: Int) async throws {
        guard try await self.user() == user else {
            throw LocalFailure("Le compte GitLab a changé. Vérifie la MR manuellement.")
        }
        let current = try await currentReviewRequest(request)
        guard !current.draft, current.sha == request.sha,
              try await reviewerState(for: request, user: user) == "unreviewed" else {
            throw LocalFailure("La révision ou l’état de la MR a changé. Vérifie la MR manuellement.")
        }
    }

    func publishFirstReview(_ review: FirstReview, for request: MergeRequest, user: Int) async throws {
        let existing = try await discussions(request)
        let notes = existing.flatMap(\.notes).filter { $0.author.id == user && !$0.system }
        if !notes.contains(where: { $0.body.contains(FirstReview.marker) }) {
            guard notes.isEmpty else { throw LocalFailure("Un retour a déjà été envoyé sur cette MR.") }
            try await validateReviewTarget(request, user: user)
            let data = try JSONEncoder().encode(["body": review.comment])
            let _: Discussion.Note = try await send(Self.route(request) + "/notes", as: Discussion.Note.self,
                                                     method: "POST", body: data).0
        }
        for attempt in 0..<3 {
            if (try? await reviewerState(for: request, user: user)) == "requested_changes" { return }
            if attempt < 2 { try await Task.sleep(for: .milliseconds(500)) }
        }
        throw LocalFailure("Commentaire envoyé. GitLab n’a pas confirmé le blocage. Vérifie la MR dans GitLab.")
    }

    private func pages<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> [T] {
        var all: [T] = []
        var page = 1
        while true {
            try Task.checkCancellation()
            let (items, next): ([T], String?) = try await get(path, as: [T].self, query: query + [
                .init(name: "per_page", value: "100"), .init(name: "page", value: String(page))
            ])
            all += items
            if let next {
                guard let nextPage = Int(next), nextPage > page else { return all }
                page = nextPage
            } else {
                guard items.count == 100 else { return all }
                page += 1
            }
        }
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type, query: [URLQueryItem] = []) async throws -> (T, String?) {
        try await send(path, as: type, method: "GET", query: query)
    }

    private func send<T: Decodable>(_ path: String, as type: T.Type, method: String,
                                     query: [URLQueryItem] = [], body: Data? = nil) async throws -> (T, String?) {
        switch authentication {
        case let .glab(executable):
            guard let host = base.host() else { throw LocalFailure("Adresse GitLab invalide.") }
            var route = URLComponents()
            route.path = path
            if !query.isEmpty { route.queryItems = query }
            guard let endpoint = route.string else { throw LocalFailure("Adresse GitLab invalide.") }
            var arguments = ["api", "--hostname", host, "--method", method, endpoint]
            if body != nil { arguments += ["--input", "-"] }
            let result = try await Command.run(executable, arguments, in: URL(fileURLWithPath: NSHomeDirectory()),
                                               mergeStandardError: false, input: body)
            guard result.code == 0 else {
                let message = method == "GET" ? "glab n’a pas pu lire GitLab. Vérifie la connexion à l’instance."
                    : "L’envoi à GitLab n’a pas été confirmé. Vérifie les droits et l’état de la MR dans GitLab."
                throw LocalFailure(message)
            }
            return (try JSONDecoder().decode(type, from: Data(result.output.utf8)), nil)
        case let .token(token):
            return try await sendWithToken(path, as: type, method: method, query: query, body: body, token: token)
        }
    }

    private func sendWithToken<T: Decodable>(_ path: String, as type: T.Type, method: String, query: [URLQueryItem],
                                             body: Data?, token: String) async throws -> (T, String?) {
        let url = base.appending(path: "api/v4/\(path)")
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw LocalFailure("Adresse GitLab invalide.") }
        if !query.isEmpty { components.queryItems = query }
        guard let endpoint = components.url else { throw LocalFailure("Adresse GitLab invalide.") }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 20
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LocalFailure("Réponse GitLab invalide.") }
        guard (200..<300).contains(http.statusCode) else {
            throw LocalFailure("GitLab a renvoyé HTTP \(http.statusCode). Vérifie l’adresse et les droits du jeton.")
        }
        return (try JSONDecoder().decode(type, from: data), http.value(forHTTPHeaderField: "X-Next-Page"))
    }
}
