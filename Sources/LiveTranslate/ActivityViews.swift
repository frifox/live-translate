import AppKit
import LiveTranslateKit
import SwiftUI

/// An engine setting up or loading: the whole as one bar and a percentage,
/// then every step with its own state, time and bar, the output as it comes,
/// and, when it fails, the error and a report to copy for a bug report.
struct ActivityCard: View {
    @Environment(Session.self) private var session
    @State private var showsOutput = false
    @State private var copied = false
    let activity: Activity
    /// Its own glass card (the Live page), or part of another (an engine's tab).
    var framed = true

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 12) {
            header
            steps
            if let error = activity.error {
                VStack(alignment: .leading, spacing: 4) {
                    ErrorLabel(error)
                    Text("Copy Report puts what happened on the clipboard, to paste into a bug report.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            output
        }
        if framed {
            content.padding(16).glassCard()
        } else {
            content
        }
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    StateIcon(state: activity.running ? .running
                              : activity.failed || activity.cancelled ? .failed : .done)
                    Text(activity.cancelled ? "\(activity.title): cancelled"
                         : activity.failed ? "\(activity.title) failed"
                         : activity.running ? "\(activity.title)…" : "\(activity.title): done")
                        .font(.headline)
                    if activity.running {
                        Text("\(Int(activity.progress(at: now) * 100))%")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(Self.seconds((activity.ended ?? now).timeIntervalSince(activity.started)))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    buttons
                }
                if activity.running {
                    ProgressView(value: activity.progress(at: now)).progressViewStyle(.linear)
                }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        let engines = session.engines
        Button(copied ? "Copied" : "Copy Report") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(engines.report(activity), forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
        .glassButton()
        .help("Copy the steps, the error and the output, for a bug report")
        if activity.running && activity.kind == .setup {
            Button("Cancel") { engines.cancelSetUp(activity.package) }.glassButton()
        } else if !activity.running {
            Button("Dismiss") { engines.dismiss(activity) }.glassButton()
        }
    }

    private var steps: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            VStack(alignment: .leading, spacing: 8) {
                ForEach(activity.steps) { step in
                    StepRow(step: step, now: context.date)
                }
            }
        }
    }

    private var output: some View {
        DisclosureGroup(isExpanded: $showsOutput) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(activity.output.enumerated()), id: \.offset) { _, line in
                            Text(line.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                }
                .frame(height: 160)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .onAppear { reader.scrollTo("end", anchor: .bottom) }
                .onChange(of: activity.output.count) { reader.scrollTo("end", anchor: .bottom) }
            }
        } label: {
            // The whole label toggles it, not just the arrow.
            Button {
                withAnimation(.snappy) { showsOutput.toggle() }
            } label: {
                Text("Output (\(activity.output.count) lines)").font(.callout).foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .handCursor()
        }
        .handCursor()
    }

    static func seconds(_ value: Double) -> String {
        value < 60 ? "\(value.formatted(.number.precision(.fractionLength(1)))) s"
            : "\(Int(value) / 60) min \(Int(value) % 60) s"
    }
}

private struct StepRow: View {
    let step: ActivityStep
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StateIcon(state: step.state)
                Text(step.title)
                    .foregroundStyle(step.state == .pending || step.state == .skipped ? .secondary : .primary)
                if let detail = step.detail, step.state == .running || step.state == .failed {
                    Text(detail)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let elapsed = step.elapsed(at: now) {
                    Text(ActivityCard.seconds(elapsed))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else if step.state == .skipped {
                    Text("Not needed").font(.caption).foregroundStyle(.secondary)
                }
            }
            if step.state == .running {
                Group {
                    if let progress = step.progress(at: now) {
                        ProgressView(value: progress)
                    } else {
                        ProgressView()
                    }
                }
                .progressViewStyle(.linear)
                .controlSize(.small)
                .padding(.leading, 26)
            }
        }
    }
}

private struct StateIcon: View {
    let state: ActivityStep.State

    var body: some View {
        Group {
            switch state {
            case .pending: Image(systemName: "circle").foregroundStyle(.secondary)
            case .running: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.appGreen)
            case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.appRed)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(String(describing: state))
    }
}
