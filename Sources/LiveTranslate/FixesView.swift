import LiveTranslateKit
import SwiftUI

/// One model's fixes, every one with its own switch, to show it still helps.
/// A section of its stage's Overview.
struct FixesSection: View {
    @Environment(FixBook.self) private var book
    let model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver").foregroundStyle(.secondary)
                Text("Fixes").font(.title3.weight(.semibold))
                Text("\(book.count(on: model)) of \(Fixes.of(model).count) on")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            FixCard(model: model)
            SectionFooter("A fix belongs to the model it fixes, not to the pipeline. Each is sorted in step 1: a model "
                + "problem stays with the model, an engine bug is rechecked when the engine changes.")
        }
    }
}

private struct FixCard: View {
    @Environment(FixBook.self) private var book
    let model: Model

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(Fixes.of(model).enumerated()), id: \.element.id) { index, fix in
                if index > 0 { Divider().padding(.leading, 16) }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(fix.name)
                            Badge(text: fix.cause.name, tint: fix.cause == .unchecked ? .gray
                                  : fix.cause == .model ? .blue : .orange)
                                .help("Why it exists: a model problem, an engine bug, or not sorted yet")
                        }
                        Text(fix.purpose).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle(fix.name, isOn: book.binding(fix))
                        .labelsHidden()
                        .toggleStyle(GreenSwitch())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }
        }
        .glassCard()
    }
}
