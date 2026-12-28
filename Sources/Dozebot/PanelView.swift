import DozebotCore
import SwiftUI

extension Color {
    private init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }

    static let awake = Color(light: 0x17692F, dark: 0x4CD070)
    static let warning = Color(light: 0xA34A00, dark: 0xFF9F40)
    static let asking = Color(light: 0x0A62D0, dark: 0x62AEFF)
}

/// What opens under the menu bar icon.
struct PanelView: View {
    @ObservedObject var model: AppModel
    var openSettings: () -> Void = {}
    var close: () -> Void = {}

    static let width: CGFloat = 340
    /// More sessions than this don't fit under the menu bar of a small screen.
    private static let shownSessions = 7

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            Picker("Sleep", selection: $model.override) {
                Text("Auto").tag(SleepOverride.auto)
                Text("Stay awake").tag(SleepOverride.awake)
                Text("Normal sleep").tag(SleepOverride.normal)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if model.sleepIsOffElsewhere { sleepIsOff }
            if let report = model.report { reportCard(report) } else { facts }
            if model.settings.showSessions { sessions }
            if model.settings.showUsage, let usage = model.usage {
                Divider()
                UsageView(usage: usage)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: RobotIcon.image(model.text.robot, size: 25))
                .frame(width: 40, height: 40)
                .background(Color.primary.opacity(0.09), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.report?.title ?? model.text.title).font(.system(size: 16, weight: .semibold))
                Text(headerDetail).foregroundStyle(.secondary)
            }
        }
    }

    private var headerDetail: String {
        guard let report = model.report else { return model.text.detail }
        return report.worked.map { "Worked \(Durations.text($0)) with the lid closed" } ?? "The Mac slept before Claude finished"
    }

    private var facts: some View {
        VStack(spacing: 7) {
            ForEach(model.text.facts) { fact in
                HStack(alignment: .firstTextBaseline) {
                    Text(fact.label).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(fact.value).fontWeight(.semibold).lineLimit(1)
                        .foregroundStyle(fact.tone == .awake ? Color.awake : Color.primary.opacity(fact.tone == .sleep ? 0.75 : 1))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }

    private func reportCard(_ report: LidReport) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
                ForEach(Array(report.entries.enumerated()), id: \.offset) { _, entry in
                    GridRow {
                        Text(AppModel.clock(entry.date)).monospacedDigit().foregroundStyle(.secondary)
                        Text(entry.text)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Got it") { model.dismissReport() }
            }
        }
        .card()
    }

    private var sleepIsOff: some View {
        HStack {
            Text("Sleep is turned off in macOS").foregroundStyle(Color.warning)
            Spacer()
            Button("Turn on…") { model.restoreSleep() }
        }
    }

    /// A paused session always shows: its checkbox is the only place to choose it.
    private var shownRows: [AppModel.Row] {
        model.rows.enumerated().filter { $0.offset < Self.shownSessions || model.paused[$0.element.id] != nil }.map(\.element)
    }

    private var sessions: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Claude sessions").sectionTitle()
            if model.rows.isEmpty { Text("No open sessions").foregroundStyle(.secondary).padding(.vertical, 4) }
            ForEach(shownRows) { row in
                SessionRow(row: row) {
                    close()
                    model.open(row.session)
                }
                if row.activity == .stuck {
                    HStack {
                        Spacer()
                        Button("Keep waiting") { model.keepWaiting(row.id) }
                    }
                }
                if case .paused(let until) = row.activity, let task = model.paused[row.id] {
                    Toggle("Continue at \(AppModel.clock(until))", isOn: Binding(get: { model.continues(task) }, set: { model.choose(row.id, $0) }))
                        .toggleStyle(.checkbox)
                        .disabled(model.settings.afterLimit == .all)
                        .padding(.leading, 19)
                        .padding(.bottom, 4)
                }
            }
            if model.rows.count > shownRows.count {
                Text("\(model.rows.count - shownRows.count) more").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(model.closedTasks, id: \.id) { id, task in
                Toggle("Continue \(task.name) at \(AppModel.clock(task.resetsAt))", isOn: Binding(get: { model.continues(task) }, set: { model.choose(id, $0) }))
                    .toggleStyle(.checkbox)
                    .disabled(model.settings.afterLimit == .all)
                    .lineLimit(1)
                    .padding(.vertical, 3)
            }
            if model.paused.values.contains(where: model.continues) {
                Text(model.wakeAllowed ? "The Mac wakes for this. If Claude needs approval, it stops and waits for you."
                                       : "The Mac has to be awake then. Settings > Claude can let it wake up.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button { close(); openSettings() } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                .buttonStyle(.plain)
            Spacer()
            Button("Sleep now") { close(); model.sleepNow() }
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}

private struct SessionRow: View {
    let row: AppModel.Row
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Circle().strokeBorder(color, lineWidth: 2).background(Circle().fill(isActive ? color : .clear)).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.session.name).fontWeight(.medium).lineLimit(1)
                    Text("\(row.session.project), \(row.session.app)").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(label).fontWeight(.semibold).foregroundStyle(isActive ? color : .secondary)
                    Text(Durations.short(Date().timeIntervalSince(row.since))).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -6)
        .onHover { isHovered = $0 }
        .help("Open in \(row.session.isBackground ? "Terminal" : row.session.app)")
        .accessibilityElement(children: .combine)
    }

    private var isActive: Bool { row.activity != .idle }

    private var label: String {
        switch row.activity {
        case .working: return "Working"
        case .waiting: return "Needs you"
        case .idle: return "Idle"
        case .stuck: return "No progress"
        case .paused: return "Paused"
        }
    }

    private var color: Color {
        switch row.activity {
        case .working: return .awake
        case .waiting: return .asking
        case .stuck, .paused: return .warning
        case .idle: return .secondary
        }
    }
}

private struct UsageView: View {
    let usage: PlanUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Plan usage").sectionTitle()
                Spacer()
                Text("as of \(AppModel.clock(usage.fetchedAt))").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let window = usage.fiveHour { bar("5 hours", window.current(at: Date())) }
            if let window = usage.week { bar("Week", window.current(at: Date())) }
        }
    }

    private func bar(_ name: String, _ window: PlanUsage.Window) -> some View {
        let isHigh = window.percent >= 90
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name) + Text(window.resetsAt.map { "  resets \(AppModel.clock($0))" } ?? "").foregroundColor(.secondary)
                Spacer()
                Text("\(window.percent)%").fontWeight(.semibold).foregroundStyle(isHigh ? Color.warning : .primary)
            }
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(isHigh ? Color.warning : Color.primary.opacity(0.65)).frame(width: space.size.width * CGFloat(min(max(window.percent, 0), 100)) / 100)
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
            if isHigh, window.percent < 100, let reset = window.resetsAt {
                Text("At 100% Claude stops until \(AppModel.clock(reset))").font(.system(size: 12)).foregroundStyle(Color.warning)
            }
        }
    }
}

private extension View {
    func card() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }
}

private extension Text {
    func sectionTitle() -> some View { font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
}
