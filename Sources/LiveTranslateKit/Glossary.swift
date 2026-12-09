import Foundation

/// The translation.glossary patch: words the model keeps getting wrong, each
/// replaced in its translation with the word wanted ("Allah" with "God", for
/// «Бог»). Applied to the finished English, whole words only, case as written.
///
/// Not placeholders, as in the Python app: MADLAD misspelled them, so nearly
/// every sentence with a term was translated twice, and a placeholder in the
/// middle of a sentence broke its grammar and its recall of Bible wording.
public struct Glossary: Codable, Equatable, Sendable {
    public struct Entry: Codable, Hashable, Identifiable, Sendable {
        public var id = UUID()
        /// What the model writes.
        public var from: String
        /// What shows instead.
        public var to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    public var entries: [Entry]

    public init(_ entries: [Entry]) { self.entries = entries }

    /// The patch it belongs to.
    public static let patch = "translation.glossary"
    /// Where the entries are kept in settings.
    public static let key = "patch.translation.glossary.entries"

    /// What a new install starts with.
    public static let standard = Glossary([Entry(from: "Allah", to: "God")])

    public static func load(_ defaults: UserDefaults = .standard) -> Glossary {
        guard let data = defaults.data(forKey: key),
              let glossary = try? JSONDecoder().decode(Glossary.self, from: data) else { return standard }
        return glossary
    }

    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// `text` with each entry's word replaced wherever it stands as a word of
    /// its own ("Allah's" too, not "Allahabad").
    public func apply(_ text: String) -> String {
        entries.reduce(text) { text, entry in
            let from = entry.from.trimmingCharacters(in: .whitespaces)
            guard !from.isEmpty,
                  let regex = try? NSRegularExpression(
                      pattern: #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: from)
                          + #"(?![\p{L}\p{N}])"#) else { return text }
            return TextClean.replace(regex, in: text,
                                     with: NSRegularExpression.escapedTemplate(for: entry.to.trimmingCharacters(in: .whitespaces)))
        }
    }
}
