import AppKit
import Observation

@MainActor
@Observable
final class WidgetModel {
    private static let configKey = "configuration.v1"
    private static let jobsKey = "jobs.v1"
    private static let seenKey = "seen.v1"
    private static let attemptedKey = "attempted.v1"
    private static let unreadKey = "unread.v1"

    var config: Configuration {
        didSet { if let data = try? JSONEncoder().encode(config) { defaults.set(data, forKey: Self.configKey) } }
    }
    var items: [MRItem] = []
    var refreshing = false
    var notice: String?
    var shortcutError: String?
    var shortcut: GlobalShortcut { didSet { defaults.set(shortcut.rawValue, forKey: "shortcut") } }
    var pinned: Bool { didSet { defaults.set(pinned, forKey: "pinned") } }
    var screenID: String { didSet { defaults.set(screenID, forKey: "screenID") } }
    var opacity: Double { didSet { defaults.set(opacity, forKey: "opacity") } }

    private let defaults: UserDefaults
    private var user = 0
    private var jobs: [String: JobRecord] {
        didSet { if let data = try? JSONEncoder().encode(jobs) { defaults.set(data, forKey: Self.jobsKey) } }
    }
    private var seen: Set<String> { didSet { defaults.set(Array(seen), forKey: Self.seenKey) } }
    private var attempted: Set<String> { didSet { defaults.set(Array(attempted), forKey: Self.attemptedKey) } }
    private var unread: Set<String> {
        didSet { if !config.example { defaults.set(Array(unread), forKey: Self.unreadKey) } }
    }
    private var generation = UUID()
    private var loadingContext = false
    private var activeID: String?
    private var terminalSessions: Set<UUID> = []
    private var demoJobs: [String: MRStatus] = [:]
    private var demoQuestionCleared = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        config = defaults.data(forKey: Self.configKey).flatMap { try? JSONDecoder().decode(Configuration.self, from: $0) } ?? Configuration()
        jobs = defaults.data(forKey: Self.jobsKey).flatMap { try? JSONDecoder().decode([String: JobRecord].self, from: $0) } ?? [:]
        seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        attempted = Set(defaults.stringArray(forKey: Self.attemptedKey) ?? [])
        unread = Set(defaults.stringArray(forKey: Self.unreadKey) ?? [])
        shortcut = defaults.string(forKey: "shortcut").flatMap(GlobalShortcut.init(rawValue:)) ?? .controlShiftM
        pinned = defaults.bool(forKey: "pinned")
        screenID = defaults.string(forKey: "screenID") ?? ""
        opacity = defaults.object(forKey: "opacity") == nil ? 0.55 : min(0.9, max(0.45, defaults.double(forKey: "opacity")))
        for key in Array(jobs.keys) where jobs[key]?.status == .running {
            jobs[key]?.status = .error
            jobs[key]?.message = "L’exécution a été interrompue. Clique sur la MR pour réessayer."
        }
        if config.example { loadExample() }
    }

    var halo: Halo {
        if firstQuestion != nil { return .question }
        if !unread.isEmpty { return .new }
        if items.contains(where: { item in item.roles.contains { status(item, $0) == .running } }) { return .working }
        return .idle
    }

    var firstQuestion: (MRItem, Role)? {
        for item in items {
            if let role = Role.allCases.first(where: { item.roles.contains($0) && status(item, $0) == .question }) {
                return (item, role)
            }
        }
        return nil
    }

    var unreadCount: Int { unread.count }

    func status(_ item: MRItem, _ role: Role) -> MRStatus {
        if config.example { return demoJobs[key(item, role)] ?? .waiting }
        let feedback = item.feedback(by: user, role: role)
        guard let job = jobs[key(item, role)] else { return feedback.status }
        if job.status == .running || job.status == .question { return job.status }
        if job.status == .sent && job.version != item.request.sha { return .verify }
        if job.version == feedback.version || job.version == item.request.sha {
            if job.status == .sent && feedback.status == .verify { return .verify }
            return job.status
        }
        return feedback.status
    }

    func resultURL(_ item: MRItem, _ role: Role) -> URL? {
        guard !config.example, let directory = jobs[key(item, role)]?.directory else { return nil }
        let result = directory.appending(path: "resultat.md")
        return FileManager.default.fileExists(atPath: result.path) ? result : nil
    }

    func worktree(_ item: MRItem, role: Role) -> URL? { config.example ? nil : jobs[key(item, role)]?.folder }

    func jobMessage(_ item: MRItem, role: Role) -> String? {
        config.example ? nil : jobs[key(item, role)]?.message
    }

    func markSeen() { unread = [] }

    func recordManualFeedback(_ item: MRItem, role: Role) {
        let id = key(item, role)
        if config.example { demoJobs[id] = .sent; return }
        guard status(item, role) != .running, status(item, role) != .question else { return }
        jobs[id] = .init(version: item.request.sha, session: UUID(), status: .sent)
    }

    func switchSource(example: Bool) {
        guard config.example != example else { return }
        generation = UUID()
        config.example = example
        items = []
        unread = example ? [] : Set(defaults.stringArray(forKey: Self.unreadKey) ?? [])
        notice = nil
        if example { loadExample() }
    }

    func refresh() async {
        guard !config.example, !refreshing else { return }
        guard let gitlab = client() else { return }
        let current = generation
        let server = config.server
        refreshing = true
        defer { refreshing = false }
        do {
            async let identity = gitlab.user()
            async let reviewing = gitlab.requests(.reviewer)
            async let assigned = gitlab.requests(.assignee)
            let (userID, review, own) = try await (identity, reviewing, assigned)
            var found: [String: MRItem] = [:]
            for (role, requests) in [(Role.reviewer, review), (.assignee, own)] {
                for request in requests {
                    if found[request.id] == nil { found[request.id] = MRItem(request: request, roles: []) }
                    found[request.id]?.roles.insert(role)
                }
            }
            guard current == generation, !config.example, server == config.server else { return }
            user = userID
            let previous = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let seenNow = Set(found.values.flatMap { item in
                item.roles.map { "\(server)|\(userID)|\(item.id)|\($0.rawValue)" }
            })
            unread = unread.intersection(seenNow).union(seenNow.subtracting(seen))
            seen.formUnion(seenNow)
            items = found.values.map { item in
                var item = item
                if let old = previous[item.id], old.request.sha == item.request.sha { item.discussions = old.discussions }
                return item
            }.sorted { $0.request.title.localizedStandardCompare($1.request.title) == .orderedAscending }
            notice = nil
            try await refreshDiscussions(gitlab, current: current, server: server)
            startNextIfNeeded()
        } catch {
            if current == generation, !config.example, server == config.server {
                notice = error.localizedDescription
            }
        }
    }

    private func refreshDiscussions(_ gitlab: GitLab, current: UUID, server: String) async throws {
        for item in items {
            guard current == generation, !config.example, server == config.server else { return }
            let discussions = try await gitlab.discussions(item.request)
            guard current == generation, !config.example, server == config.server else { return }
            if let position = items.firstIndex(where: { $0.id == item.id && $0.request.sha == item.request.sha }) {
                items[position].discussions = discussions
            }
        }
    }

    func setAutopilot(_ enabled: Bool) {
        config.autopilot = enabled
        startNextIfNeeded()
    }

    func setRepository(_ url: URL, for item: MRItem) {
        config.repositories[config.projectKey(item.request)] = url.path
        startNextIfNeeded()
    }

    func setProjectAutomation(_ enabled: Bool, item: MRItem) {
        let project = config.projectKey(item.request)
        if enabled { config.automatedProjects.insert(project) }
        else { config.automatedProjects.remove(project) }
        startNextIfNeeded()
    }

    private func startNextIfNeeded() {
        guard config.autopilot, !config.example, activeID == nil, !loadingContext, terminalSessions.isEmpty,
              (try? Copilot.executable(config.cliPath)) != nil else { return }
        for item in items {
            let project = config.projectKey(item.request)
            guard item.discussions != nil, config.automatedProjects.contains(project), config.repositories[project] != nil,
                  !item.roles.contains(where: { status(item, $0) == .question }) else { continue }
            for role in [Role.assignee, .reviewer] where item.roles.contains(role) {
                guard status(item, role) == .todo,
                      let version = item.feedback(by: user, role: role).version,
                      !attempted.contains(key(item, role) + ":" + version) else { continue }
                start(item, role: role)
                return
            }
        }
    }

    func start(_ item: MRItem, role: Role) {
        let id = key(item, role)
        switch status(item, role) {
        case .running: return
        case .question: openChat(item, role: role); return
        case .sent: notice = "Retour envoyé. La MR attend un correctif."; return
        default: break
        }
        if config.example {
            demoJobs[id] = .running
            Task {
                try? await Task.sleep(for: .seconds(2))
                demoJobs[id] = .verify
            }
            return
        }
        guard activeID == nil, !loadingContext else { notice = "Un autre traitement est en cours."; return }
        if item.roles.contains(where: { $0 != role && status(item, $0) == .question }) {
            notice = "Réponds d’abord à la question de Copilot sur cette MR."
            return
        }
        guard let gitlab = client() else { return }
        let project = config.projectKey(item.request)
        guard let path = config.repositories[project] else {
            notice = "Associe le dépôt Git local de \(item.request.project) dans Réglages."
            return
        }
        let executable: URL
        do { executable = try Copilot.executable(config.cliPath) }
        catch { notice = error.localizedDescription; return }
        let userID = user
        loadingContext = true
        activeID = id
        notice = nil
        let version = item.feedback(by: userID, role: role).version ?? item.request.sha
        let session = UUID()
        let record = JobRecord(version: version, session: session, status: .running)
        jobs[id] = record
        attempted.insert(id + ":" + version)
        Task {
            defer {
                loadingContext = false
                activeID = nil
                startNextIfNeeded()
            }
            do {
                let discussions = try await gitlab.discussions(item.request)
                let directory = try jobDirectory(session)
                let (folder, base) = try await Copilot.prepare(item.request, repository: URL(fileURLWithPath: path), directory: directory)
                jobs[id]?.folder = folder
                jobs[id]?.directory = directory
                guard let running = jobs[id] else { return }
                let outcome = try await Copilot.run(executable: executable, role: role, record: running, request: item.request,
                                                    base: base, discussions: discussions, user: userID)
                switch outcome {
                case let .draft(text):
                    jobs[id]?.status = .verify
                    jobs[id]?.message = text
                case let .question(question):
                    jobs[id]?.status = .question
                    jobs[id]?.message = question
                }
            } catch {
                jobs[id]?.status = .error
                jobs[id]?.message = error.localizedDescription
                notice = error.localizedDescription
            }
        }
    }

    func openChat(_ item: MRItem, role: Role) {
        if config.example { openDemoChat(item, role: role); return }
        let id = key(item, role)
        guard let record = jobs[id], record.status == .question else { return }
        guard !terminalSessions.contains(record.session) else {
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.Terminal" }?.activate()
            return
        }
        do {
            let script = try Copilot.terminal(executable: Copilot.executable(config.cliPath), role: role, record: record)
            terminalSessions.insert(record.session)
            openInTerminal(script) { [weak self] error in
                if let error {
                    self?.terminalSessions.remove(record.session)
                    self?.notice = error.localizedDescription
                }
            }
        } catch { notice = error.localizedDescription }
    }

    func checkTerminal() {
        for (key, job) in jobs where [.question, .running, .error].contains(job.status) {
            guard let directory = job.directory else { continue }
            let running = directory.appending(path: "terminal-running")
            let marker = directory.appending(path: "terminal-status")
            if terminalSessions.contains(job.session), FileManager.default.fileExists(atPath: running.path), job.status == .question {
                jobs[key]?.status = .running
            }
            guard let code = try? String(contentsOf: marker, encoding: .utf8),
                  let exit = Int(code.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            terminalSessions.remove(job.session)
            let output = directory.appending(path: "terminal-resultat.md")
            if exit == 0, let text = try? String(contentsOf: output, encoding: .utf8) {
                switch Copilot.outcome(text) {
                case let .draft(draft):
                    try? text.write(to: directory.appending(path: "resultat.md"), atomically: true, encoding: .utf8)
                    jobs[key]?.status = .verify
                    jobs[key]?.message = draft
                case let .question(question):
                    jobs[key]?.status = .question
                    jobs[key]?.message = question
                }
            } else if exit == 130 {
                jobs[key]?.status = .question
            } else {
                jobs[key]?.status = .error
                jobs[key]?.message = "La reprise Copilot a échoué (code \(exit))."
            }
            try? FileManager.default.removeItem(at: marker)
            try? FileManager.default.removeItem(at: running)
            startNextIfNeeded()
        }
        if let file = demoTerminalMarker, FileManager.default.fileExists(atPath: file.path) {
            demoTerminalMarker = nil
            demoQuestionCleared = true
            if config.example, let item = items.first(where: { $0.request.iid == 17 }) { demoJobs[key(item, .assignee)] = .verify }
        }
    }

    private func openInTerminal(_ script: URL, completion: @escaping @MainActor (Error?) -> Void) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            completion(LocalFailure("Terminal est introuvable."))
            return
        }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            Task { @MainActor in completion(error) }
        }
    }

    private func client() -> GitLab? {
        guard let endpoint = config.endpoint, let token = Credentials.token(for: endpoint), !token.isEmpty else {
            notice = "Configure l’instance GitLab et un jeton de lecture dans Réglages."
            return nil
        }
        return GitLab(base: endpoint, token: token)
    }

    private func key(_ item: MRItem, _ role: Role) -> String {
        "\(config.example ? "demo" : config.server)|\(item.id)|\(role.rawValue)"
    }

    private func jobDirectory(_ session: UUID) throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = root.appending(path: "PR Tools/jobs/\(session.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return directory
    }

    private var demoTerminalMarker: URL?

    private func openDemoChat(_ item: MRItem, role: Role) {
        guard demoTerminalMarker == nil else {
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.Terminal" }?.activate()
            return
        }
        do {
            let directory = try jobDirectory(UUID())
            let script = directory.appending(path: "Question de démonstration.command")
            let marker = directory.appending(path: "demo-answer")
            let contents = """
            #!/bin/zsh
            cd -- "${0:A:h}" || exit 1
            /usr/bin/printf '%s\\n' 'PR Tools · Démonstration · App macOS !17' 'Faut-il conserver le cache entre deux lancements ?'
            IFS= read -r 'answer?Ta réponse : ' || exit 1
            /usr/bin/printf '%s\\n' "$answer" > demo-answer
            /usr/bin/printf '%s\\n' 'Réponse reçue. Le widget passe à « À toi de vérifier ».'
            """
            try contents.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            demoTerminalMarker = marker
            openInTerminal(script) { [weak self] error in
                if let error { self?.demoTerminalMarker = nil; self?.notice = error.localizedDescription }
            }
        } catch { notice = error.localizedDescription }
    }

    private func loadExample() {
        let examples: [(String, String, Int, [(Role, MRStatus)])] = [
            ("App macOS", "Rétablir la recherche hors ligne", 17, [(.reviewer, .waiting), (.assignee, demoQuestionCleared ? .verify : .question)]),
            ("API", "Corriger le cache des profils", 42, [(.reviewer, .todo)]),
            ("App macOS", "Stabiliser la reconnexion", 54, [(.reviewer, .verify)]),
            ("API", "Simplifier les permissions", 29, [(.reviewer, .sent)]),
            ("Checkout", "Ajuster les tests de paiement", 64, [(.assignee, .running)]),
            ("API", "Mettre à jour la pagination", 38, [(.assignee, .todo)])
        ]
        items = examples.enumerated().map { index, entry in
            let slug = entry.0.lowercased().replacingOccurrences(of: " ", with: "-")
            let url = URL(string: "https://gitlab.example/\(slug)/-/merge_requests/\(entry.2)")!
            let request = MergeRequest(projectID: index + 1, iid: entry.2, title: entry.1, url: url, sha: "demo", target: "main", draft: false)
            let item = MRItem(request: request, roles: Set(entry.3.map(\.0)))
            for (role, status) in entry.3 { demoJobs[key(item, role)] = status }
            return item
        }
        unread = ["demo/42"]
    }
}
