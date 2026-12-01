import AppKit
import SwiftUI

struct SettingsView: View {
    private enum SectionPage: String, CaseIterable, Identifiable {
        case panel, gitlab, repositories, copilot

        var id: Self { self }
        var title: String {
            switch self {
            case .panel: "Panneau"
            case .gitlab: "GitLab"
            case .repositories: "Dépôts Git"
            case .copilot: "Copilot CLI"
            }
        }
        var icon: String {
            switch self {
            case .panel: "macwindow"
            case .gitlab: "arrow.triangle.branch"
            case .repositories: "folder"
            case .copilot: "terminal"
            }
        }
    }

    @Environment(\.colorScheme) private var scheme
    @Bindable var model: WidgetModel
    @State private var page: SectionPage? = .panel
    @State private var token = ""
    @State private var server = ""
    @State private var cliPath = ""
    @State private var gitlabFeedback: String?
    @State private var cliFeedback: String?
    @State private var checkingGlab = false

    private var sample: Binding<Bool> {
        Binding(get: { model.config.example }, set: { enabled in
            model.switchSource(example: enabled)
            if !enabled { Task { await model.refresh() } }
        })
    }

    var body: some View {
        NavigationSplitView {
            List(SectionPage.allCases, selection: $page) { item in
                Label {
                    Text(item.title)
                } icon: {
                    Image(systemName: item.icon).foregroundStyle(sidebarAccent(for: item))
                }
                .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 155, ideal: 175, max: 215)
        } detail: {
            let selected = page ?? .panel
            Form {
                switch selected {
                case .panel: panelSettings
                case .gitlab: gitlabSettings
                case .repositories: repositorySettings
                case .copilot: copilotSettings
                }
            }
            .formStyle(.grouped)
            .navigationTitle(selected.title)
        }
        .tint(WidgetTheme.sage(scheme))
        .frame(minWidth: 620, minHeight: 420)
        .onAppear {
            server = model.config.server
            cliPath = model.config.cliPath
        }
        .onChange(of: cliPath) { _, value in model.config.cliPath = value.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func sidebarAccent(for item: SectionPage) -> Color {
        switch item {
        case .panel, .repositories: WidgetTheme.sage(scheme)
        case .gitlab: WidgetTheme.clay(scheme)
        case .copilot: WidgetTheme.slate(scheme)
        }
    }

    private var panelSettings: some View {
        Section("Affichage") {
            Picker("Écran", selection: $model.screenID) {
                Text("Écran principal").tag("")
                ForEach(NSScreen.screens, id: \.self) { screen in
                    Text(screen.localizedName).tag(PanelController.id(screen))
                }
            }
            Slider(value: $model.opacity, in: 0...1, step: 0.01) {
                Text("Opacité du fond · \(Int((model.opacity * 100).rounded())) %")
            } minimumValueLabel: {
                Text("0 %")
            } maximumValueLabel: {
                Text("100 %")
            }
            Picker("Raccourci global", selection: $model.shortcut) {
                ForEach(GlobalShortcut.allCases, id: \.self) { shortcut in
                    Text(shortcut.title).tag(shortcut)
                }
            }
            if let error = model.shortcutError {
                Text(error).foregroundStyle(.secondary)
            }
        }
    }

    private var gitlabSettings: some View {
        Section("Connexion") {
            Toggle("Utiliser les MR de démonstration", isOn: sample)
            TextField("Instance HTTPS", text: $server)
            Button("Utiliser ma connexion glab", action: connectGlab)
                .disabled(checkingGlab)
            if model.config.useGlab == true, !model.config.example {
                LabeledContent("Connexion GitLab", value: "glab")
            }
            SecureField("Jeton GitLab (facultatif)", text: $token)
            Button("Enregistrer et connecter", action: connect)
            if let gitlabFeedback { Text(gitlabFeedback).foregroundStyle(.secondary) }
            if let notice = model.notice, !model.config.example { Text(notice).foregroundStyle(.secondary) }
        }
    }

    private var copilotSettings: some View {
        Section("GitHub Copilot CLI") {
            TextField("Chemin de l’exécutable (facultatif)", text: $cliPath)
            TextField("Hôte GitHub Enterprise (facultatif)", text: Binding(
                get: { model.config.copilotHost ?? "" },
                set: { value in
                    let host = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    model.config.copilotHost = host.isEmpty ? nil : host
                }
            ))
            if model.config.copilotHost?.isEmpty == false, model.config.copilotEndpoint == nil {
                Text("Saisis un nom d’hôte ou une adresse HTTPS GitHub.")
                    .foregroundStyle(.secondary)
            }
            Button("Vérifier la CLI", action: verifyCLI)
            if let cliFeedback { Text(cliFeedback).foregroundStyle(.secondary) }
        }
    }

    private var repositorySettings: some View {
        let projects = model.repositoryProjects
        return Section("Clones locaux") {
            if projects.isEmpty {
                Text("Les projets de tes MR et les chemins déjà associés apparaissent ici.")
                    .foregroundStyle(.secondary)
            }
            ForEach(projects) { project in
                let path = model.config.repositories[project.id]
                VStack(alignment: .leading, spacing: 7) {
                    Text(project.name).font(.headline)
                    if let host = project.host {
                        Text(host).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(path ?? "Dossier à associer")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(path ?? "")
                        Spacer()
                        Button(path == nil ? "Choisir…" : "Modifier…") { chooseRepository(project) }
                    }
                    Toggle("Première review automatique", isOn: Binding(
                        get: { model.config.automatedProjects.contains(project.id) },
                        set: { model.setProjectAutomation($0, project: project) }
                    ))
                    .disabled(path == nil)
                }
                .padding(.vertical, 4)
            }
            if !projects.isEmpty {
                Text("L’Autopilot publie les retours bloquants sur GitLab. Les approbations sont manuelles.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func connect() {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = model.config
        candidate.server = address
        guard let endpoint = candidate.endpoint else { gitlabFeedback = "Saisis une adresse HTTPS GitLab valide."; return }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !secret.isEmpty { try Credentials.save(secret, for: endpoint) }
            guard Credentials.token(for: endpoint) != nil else {
                gitlabFeedback = "Saisis un jeton GitLab avec accès en lecture à l’API."
                return
            }
            model.connect(server: address, useGlab: false)
            token = ""
            gitlabFeedback = "Jeton enregistré dans le trousseau."
            Task { await model.refresh() }
        } catch { gitlabFeedback = error.localizedDescription }
    }

    private func connectGlab() {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = model.config
        candidate.server = address
        guard let endpoint = candidate.endpoint else { gitlabFeedback = "Saisis une adresse HTTPS GitLab valide."; return }
        checkingGlab = true
        Task {
            defer { checkingGlab = false }
            do {
                let client = try GitLab.glabClient(base: endpoint)
                _ = try await client.user()
                model.connect(server: address, useGlab: true)
                token = ""
                gitlabFeedback = "Connexion glab vérifiée."
                await model.refresh()
            } catch { gitlabFeedback = error.localizedDescription }
        }
    }

    private func verifyCLI() {
        Task {
            do {
                let executable = try Copilot.executable(model.config.cliPath)
                let result = try await Command.run(executable, ["--version"])
                cliFeedback = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                if result.code == 0 { model.setAutopilot(model.config.autopilot) }
            } catch { cliFeedback = error.localizedDescription }
        }
    }

    private func chooseRepository(_ project: RepositoryProject) {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        let existing = model.config.repositories[project.id]
        dialog.directoryURL = existing.map { URL(fileURLWithPath: $0, isDirectory: true) }
        dialog.prompt = existing == nil ? "Associer" : "Enregistrer"
        dialog.message = "Choisis le clone Git local de \(project.name)."
        dialog.begin { result in
            guard result == .OK, let url = dialog.url else { return }
            model.setRepository(url, for: project)
        }
    }
}
