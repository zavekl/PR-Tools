import Foundation

enum Role: String, Codable, Hashable, CaseIterable {
    case reviewer, assignee

    var title: String { self == .reviewer ? "À relire" : "Mes MR" }
    var action: String { self == .reviewer ? "Lancer la review" : "Traiter les retours" }
    var icon: String { self == .reviewer ? "eye" : "person" }
    var model: String { self == .reviewer ? "gpt-6.1-terra" : "gpt-6.1-sol" }
    var effort: String { self == .reviewer ? "high" : "medium" }
}

enum MRStatus: String, Codable, CaseIterable {
    case todo, running, question, sent, verify, waiting, error

    var title: String {
        switch self {
        case .todo: "À faire"
        case .running: "En cours"
        case .question: "Question en attente"
        case .sent: "Retour envoyé"
        case .verify: "À toi de vérifier"
        case .waiting: "En attente"
        case .error: "Action requise"
        }
    }
}

enum Halo {
    case working, new, question, idle

    var title: String {
        switch self {
        case .working: "En cours"
        case .new: "Nouvelle MR"
        case .question: "Question Copilot"
        case .idle: "En attente"
        }
    }
}

struct MergeRequest: Codable, Identifiable, Hashable, Sendable {
    let projectID: Int
    let iid: Int
    let title: String
    let url: URL
    let sha: String
    let target: String
    let draft: Bool

    var id: String { "\(url.host() ?? "")/\(projectID)/\(iid)" }
    var project: String {
        url.path.components(separatedBy: "/-/merge_requests/").first?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
    }
}

struct MRItem: Identifiable {
    var request: MergeRequest
    var roles: Set<Role>
    var discussions: [Discussion]? = nil
    var id: String { request.id }

    func feedback(by user: Int, role: Role) -> (status: MRStatus, version: String?) {
        guard !request.draft else { return (.waiting, nil) }
        guard let discussions else {
            return role == .reviewer ? (.todo, request.sha) : (.waiting, nil)
        }
        let notes = discussions.flatMap(\.notes).filter { !$0.system }
        if role == .assignee {
            let pending = notes.filter { $0.author.id != user && $0.resolvable == true && $0.resolved != true }
            guard !pending.isEmpty else { return (.waiting, nil) }
            return (.todo, request.sha + ":" + pending.map(\.id).sorted().map(String.init).joined(separator: ","))
        }
        let reviews = notes.filter { $0.author.id == user && $0.resolvable == true }
        guard !reviews.isEmpty else { return (.todo, request.sha) }
        let currentReview = reviews.filter { $0.position?.headSHA == request.sha && $0.resolved != true }
        let corrected = currentReview.isEmpty && reviews.contains {
            $0.resolved == true || ($0.position?.headSHA.map { $0 != request.sha } ?? false)
        }
        return corrected ? (.verify, request.sha + ":verify") : (.sent, nil)
    }
}

struct Discussion: Decodable, Sendable {
    struct Note: Decodable, Sendable {
        struct Author: Decodable, Sendable { let id: Int; let username: String }
        struct Position: Decodable, Sendable {
            let headSHA: String?
            enum CodingKeys: String, CodingKey { case headSHA = "head_sha" }
        }
        let id: Int
        let author: Author
        let body: String
        let system: Bool
        let resolvable: Bool?
        let resolved: Bool?
        let position: Position?
    }
    let id: String
    let notes: [Note]
}

struct JobRecord: Codable {
    let version: String
    let session: UUID
    var status: MRStatus
    var folder: URL?
    var message: String?
    var directory: URL?
}

struct LocalFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
