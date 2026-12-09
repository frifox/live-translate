import LiveTranslateKit
import SwiftUI

/// An engine package's patches, every one with its own switch, to show it still
/// helps. A section of the package's tab.
struct PatchesSection: View {
    @Environment(PatchBook.self) private var book
    let package: EnginePackage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "wrench.and.screwdriver", title: "Patches",
                         trailing: "\(book.count(on: package)) of \(Patches.of(package).count) on")
            PatchCard(package: package)
            SectionFooter("A patch belongs to the engine it patches, not to the pipeline. Each is sorted in step 1: a model "
                + "problem stays with the model, an engine bug is rechecked when the engine changes.")
        }
    }
}

private struct PatchCard: View {
    @Environment(PatchBook.self) private var book
    let package: EnginePackage

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(Patches.of(package).enumerated()), id: \.element.id) { index, patch in
                if index > 0 { Divider().padding(.leading, 16) }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(patch.name)
                            Badge(text: patch.cause.name, tint: patch.cause == .unchecked ? .gray
                                  : patch.cause == .model ? .blue : .appAmber)
                                .help("Why it exists: a model problem, an engine bug, or not sorted yet")
                        }
                        Text(patch.purpose).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let amount = patch.amount { AmountStepper(amount: amount) }
                    Toggle(patch.name, isOn: book.binding(patch))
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

/// A patch's number, beside its switch: "2 sentences".
private struct AmountStepper: View {
    @AppStorage private var value: Int
    let amount: Patch.Amount

    init(amount: Patch.Amount) {
        self.amount = amount
        _value = AppStorage(wrappedValue: amount.standard, amount.key)
    }

    var body: some View {
        Stepper(value: $value, in: amount.range) {
            Text(amount.words(value)).monospacedDigit().foregroundStyle(.secondary)
        }
        .fixedSize()
        .handCursor()
    }
}
