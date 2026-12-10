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
                            // Why it exists, once sorted: nothing shown while unchecked.
                            if patch.cause != .unchecked {
                                Badge(text: patch.cause.name, tint: patch.cause == .model ? .blue : .appAmber)
                                    .help("Why it exists: a model problem, or an engine bug")
                            }
                        }
                        Text(patch.purpose).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let amount = patch.amount { AmountStepper(amount: amount) }
                    if patch.id == Glossary.patch { GlossaryButton() }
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

/// The glossary's words, beside its switch: "1 word", opening its list.
private struct GlossaryButton: View {
    @AppStorage(Glossary.key) private var data: Data?
    @State private var editing = false

    private var count: Int { Glossary.load().entries.count }

    var body: some View {
        Button {
            editing = true
        } label: {
            Text("\(count) \(count == 1 ? "word" : "words")").monospacedDigit()
        }
        .glassButton()
        .sheet(isPresented: $editing) { GlossaryEditor() }
        .id(data)
    }
}

/// The glossary: what the model writes, and what shows instead. Saved as it is
/// typed; used from the next time Translate starts.
private struct GlossaryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var glossary = Glossary.load()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Glossary").font(.headline)
                Text("Each word the translation has on the left is shown as the word on the right. Whole words "
                    + "only, with capitals as typed. Takes effect when Translate next starts.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Translation has").font(.callout).foregroundStyle(.secondary)
                    Text("Show instead").font(.callout).foregroundStyle(.secondary)
                    Color.clear.frame(width: 1, height: 1)
                }
                ForEach($glossary.entries) { $entry in
                    GridRow {
                        TextField("word", text: $entry.from).textFieldStyle(.roundedBorder)
                        TextField("replacement", text: $entry.to).textFieldStyle(.roundedBorder)
                        Button {
                            glossary.entries.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove this word")
                        .handCursor()
                    }
                }
            }
            HStack {
                Button("Add Word", systemImage: "plus") {
                    glossary.entries.append(.init(from: "", to: ""))
                }
                .glassButton()
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: glossary) { _, now in now.save() }
    }
}
