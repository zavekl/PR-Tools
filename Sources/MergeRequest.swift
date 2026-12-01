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
    case todo, running, question, sent, verify, waiting, error, readyToApprove, changesRequested

    var title: String {
        switch self {
        case .todo: "À faire"
        case .running: "En cours"
        case .question: "Question en attente"
        case .sent: "Retour envoyé"
        case .verify: "À toi de vérifier"
        case .waiting: "En attente"
        case .error: "Action requise"
        case .readyToApprove: "À valider dans GitLab"
        case .changesRequested: "Modifications demandées"
        }
    }
}

enum Halo {
    case working, new, feedback, question, idle, approval

    var title: String {
        switch self {
        case .working: "En cours"
        case .new: "Nouvelle MR"
        case .feedback: "Retours à traiter"
        case .question: "Question Copilot"
        case .idle: "En attente"
        case .approval: "À valider"
        }
    }
}

enum MRNotification: Equatable {
    case review
    case feedback(Int)

    var key: String {
        switch self {
        case .review: Role.reviewer.rawValue
        case let .feedback(id): "assignee-feedback:\(id)"
        }
    }

    var isFeedback: Bool {
        if case .feedback = self { return true }
        return false
    }
}

enum MRSection: String, CaseIterable {
    case reviewer, assignee, drafts

    var role: Role? { Role(rawValue: rawValue) }
    var title: String { role?.title ?? "Drafts" }
    var icon: String { role?.icon ?? "doc.badge.ellipsis" }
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
        if role == .assignee {
            let pending = assigneeFeedback(by: user)
            guard !pending.isEmpty else { return (.waiting, nil) }
            return (.todo, request.sha + ":" + pending.map(\.id).sorted().map(String.init).joined(separator: ","))
        }
        let notes = discussions.flatMap(\.notes).filter { !$0.system }
        let reviews = notes.filter { $0.author.id == user && $0.resolvable == true }
        guard !reviews.isEmpty else { return (.todo, request.sha) }
        let currentReview = reviews.filter { $0.position?.headSHA == request.sha && $0.resolved != true }
        let corrected = currentReview.isEmpty && reviews.contains {
            $0.resolved == true || ($0.position?.headSHA.map { $0 != request.sha } ?? false)
        }
        return corrected ? (.verify, request.sha + ":verify") : (.sent, nil)
    }

    func notifications(for user: Int, assigneeNeedsAction: Bool) -> [MRNotification] {
        var result: [MRNotification] = roles.contains(.reviewer) ? [.review] : []
        if roles.contains(.assignee), !request.draft, assigneeNeedsAction {
            result += assigneeFeedback(by: user).map { .feedback($0.id) }
        }
        return result
    }

    private func assigneeFeedback(by user: Int) -> [Discussion.Note] {
        (discussions ?? []).flatMap { $0.assigneeFeedback(excluding: user) }
    }
}

struct MRSections {
    let active: [MRItem]
    let drafts: [MRItem]

    init(_ items: [MRItem]) {
        active = items.filter { !$0.request.draft }
        drafts = items.filter { $0.request.draft }
    }

    func items(in section: MRSection) -> [MRItem] {
        guard let role = section.role else { return drafts }
        return active.filter { $0.roles.contains(role) }
    }

    func visibleRows(collapsed: Set<MRSection>) -> Int {
        MRSection.allCases.filter { !collapsed.contains($0) }.reduce(0) { count, section in
            count + max(section.role == nil ? 0 : 1, items(in: section).count)
        }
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

    func assigneeFeedback(excluding user: Int) -> [Note] {
        let comments = notes.filter { !$0.system }
        guard comments.first(where: { $0.resolvable == true })?.resolved != true else { return [] }
        return comments.filter { $0.author.id != user && $0.resolved != true }
    }
}

struct JobRecord: Codable {
    var version: String
    let session: UUID
    var status: MRStatus
    var folder: URL?
    var message: String?
    var directory: URL?
    var reviewTarget: MergeRequest?
    var reviewerID: Int?
    var approvalSeen: Bool?
    var copilotHost: String?
}

struct FirstReview: Decodable {
    enum Verdict: String, Decodable { case ready, changes }
    struct Finding: Decodable {
        let path: String
        let line: Int
        let detail: String
    }

    static let marker = "<!-- pr-tools:first-review -->"
    let verdict: Verdict
    let findings: [Finding]

    static func parse(_ output: String) throws -> Self {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```json\n"), text.hasSuffix("\n```") {
            text = String(text.dropFirst(8).dropLast(4))
        }
        guard let report = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
              report.findings.count <= 6,
              report.findings.allSatisfy({ $0.line > 0 && !$0.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  && !$0.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              (report.verdict == .ready) == report.findings.isEmpty else {
            throw LocalFailure("Le compte rendu Copilot est incomplet. Vérifie la MR manuellement.")
        }
        return report
    }

    var comment: String {
        let feedback = findings.map { finding in
            "- \(Self.inline(finding.path, limit: 180)) ligne \(finding.line) — \(Self.inline(finding.detail, limit: 450))"
        }.joined(separator: "\n")
        return "Première revue automatique · PR Tools\n\n\(feedback)\n\n\(Self.marker)\n\n/submit_review requested_changes"
    }

    private static func inline(_ value: String, limit: Int) -> String {
        let text = value.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(limit)
        return text.map { character in
            if character == "@" { return "＠" }
            if "\\`*_{}[]<>()#!|~".contains(character) { return "\\" + String(character) }
            return String(character)
        }.joined()
    }
}

struct LocalFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
