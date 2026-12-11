import Foundation
import LiveTranslateKit

/// The voices Voice can speak in: those the app comes with, less any the
/// user deleted (only hidden: Restore brings them back), then those the user
/// added (in Application Support, LiveTranslate/Voices).
@MainActor @Observable
final class VoiceLibrary {
    private(set) var voices: [ClonedVoice] = []
    private let bundled: URL
    let added: URL
    private let defaults: UserDefaults
    private static let hiddenKey = "voice.hiddenDefaults"
    /// The app's own voices are in the app, which can't change: their new
    /// names are kept here, by id.
    private static let namesKey = "voice.defaultNames"

    init(bundled: URL, defaults: UserDefaults = .standard) {
        self.bundled = bundled
        self.defaults = defaults
        added = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiveTranslate/Voices", isDirectory: true)
        reload()
    }

    private var hidden: Set<String> { Set(defaults.stringArray(forKey: Self.hiddenKey) ?? []) }

    /// Some of the app's own voices are deleted.
    var defaultsHidden: Bool {
        let hidden = hidden
        return ClonedVoice.all(in: bundled, builtIn: true).contains { hidden.contains($0.id) }
    }

    func reload() {
        let hidden = hidden
        let names = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
        let own = ClonedVoice.all(in: bundled, builtIn: true).filter { !hidden.contains($0.id) }
            .map { voice in names[voice.id].map(voice.named) ?? voice }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        voices = own + ClonedVoice.all(in: added, builtIn: false)
    }

    /// The voice with `id`, or, if it's gone, the first there is.
    func chosen(_ id: String?) -> ClonedVoice? {
        voices.first { $0.id == id } ?? voices.first
    }

    /// Adds a voice cloned from `clip`, whose speech is `words`, in `language`
    /// as Qwen3-TTS names it (nil: English).
    @discardableResult
    func add(named name: String, clip: URL, words: String, language: String? = nil,
             cloned: Bool = false) throws -> ClonedVoice {
        let voice = try ClonedVoice.create(named: name, clip: clip, words: words, language: language, cloned: cloned,
                                           in: added)
        reload()
        return voice
    }

    /// Gives `voice` a new name.
    func rename(_ voice: ClonedVoice, to name: String) throws {
        if voice.builtIn {
            var names = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
            names[voice.id] = name
            defaults.set(names, forKey: Self.namesKey)
        } else {
            try ClonedVoice.rename(voice, to: name)
        }
        reload()
    }

    /// Hides one of the app's voices; deletes one the user added, with its clip.
    func delete(_ voice: ClonedVoice) {
        if voice.builtIn {
            defaults.set(Array(hidden.union([voice.id])).sorted(), forKey: Self.hiddenKey)
        } else {
            try? FileManager.default.removeItem(at: voice.folder)
        }
        reload()
    }

    /// Brings back the app's voices that were deleted.
    func restoreDefaults() {
        defaults.removeObject(forKey: Self.hiddenKey)
        reload()
    }
}
