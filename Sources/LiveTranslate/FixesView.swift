import LiveTranslateKit
import SwiftUI

/// An engine package's fixes, every one with its own switch, to show it still
/// helps. A section of the package's tab.
struct FixesSection: View {
    @Environment(FixBook.self) private var book
    let package: EnginePackage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "wrench.and.screwdriver", title: "Fixes",
                         trailing: "\(book.count(on: package)) of \(Fixes.of(package).count) on")
            FixCard(package: package)
            SectionFooter("A fix belongs to the engine it fixes, not to the pipeline. Each is sorted in step 1: a model "
                + "problem stays with the model, an engine bug is rechecked when the engine changes.")
        }
    }
}

private struct FixCard: View {
    @Environment(FixBook.self) private var book
    let package: EnginePackage

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(Fixes.of(package).enumerated()), id: \.element.id) { index, fix in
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
