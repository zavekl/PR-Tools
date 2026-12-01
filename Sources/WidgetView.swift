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

enum WidgetTheme {
    static func sage(_ scheme: ColorScheme) -> Color { tone(0x235444, 0xb5dac5, scheme) }
    static func slate(_ scheme: ColorScheme) -> Color { tone(0x275873, 0xb8dbf3, scheme) }
    static func clay(_ scheme: ColorScheme) -> Color { tone(0x754622, 0xf0c6a5, scheme) }

    static func glass(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: tone(0xcce6d5, 0x263e34, scheme), location: 0),
            .init(color: tone(0xf6f0dc, 0x3a3b2e, scheme), location: 0.49),
            .init(color: tone(0xebd2b4, 0x43332a, scheme), location: 1)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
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
        case .readyToApprove: tone(0x19513e, 0xaaf2c9, scheme)
        case .changesRequested: tone(0x813a27, 0xffba9b, scheme)
        }
    }

    func fill(_ scheme: ColorScheme) -> Color {
        switch self {
        case .todo: tone(0xf7d49e, 0x56391f, scheme)
        case .running: tone(0xc2dcf5, 0x243f5b, scheme)
        case .question, .error: tone(0xf7c7d0, 0x60303e, scheme)
        case .sent: tone(0xc2e6cf, 0x294a3a, scheme)
        case .verify: tone(0xe0caf3, 0x4e3560, scheme)
        case .waiting: tone(0xeae3d8, 0x423e37, scheme)
        case .readyToApprove: tone(0xbdeace, 0x26513d, scheme)
        case .changesRequested: tone(0xf5c4aa, 0x61392d, scheme)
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
                case .new, .feedback: tone(0xd27623, 0xffae5e, scheme)
                case .question: tone(0xd8475b, 0xff7388, scheme)
                case .approval: tone(0x28a169, 0x6aeba9, scheme)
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
    private var sage: Color { WidgetTheme.sage(scheme) }
    private var slate: Color { WidgetTheme.slate(scheme) }
    private var foreground: Color { tone(0x2d2924, 0xf5f0e9, scheme) }
    private var muted: Color { tone(0x514b44, 0xdcd2c7, scheme) }

    var body: some View {
        let summary = model.summary(minimal: !expanded)
        Group {
            if expanded { panel.frame(width: 388) }
            else { capsule(summary).fixedSize() }
        }
        .foregroundStyle(foreground)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .background {
            let shape = RoundedRectangle(cornerRadius: radius)
            shape.fill(WidgetTheme.glass(scheme))
                .opacity(model.opacity)
                .background {
                    WidgetMaterial().clipShape(shape).opacity(model.opacity * 0.36)
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(
                    LinearGradient(colors: [sage.opacity(0.30), slate.opacity(0.34)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                )
                .opacity(min(1, model.opacity / 0.55))
                .allowsHitTesting(false)
        }
        .overlay { WidgetHalo(halo: summary.halo, radius: radius) }
        .padding(14)
    }

    private var panel: some View {
        let sections = MRSections(model.items)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(sage)
                    .frame(width: 24, height: 24)
                    .background(sage.opacity(0.19), in: RoundedRectangle(cornerRadius: 8))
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
                        ForEach(MRSection.allCases, id: \.self) { category in
                            section(category, items: sections.items(in: category))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: listHeight(sections))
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

    private func listHeight(_ sections: MRSections) -> Double {
        let rows = sections.visibleRows(collapsed: model.collapsedSections)
        return max(94, min(Double(rows * 53 + 94), maxHeight - 133))
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { automated in
                let selected = model.config.autopilot == automated
                Button {
                    model.setAutopilot(automated)
                } label: {
                    Text(automated ? "Autopilot" : "Manuel")
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .foregroundStyle(selected ? sage : foreground)
                        .background(sage.opacity(selected ? 0.20 : 0), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(slate.opacity(0.09), in: Capsule())
    }

    private func section(_ category: MRSection, items: [MRItem]) -> some View {
        let opened = !model.collapsedSections.contains(category)
        let accent = switch category {
        case .reviewer: slate
        case .assignee: sage
        case .drafts: WidgetTheme.clay(scheme)
        }
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                model.toggleSection(category)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: category.icon)
                    Text(category.title).fontWeight(.bold)
                    Text(String(items.count))
                        .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(accent.opacity(0.17), in: Capsule())
                    Spacer(minLength: 4)
                    Image(systemName: opened ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 5)
                .frame(minHeight: 24)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .accessibilityLabel("\(category.title), \(items.count) MR")
            .accessibilityValue(opened ? "Dépliée" : "Repliée")
            .accessibilityAddTraits(.isHeader)
            if opened {
                if items.isEmpty, category.role != nil {
                    Text("En attente").foregroundStyle(muted).padding(.horizontal, 5)
                }
                ForEach(items) { item in
                    if let role = category.role ?? Role.allCases.first(where: { item.roles.contains($0) }) {
                        card(item, role: role)
                    }
                }
            }
        }
    }

    private func card(_ item: MRItem, role: Role) -> some View {
        let status = model.status(item, role)
        let statusTitle = item.request.draft && status == .waiting ? "Draft" : status.title
        let ink = status.ink(scheme)
        let selection = item.id + "/" + role.rawValue
        return HStack(spacing: 4) {
            Button {
                if status == .readyToApprove { model.openForApproval(item) }
                else if item.roles.count == 2, status != .question, status != .running { roleChoice = selection }
                else { model.start(item, role: role) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: role.icon).foregroundStyle(ink)
                        .frame(width: 27, height: 27)
                        .background(ink.opacity(0.20), in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.request.title).fontWeight(.bold).lineLimit(2)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 7) { mrReference(item); Text(statusTitle).foregroundStyle(ink).fontWeight(.bold) }
                            VStack(alignment: .leading, spacing: 1) { mrReference(item); Text(statusTitle).foregroundStyle(ink).fontWeight(.bold) }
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
            iconButton("arrow.up.right", "Ouvrir la MR dans GitLab", tint: ink) {
                if status == .readyToApprove { model.openForApproval(item) }
                else if !model.config.example, item.request.url.scheme == "https" { NSWorkspace.shared.open(item.request.url) }
            }
        }
        .padding(4)
        .background(status.fill(scheme).opacity(0.94), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(ink.opacity(0.26), lineWidth: 1).allowsHitTesting(false)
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
        let roleLabel = item.roles.count == 2 ? " · Reviewer + Assigné" : item.request.draft
            ? (item.roles.contains(.reviewer) ? " · Reviewer" : " · Assigné") : ""
        return Text("\(project) !\(item.request.iid)\(roleLabel)")
            .foregroundStyle(muted).lineLimit(1)
    }

    private func capsule(_ summary: WidgetModel.Summary) -> some View {
        HStack(spacing: 5) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 19, height: 19)
                        .foregroundStyle(sage)
                        .background(sage.opacity(0.20), in: Circle())
                    Text("PR Tools").fontWeight(.bold)
                    if summary.count > 0 {
                        Text(String(summary.count)).monospacedDigit().foregroundStyle(slate)
                        Text(summary.halo.title)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(haloLabel(summary.halo))
                    }
                }
                .padding(.horizontal, 5)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Déplier PR Tools")
            .accessibilityValue(summary.count > 0 ? "\(summary.count) MR, \(summary.halo.title)" : "")
            .help("Déplier PR Tools · \(model.shortcut.title)")
            if let (item, role) = summary.question { chat { model.openChat(item, role: role) } }
        }
        .padding(5)
    }

    private func haloLabel(_ halo: Halo) -> Color {
        switch halo {
        case .working: MRStatus.running.ink(scheme)
        case .new, .feedback: MRStatus.todo.ink(scheme)
        case .question: MRStatus.question.ink(scheme)
        case .approval: MRStatus.readyToApprove.ink(scheme)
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

    private func iconButton(_ icon: String, _ label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint ?? foreground)
                .frame(width: 25, height: 25)
                .background((tint ?? slate).opacity(tint == nil ? 0.12 : 0.16), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}
