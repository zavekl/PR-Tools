import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var model: WidgetModel
    @State private var token = ""
    @State private var server = ""
    @State private var cliPath = ""
    @State private var feedback: String?

    private var sample: Binding<Bool> {
        Binding(get: { model.config.example }, set: { enabled in
            model.switchSource(example: enabled)
            if !enabled { Task { await model.refresh() } }
        })
    }

    private var projects: [MRItem] {
        var found: Set<String> = []
        return model.items.filter { found.insert(model.config.projectKey($0.request)).inserted }
    }

    var body: some View {
        Form {
            Section("Panneau") {
                Picker("Écran", selection: $model.screenID) {
                    Text("Écran principal").tag("")
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        Text(screen.localizedName).tag(PanelController.id(screen))
                    }
                }
                Slider(value: $model.opacity, in: 0.45...0.9) {
                    Text("Opacité · \(Int(model.opacity * 100)) %")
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
            Section("GitLab") {
                Toggle("Utiliser les MR de démonstration", isOn: sample)
                TextField("Instance HTTPS", text: $server)
                SecureField("Jeton GitLab de lecture", text: $token)
                Button("Enregistrer et connecter", action: connect)
                if let feedback { Text(feedback).foregroundStyle(.secondary) }
                if let notice = model.notice, !model.config.example { Text(notice).foregroundStyle(.secondary) }
            }
            Section("GitHub Copilot CLI") {
                TextField("Chemin de l’exécutable (facultatif)", text: $cliPath)
                Button("Vérifier la CLI", action: verifyCLI)
            }
            if !model.config.example, !projects.isEmpty {
                Section("Dépôts Git") {
                    ForEach(projects) { item in
                        let key = model.config.projectKey(item.request)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.request.project).font(.headline)
                            HStack {
                                Text(model.config.repositories[key] ?? "Dépôt Git local à associer")
                                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Choisir…") { chooseRepository(item) }
                            }
                            Toggle("Autopilot local sur ce dépôt", isOn: Binding(
                                get: { model.config.automatedProjects.contains(key) },
                                set: { model.setProjectAutomation($0, item: item) }
                            ))
                            .disabled(model.config.repositories[key] == nil)
                        }
                    }
                    Text("Les comptes rendus et correctifs restent locaux. La publication sur GitLab est manuelle.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(12)
        .frame(minWidth: 475, minHeight: 420)
        .onAppear {
            server = model.config.server
            cliPath = model.config.cliPath
        }
        .onChange(of: cliPath) { _, value in model.config.cliPath = value.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func connect() {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = model.config
        candidate.server = address
        guard let endpoint = candidate.endpoint else { feedback = "Saisis une adresse HTTPS GitLab valide."; return }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !secret.isEmpty { try Credentials.save(secret, for: endpoint) }
            guard Credentials.token(for: endpoint) != nil else {
                feedback = "Saisis un jeton GitLab avec accès en lecture à l’API."
                return
            }
            if model.config.server != address {
                model.switchSource(example: true)
                model.config.server = address
            }
            model.switchSource(example: false)
            token = ""
            feedback = "Jeton enregistré dans le trousseau."
            Task { await model.refresh() }
        } catch { feedback = error.localizedDescription }
    }

    private func verifyCLI() {
        Task {
            do {
                let executable = try Copilot.executable(model.config.cliPath)
                let result = try await Command.run(executable, ["--version"])
                feedback = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                if result.code == 0 { model.setAutopilot(model.config.autopilot) }
            } catch { feedback = error.localizedDescription }
        }
    }

    private func chooseRepository(_ item: MRItem) {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.prompt = "Associer"
        dialog.message = "Choisis le clone Git local de \(item.request.project)."
        dialog.begin { result in
            guard result == .OK, let url = dialog.url else { return }
            model.setRepository(url, for: item)
        }
    }
}
