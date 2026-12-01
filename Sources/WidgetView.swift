import AppKit
import SwiftUI

private struct WidgetMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private func tone(_ light: UInt32, _ dark: UInt32, _ scheme: ColorScheme) -> Color {
    let rgb = scheme == .dark ? dark : light
    return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}

private extension MRStatus {
    func ink(_ scheme: ColorScheme) -> Color {
        switch self {
        case .todo: tone(0x7d450f, 0xf2bc82, scheme)
        case .running: tone(0x2d5278, 0xb1d1ef, scheme)
        case .question, .error: tone(0x853040, 0xffb1bd, scheme)
        case .sent: tone(0x305744, 0xb4d5c0, scheme)
        case .verify: tone(0x67396b, 0xe9c5ed, scheme)
        case .waiting: tone(0x53504a, 0xcac3b9, scheme)
        }
    }

    func fill(_ scheme: ColorScheme) -> Color {
        switch self {
        case .todo: tone(0xf9e1c4, 0x432f21, scheme)
        case .running: tone(0xdae9f9, 0x23374b, scheme)
        case .question, .error: tone(0xf9dce0, 0x48292f, scheme)
        case .sent: tone(0xdcecdf, 0x283c33, scheme)
        case .verify: tone(0xecdff2, 0x402d49, scheme)
        case .waiting: tone(0xebe8e3, 0x373531, scheme)
        }
    }
}

private struct WidgetHalo: View {
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let halo: Halo
    let radius: Double

    var body: some View {
        if halo != .idle {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                let color = switch halo {
                case .working: tone(0x307fe1, 0x63afff, scheme)
                case .new: tone(0xd27623, 0xffae5e, scheme)
                case .question: tone(0xd8475b, 0xff7388, scheme)
                case .idle: Color.clear
                }
                let phase = context.date.timeIntervalSinceReferenceDate * 2 * .pi / 4.5
                let intensity = reduceMotion ? 0.75 : 0.39 + 0.61 * (1 + sin(phase)) / 2
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(color, lineWidth: 2)
                    .shadow(color: color.opacity(0.9), radius: 5)
                    .shadow(color: color.opacity(0.75), radius: 10)
                    .opacity(intensity)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct WidgetView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var roleChoice: String?
    let model: WidgetModel
    let expanded: Bool
    let maxHeight: Double
    let toggle: () -> Void
    let pin: () -> Void
    let settings: () -> Void

    private var radius: Double { expanded ? 25 : 30 }
    private var sage: Color { tone(0x3c5a4b, 0xb5cbbd, scheme) }
    private var foreground: Color { tone(0x292622, 0xf5f2ea, scheme) }
    private var muted: Color { tone(0x514b44, 0xd6cfc4, scheme) }

    var body: some View {
        Group {
            if expanded { panel.frame(width: 388) }
            else { capsule.fixedSize() }
        }
        .foregroundStyle(foreground)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .background {
            let shape = RoundedRectangle(cornerRadius: radius)
            shape.fill(tone(0xf6f1e9, 0x191714, scheme).opacity(model.opacity))
                .background {
                    WidgetMaterial().clipShape(shape).opacity(0.22)
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(foreground.opacity(0.13), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay { WidgetHalo(halo: model.halo, radius: radius) }
        .padding(14)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(sage)
                    .frame(width: 24, height: 24)
                    .background(sage.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                Text("PR Tools").font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer(minLength: 3)
                modePicker
                iconButton(model.pinned ? "pin.fill" : "pin", model.pinned ? "Désépingler" : "Épingler", action: pin)
                if !model.pinned { iconButton("chevron.up", "Replier le widget", action: toggle) }
            }
            if model.items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.refreshing ? "Chargement GitLab…" : "Aucune MR à afficher")
                    if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(muted) }
                    Button("Réglages GitLab", action: settings)
                }
                .padding(10)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(Role.allCases, id: \.self) { role in
                            section(role)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: listHeight)
                .scrollIndicators(.automatic)
            }
            if !model.items.isEmpty, let notice = model.notice {
                Text(notice).font(.caption).foregroundStyle(muted).lineLimit(2)
            }
            HStack(spacing: 8) {
                if model.config.example { Text("Démonstration").foregroundStyle(muted) }
                if model.unreadCount > 0 {
                    Button("Marquer comme vues", action: model.markSeen)
                        .buttonStyle(.plain)
                        .foregroundStyle(sage)
                }
                Spacer()
                iconButton(model.refreshing ? "hourglass" : "arrow.clockwise", "Actualiser GitLab") { Task { await model.refresh() } }
                iconButton("gearshape", "Réglages", action: settings)
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .padding(14)
    }

    private var listHeight: Double {
        let total = model.items.reduce(0) { $0 + $1.roles.count }
        return max(84, min(Double(total * 51 + 42), maxHeight - 133))
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { automated in
                Button {
                    model.setAutopilot(automated)
                } label: {
                    Text(automated ? "Autopilot" : "Manuel")
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(sage.opacity(model.config.autopilot == automated ? 0.23 : 0), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.config.autopilot == automated ? .isSelected : [])
            }
        }
        .padding(2)
        .background(foreground.opacity(0.09), in: Capsule())
    }

    private func section(_ role: Role) -> some View {
        let list = model.items.filter { $0.roles.contains(role) }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: role.icon)
                Text(role.title).fontWeight(.bold)
                Text(String(list.count)).foregroundStyle(muted)
            }
            .padding(.horizontal, 4)
            .foregroundStyle(sage)
            .accessibilityAddTraits(.isHeader)
            if list.isEmpty {
                Text("En attente").foregroundStyle(muted).padding(.horizontal, 5)
            }
            ForEach(list) { item in card(item, role: role) }
        }
    }

    private func card(_ item: MRItem, role: Role) -> some View {
        let status = model.status(item, role)
        let ink = status.ink(scheme)
        let selection = item.id + "/" + role.rawValue
        return HStack(spacing: 4) {
            Button {
                if item.roles.count == 2, status != .question, status != .running { roleChoice = selection }
                else { model.start(item, role: role) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: role.icon).foregroundStyle(ink)
                        .frame(width: 27, height: 27)
                        .background(ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.request.title).fontWeight(.bold).lineLimit(2)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 7) { mrReference(item); Text(status.title).foregroundStyle(ink).fontWeight(.bold) }
                            VStack(alignment: .leading, spacing: 1) { mrReference(item); Text(status.title).foregroundStyle(ink).fontWeight(.bold) }
                        }
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                    }
                    Spacer(minLength: 0)
                }
                .padding(4)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.jobMessage(item, role: role) ?? role.action)
            .contextMenu {
                if role == .reviewer {
                    Button("Marquer le retour comme envoyé") { model.recordManualFeedback(item, role: role) }
                }
                if let result = model.resultURL(item, role) {
                    Button("Ouvrir le compte rendu") { NSWorkspace.shared.open(result) }
                }
                if let folder = model.worktree(item, role: role) {
                    Button("Ouvrir le worktree") { NSWorkspace.shared.open(folder) }
                }
            }

            if status == .question { chat { model.openChat(item, role: role) } }
            iconButton("arrow.up.right", "Ouvrir la MR dans GitLab") {
                if !model.config.example, item.request.url.scheme == "https" { NSWorkspace.shared.open(item.request.url) }
            }
        }
        .padding(4)
        .background(status.fill(scheme).opacity(0.82), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(ink.opacity(0.17), lineWidth: 1).allowsHitTesting(false)
        }
        .confirmationDialog("Choisir le traitement", isPresented: Binding(
            get: { roleChoice == selection },
            set: { if !$0 { roleChoice = nil } }
        ), titleVisibility: .visible) {
            ForEach(Role.allCases, id: \.self) { actionRole in
                Button(actionRole.action) { model.start(item, role: actionRole); roleChoice = nil }
            }
        }
    }

    private func mrReference(_ item: MRItem) -> some View {
        let names = ["app-macos": "App macOS", "api": "API", "checkout": "Checkout"]
        let project = model.config.example ? names[item.request.project, default: item.request.project] : item.request.project
        return Text("\(project) !\(item.request.iid)\(item.roles.count == 2 ? " · Reviewer + Assigné" : "")")
            .foregroundStyle(muted).lineLimit(1)
    }

    private var capsule: some View {
        HStack(spacing: 5) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 19, height: 19)
                        .background(foreground.opacity(0.1), in: Circle())
                    Text("PR Tools").fontWeight(.bold)
                    Text(String(model.items.count)).monospacedDigit()
                    Text(model.halo.title)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(haloLabel)
                }
                .padding(.horizontal, 5)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Déplier PR Tools")
            .accessibilityValue("\(model.items.count) MR, \(model.halo.title)")
            .help("Déplier PR Tools · \(model.shortcut.title)")
            if let (item, role) = model.firstQuestion { chat { model.openChat(item, role: role) } }
        }
        .padding(5)
    }

    private var haloLabel: Color {
        switch model.halo {
        case .working: MRStatus.running.ink(scheme)
        case .new: MRStatus.todo.ink(scheme)
        case .question: MRStatus.question.ink(scheme)
        case .idle: muted
        }
    }

    private func chat(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Chat", systemImage: "terminal")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .padding(.horizontal, 8).frame(height: 31)
                .foregroundStyle(tone(0xffffff, 0x34131b, scheme))
                .background(tone(0x922f42, 0xf8a5ae, scheme), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Ouvrir la question dans Terminal")
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 25, height: 25)
                .background(foreground.opacity(0.09), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}
