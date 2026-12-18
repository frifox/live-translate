import Foundation

// An engine package: one model on one engine, set up and kept on its own, like
// a container. Each has its own Python environment and its own copy of its
// weights, in its own folder, so a new version (GigaAM-v3 → v4) or a different
// model (Qwen3-TTS → another voice) is a new package beside the old one: the
// user sets it up from the app, switches between them while the app runs, and
// removes the one they no longer want. A package's files never change under
// another's.
//
// The catalog is part of the app: a new version of the app brings new packages,
// and a changed `setup` number on an old one asks for it to be set up again.

public struct EnginePackage: Identifiable, Hashable, Sendable {
    /// Its folder's name, and its key in settings: never reused.
    public let id: String
    /// The stage's model kind it fills.
    public let model: Model
    /// "GigaAM-v4".
    public let name: String
    /// Its settings tab's title, where the name is longer: a segmented
    /// control makes every tab as wide as the widest, and five didn't fit.
    public var tabName: String? = nil
    /// What it is, in a few words: "Speech recognition, RNN-T, on MLX".
    public let detail: String
    public let engine: EngineKind
    /// Where Settings lists it, among a stage's engines; nil for a stage
    /// whose engines are all of a kind.
    public var group: Group? = nil
    /// The service that does its work, for an engine that isn't on this Mac.
    public var cloud: Cloud? = nil
    /// What runs it on the Mac's GPU, or nil for none (or not known yet).
    public var acceleration: Acceleration? = nil
    /// Its languages, by tag ("ru"): those a speech recognizer hears, the
    /// first heard unless another is chosen; those a translator translates
    /// into; those a voice speaks.
    public var languages: [String] = []
    /// Bumped when what setting it up installs changes; an older setup then
    /// has to be redone.
    public let setup: Int
    public let license: String
    public let source: URL?
    /// The weights it can run, each downloaded on its own: one size of the
    /// model each (MADLAD's 3B, 7B, 10B). None for a package without a model.
    public let weights: [Weights]
    /// How it runs, or nil when this version of the app can't run it yet.
    public let runtime: Runtime?
    /// Shown only in Development mode.
    public let developer: Bool

    /// The kinds of engines, as Settings groups them.
    public enum Group: String, CaseIterable, Sendable {
        /// Asked over the internet.
        case cloud = "Cloud"
        /// On this Mac; for a translator, a general model told to translate.
        case local = "Local"
        /// A model on this Mac that does nothing but translate.
        case special = "Special"
    }

    /// A company's model, asked over the internet with the user's own key.
    public struct Cloud: Hashable, Sendable {
        /// Its key's name in the Keychain, and what the worker knows it by.
        public let company: String
        public let companyName: String
        public let model: String
        /// Where to make a key.
        public let keyPage: URL
        /// How its keys begin, to catch something else pasted; nil when it
        /// doesn't say.
        public var keyPrefix: String? = "sk-"

        /// What the worker is given to load: "anthropic:claude-haiku-5-5".
        public var locator: String { company + ":" + model }
    }

    /// One set of weights: a size or variant of the model, from its own Hugging
    /// Face repository. Several can be downloaded at once; the engine loads the
    /// one selected.
    public struct Weights: Identifiable, Hashable, Sendable {
        /// Its key in settings, unique within its package: "10b".
        public let id: String
        /// "10B".
        public let name: String
        /// What sets it apart, in a few words.
        public let detail: String
        /// Its parameters: "10B", "236M".
        public let parameters: String
        /// What each weight is stored as: "bf16", "4-bit".
        public let precision: String
        /// The Hugging Face repository downloaded on Install.
        public let repository: String
        /// What Install downloads, for its progress.
        public let bytes: Int64
        /// The GPU memory it takes at its peak, loaded and working.
        public let memoryBytes: Int64
        /// Selected when none is installed yet.
        public let standard: Bool
        /// The repository's commit to download, or nil for its latest.
        public var revision: String? = nil
        /// The files it takes from the repository (patterns), or none for all
        /// of them: a GGUF repository has a file for every quantization.
        public var files: [String] = []

        public init(_ id: String, _ name: String, detail: String, parameters: String, precision: String,
                    repository: String, bytes: Int64, memoryBytes: Int64, standard: Bool = false,
                    revision: String? = nil, files: [String] = []) {
            self.revision = revision
            self.files = files
            self.id = id
            self.name = name
            self.detail = detail
            self.parameters = parameters
            self.precision = precision
            self.repository = repository
            self.bytes = bytes
            self.memoryBytes = memoryBytes
            self.standard = standard
        }

        /// What the worker is given to download and load: the repository,
        /// then "@" and the revision and "#" and the files, comma-separated,
        /// when those are set ("owner/name@abc123#*Q8_0*.gguf").
        public var locator: String {
            repository + (revision.map { "@" + $0 } ?? "") + (files.isEmpty ? "" : "#" + files.joined(separator: ","))
        }

        /// "476 MB", "43 GB".
        public var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

        /// "946 MB", or "1.4 GB" over 1000 MB; nil for none.
        public var memorySize: String? { EnginePackage.memory(memoryBytes) }
    }

    public struct Runtime: Hashable, Sendable {
        /// The Python it needs, downloaded by the app ("3.12").
        public let python: String
        /// pip requirements, each one line of a requirements file. URLs to
        /// archives, not git: a Mac without developer tools has no git.
        public let requirements: [String]
        /// The module in python/engines that runs it.
        public let worker: String
        /// What loading it does, in order, as the worker reports it. Starting
        /// the worker comes first, for every package (`LoadStep.start`).
        public let loadSteps: [LoadStep]
        /// A program it runs, downloaded and unpacked into its folder when it
        /// is set up: llama.cpp's server, for GGUF models.
        public var program: Program? = nil
    }

    /// A prebuilt program from a release archive, checked against its SHA-256.
    public struct Program: Hashable, Sendable {
        public let url: URL
        public let sha256: String

        public init(url: URL, sha256: String) {
            self.url = url
            self.sha256 = sha256
        }
    }

    /// One step of loading, as the user sees it.
    public struct LoadStep: Hashable, Sendable {
        public let id: String
        public let title: String

        public init(_ id: String, _ title: String) {
            self.id = id
            self.title = title
        }

        /// Starting Python and the worker, until it reports its first step.
        public static let start = LoadStep("start", "Starting the engine")
    }

    /// Every step of loading it: starting, then its own.
    public var loadSteps: [LoadStep] { [.start] + (runtime?.loadSteps ?? []) }

    public var available: Bool { runtime != nil }

    /// The weights selected when none is installed yet.
    public var standardWeights: Weights? { weights.first(where: \.standard) ?? weights.first }

    public func weights(_ id: String) -> Weights? { weights.first { $0.id == id } }

    /// "946 MB", or "1.4 GB" over 1000 MB; nil for none.
    static func memory(_ bytes: Int64) -> String? {
        guard bytes > 0 else { return nil }
        let megabytes = Double(bytes) / 1_000_000
        if megabytes > 1000 {
            return (megabytes / 1000).formatted(.number.precision(.fractionLength(0...1))) + " GB"
        }
        return megabytes.formatted(.number.precision(.fractionLength(0))) + " MB"
    }
}

/// What runs an engine on the Mac's GPU.
public enum Acceleration: String, Sendable, Hashable {
    /// Apple's MLX.
    case mlx
    /// PyTorch's Metal backend (MPS).
    case metal

    /// "MLX".
    public var name: String { self == .mlx ? "MLX" : "Metal" }
}

public enum EngineCatalog {
    public static let gigaamV4 = EnginePackage(
        id: "gigaam-v4-mlx", model: .recognition, name: "GigaAM-v4",
        detail: "Russian speech recognition, RNN-T, on MLX", engine: .python, group: .local, acceleration: .mlx,
        languages: ["ru"], setup: 1,
        license: "MIT", source: URL(string: "https://github.com/aystream/gigaam-mlx"),
        // Measured with MLX: 946 MB loaded, 1,410 MB at its peak (loading,
        // and recognizing a 22 s chunk).
        weights: [.init("v4-rnnt", "v4 RNN-T", detail: "The end-to-end RNN-T, converted to MLX",
                  parameters: "236M", precision: "fp16",
                        repository: "aystream/GigaAM-v4-e2e-rnnt-mlx", bytes: 476_000_000,
                        memoryBytes: 1_410_000_000, standard: true)],
        runtime: .init(python: "3.12",
                       requirements: ["gigaam-mlx @ https://github.com/aystream/gigaam-mlx/archive/"
                           + "3cc96995b7e5d8b5e427933f35b089670567eef6.tar.gz"],
                       worker: "gigaam_v4",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// GigaAM Multilingual v2: the same makers' model for 21 languages, told
    /// which one is spoken. Better than v4 on two recorded Russian sermons.
    /// Measured with MLX in fp16: 1,552 MB loaded, 2,119 MB at its peak,
    /// recognizing a 22 s chunk.
    public static let gigaamMultilingual = EnginePackage(
        id: "gigaam-multilingual-v2", model: .recognition, name: "GigaAM Multilingual v2", tabName: "GigaAM Multi",
        detail: "Speech recognition in 21 languages, RNN-T, on MLX", engine: .python, group: .local, acceleration: .mlx,
        languages: ["ru", "en", "ro", "az", "ba", "be", "de", "es", "fr", "hy", "it", "ka", "kk", "ky", "nl", "pl",
                    "pt", "tg", "tk", "tt", "uz"],
        setup: 1,
        license: "MIT", source: URL(string: "https://huggingface.co/ai-sage/GigaAM-Multilingual-v2"),
        weights: [.init("v2-rnnt", "v2 RNN-T", detail: "The end-to-end RNN-T, converted to MLX",
                  parameters: "771M", precision: "fp16",
                        repository: "aystream/GigaAM-Multilingual-v2-mlx", bytes: 1_559_440_000,
                        memoryBytes: 2_120_000_000, standard: true)],
        runtime: .init(python: "3.12", requirements: gigaamV4.runtime!.requirements, worker: "gigaam_multilingual",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// NVIDIA's Parakeet TDT 0.6B v3: speech in 25 European languages,
    /// punctuated and capitalized. The model hears which language it is; the
    /// one chosen tells Translate and Clone Voice what is spoken.
    public static let parakeetV3 = EnginePackage(
        id: "parakeet-tdt-0.6b-v3", model: .recognition, name: "Parakeet v3",
        detail: "Speech recognition in 25 European languages, TDT, on MLX", engine: .python, group: .local,
        acceleration: .mlx,
        languages: ["en", "es", "ro", "uk", "ru", "bg", "hr", "cs", "da", "nl", "et", "fi", "fr", "de", "el",
                    "hu", "it", "lv", "lt", "mt", "pl", "pt", "sk", "sl", "sv"],
        setup: 1,
        license: "CC-BY-4.0", source: URL(string: "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3"),
        // Measured with MLX: 1,278 MB loaded (fp32 weights, run as bf16),
        // 3,433 MB at its peak (casting them as they load).
        weights: [.init("tdt-0.6b-v3", "TDT 0.6B v3", detail: "The multilingual TDT, converted to MLX",
                  parameters: "600M", precision: "bf16",
                        repository: "mlx-community/parakeet-tdt-0.6b-v3", bytes: 2_509_000_000,
                        memoryBytes: 3_430_000_000, standard: true)],
        runtime: .init(python: "3.12",
                       requirements: ["parakeet-mlx==0.8.1", "mlx==0.32.5"],
                       worker: "parakeet_v3",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// Google's fp32 safetensors and tokenizer (the GGUF files are skipped),
    /// cast to bf16 as they load: about half their download in memory. 10B
    /// measured on Metal: 21,441 MB loaded, 21,553 MB at its peak; the others
    /// are estimated the same way, from their size.
    public static let madlad = EnginePackage(
        id: "madlad-400", model: .translation, name: "MADLAD-400-MT", tabName: "MADLAD",
        detail: "Translation, bf16, on PyTorch (Metal)", engine: .python, group: .special, acceleration: .metal, languages: widelyTranslated, setup: 1,
        license: "Apache-2.0", source: URL(string: "https://huggingface.co/collections/google/madlad-400"),
        weights: [
            .init("3b", "3B", detail: "3 billion parameters: fastest, least accurate",
                  parameters: "3B", precision: "bf16",
                  repository: "google/madlad400-3b-mt", bytes: 11_783_000_000, memoryBytes: 6_000_000_000),
            .init("7b", "7B", detail: "7 billion parameters",
                  parameters: "7B", precision: "bf16",
                  repository: "google/madlad400-7b-mt", bytes: 33_209_000_000, memoryBytes: 16_700_000_000),
            .init("7b-bt", "7B-BT", detail: "7B, also trained on back-translated text",
                  parameters: "7B", precision: "bf16",
                  repository: "google/madlad400-7b-mt-bt", bytes: 33_209_000_000, memoryBytes: 16_700_000_000),
            .init("10b", "10B", detail: "10 billion parameters: the most accurate",
                  parameters: "10B", precision: "bf16",
                  repository: "google/madlad400-10b-mt", bytes: 42_872_000_000, memoryBytes: 21_600_000_000,
                  standard: true),
        ],
        runtime: .init(python: "3.12",
                       requirements: ["torch==2.14.0", "transformers==5.17.0", "sentencepiece==0.2.2"],
                       worker: "madlad",
                       loadSteps: [.init("import", "Loading PyTorch"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// Google's TranslateGemma (Gemma 3 tuned for translation) as
    /// mlx-community converted it, 4-bit, run by mlx-lm with the model's own
    /// prompt. Memory measured on MLX at its peak translating: 12B 7,144 MB,
    /// 27B 15,586 MB.
    public static let translateGemma = EnginePackage(
        id: "translategemma", model: .translation, name: "TranslateGemma", tabName: "Gemma",
        detail: "Translation, 4-bit, on MLX", engine: .python, group: .special, acceleration: .mlx, languages: gemmaTargets, setup: 1,
        license: "Gemma", source: URL(string: "https://huggingface.co/collections/google/translategemma"),
        weights: [
            .init("12b-4bit", "12B", detail: "12 billion parameters, 4-bit",
                  parameters: "12B", precision: "4-bit",
                  repository: "mlx-community/translategemma-12b-it-4bit", bytes: 6_659_048_097,
                  memoryBytes: 7_200_000_000, standard: true),
            .init("27b-4bit", "27B", detail: "27 billion parameters, 4-bit: slower, more accurate",
                  parameters: "27B", precision: "4-bit",
                  repository: "mlx-community/translategemma-27b-it-4bit", bytes: 15_234_345_971,
                  memoryBytes: 15_600_000_000),
        ],
        runtime: .init(python: "3.12",
                       requirements: ["mlx-lm==0.32.2", "mlx==0.32.5", "transformers==5.27.0"],
                       worker: "translategemma",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// Tencent's HY-MT1.5 7B as mlx-community converted it, run by mlx-lm
    /// with the model card's prompts. Memory measured on MLX at its peak
    /// translating: 8-bit 8,244 MB, 4-bit 4,619 MB. 8-bit is the standard:
    /// at 7B, 4-bit loses more accuracy than a larger model's would, and
    /// 8 GB is well under MADLAD-10B's 21 GB.
    public static let hyMT = EnginePackage(
        id: "hy-mt1.5-7b", model: .translation, name: "HY-MT1.5",
        detail: "Translation, 7B parameters, on MLX", engine: .python, group: .special, acceleration: .mlx, languages: hyMTTargets, setup: 1,
        license: "Tencent HY Community", source: URL(string: "https://huggingface.co/tencent/HY-MT1.5-7B"),
        weights: [
            .init("7b-8bit", "7B 8-bit", detail: "8-bit: as accurate as the original",
                  parameters: "7B", precision: "8-bit",
                  repository: "mlx-community/HY-MT1.5-7B-8bit", bytes: 7_990_455_161,
                  memoryBytes: 8_300_000_000, standard: true),
            .init("7b-4bit", "7B 4-bit", detail: "4-bit: half the memory, a little less accurate",
                  parameters: "7B", precision: "4-bit",
                  repository: "mlx-community/HY-MT1.5-7B-4bit", bytes: 4_238_295_904,
                  memoryBytes: 4_700_000_000),
        ],
        runtime: .init(python: "3.12",
                       requirements: ["mlx-lm==0.32.2", "mlx==0.32.5", "transformers==5.27.0"],
                       worker: "hy_mt",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// Qwen4-35B-A3B as a live interpreter: one conversation for the whole
    /// sermon, so each sentence is translated with all that came before it
    /// (python/engines/qwen4.py). A GGUF file, run by llama.cpp's server,
    /// downloaded with it. Its id is from when an MLX conversion was
    /// offered beside it. unsloth's quantizations, each a folder of its own
    /// in one repository, pinned to its revision. Memory: the file and 2.5 GB
    /// for the conversation, its n-gram table read from the file as needed.
    public static let qwen4: EnginePackage = {
        let repository = "unsloth/Qwen4-35B-A3B-GGUF"
        let revision = "3260a77d6f04ad2a5b227b1915b6a1d148140fad"
        return EnginePackage(
            id: "qwen4-35b-a3b-gguf", model: .translation, name: "Qwen4",
            detail: "Translation with the whole sermon as context, on llama.cpp", engine: .python,
            group: .local, acceleration: .metal, languages: widelyTranslated, setup: 1, license: "Apache-2.0",
            source: URL(string: "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF"),
            weights: [
            .init("ud-iq1_s", "UD-IQ1_S", detail: "1-bit: the smallest, the least accurate (Unsloth Dynamic)", parameters: "35B", precision: "1-bit",
                  repository: repository, bytes: 21_272_334_624, memoryBytes: 23_772_334_624,
                  revision: revision, files: ["UD-IQ1_S/*.gguf"]),
            .init("ud-iq1_m", "UD-IQ1_M", detail: "1-bit: the smallest, the least accurate (Unsloth Dynamic)", parameters: "35B", precision: "1-bit",
                  repository: repository, bytes: 22_346_076_448, memoryBytes: 24_846_076_448,
                  revision: revision, files: ["UD-IQ1_M/*.gguf"]),
            .init("ud-iq2_xxs", "UD-IQ2_XXS", detail: "2-bit: small, loses accuracy (Unsloth Dynamic)", parameters: "35B", precision: "2-bit",
                  repository: repository, bytes: 23_396_782_368, memoryBytes: 25_896_782_368,
                  revision: revision, files: ["UD-IQ2_XXS/*.gguf"]),
            .init("ud-iq2_xs", "UD-IQ2_XS", detail: "2-bit: small, loses accuracy (Unsloth Dynamic)", parameters: "35B", precision: "2-bit",
                  repository: repository, bytes: 24_474_366_240, memoryBytes: 26_974_366_240,
                  revision: revision, files: ["UD-IQ2_XS/*.gguf"]),
            .init("ud-iq2_s", "UD-IQ2_S", detail: "2-bit: small, loses accuracy (Unsloth Dynamic)", parameters: "35B", precision: "2-bit",
                  repository: repository, bytes: 25_540_333_856, memoryBytes: 28_040_333_856,
                  revision: revision, files: ["UD-IQ2_S/*.gguf"]),
            .init("ud-iq2_m", "UD-IQ2_M", detail: "2-bit: small, loses accuracy (Unsloth Dynamic)", parameters: "35B", precision: "2-bit",
                  repository: repository, bytes: 26_612_994_336, memoryBytes: 29_112_994_336,
                  revision: revision, files: ["UD-IQ2_M/*.gguf"]),
            .init("ud-q2_k_xl", "UD-Q2_K_XL", detail: "2-bit: small, loses accuracy (Unsloth Dynamic)", parameters: "35B", precision: "2-bit",
                  repository: repository, bytes: 27_681_796_384, memoryBytes: 30_181_796_384,
                  revision: revision, files: ["UD-Q2_K_XL/*.gguf"]),
            .init("ud-iq3_xxs", "UD-IQ3_XXS", detail: "3-bit: smaller, a little less accurate (Unsloth Dynamic)", parameters: "35B", precision: "3-bit",
                  repository: repository, bytes: 28_735_222_048, memoryBytes: 31_235_222_048,
                  revision: revision, files: ["UD-IQ3_XXS/*.gguf"]),
            .init("ud-iq3_s", "UD-IQ3_S", detail: "3-bit: smaller, a little less accurate (Unsloth Dynamic)", parameters: "35B", precision: "3-bit",
                  repository: repository, bytes: 29_809_193_248, memoryBytes: 32_309_193_248,
                  revision: revision, files: ["UD-IQ3_S/*.gguf"]),
            .init("ud-q3_k_xl", "UD-Q3_K_XL", detail: "3-bit: smaller, a little less accurate (Unsloth Dynamic)", parameters: "35B", precision: "3-bit",
                  repository: repository, bytes: 30_881_001_760, memoryBytes: 33_381_001_760,
                  revision: revision, files: ["UD-Q3_K_XL/*.gguf"]),
            .init("ud-iq4_xs", "UD-IQ4_XS", detail: "4-bit: the usual balance of size and accuracy (Unsloth Dynamic)", parameters: "35B", precision: "4-bit",
                  repository: repository, bytes: 32_036_540_704, memoryBytes: 34_536_540_704,
                  revision: revision, files: ["UD-IQ4_XS/*.gguf"]),
            .init("ud-iq4_nl", "UD-IQ4_NL", detail: "4-bit: the usual balance of size and accuracy (Unsloth Dynamic)", parameters: "35B", precision: "4-bit",
                  repository: repository, bytes: 33_102_024_992, memoryBytes: 35_602_024_992,
                  revision: revision, files: ["UD-IQ4_NL/*.gguf"]),
            .init("ud-q4_k_s", "UD-Q4_K_S", detail: "4-bit: the usual balance of size and accuracy (Unsloth Dynamic)", parameters: "35B", precision: "4-bit",
                  repository: repository, bytes: 34_175_766_816, memoryBytes: 36_675_766_816,
                  revision: revision, files: ["UD-Q4_K_S/*.gguf"]),
            .init("ud-q4_k_m", "UD-Q4_K_M", detail: "4-bit: the usual balance of size and accuracy (Unsloth Dynamic)", parameters: "35B", precision: "4-bit",
                  repository: repository, bytes: 35_184_587_040, memoryBytes: 37_684_587_040,
                  revision: revision, files: ["UD-Q4_K_M/*.gguf"]),
            .init("ud-q4_k_xl", "UD-Q4_K_XL", detail: "4-bit: the usual balance of size and accuracy (Unsloth Dynamic)", parameters: "35B", precision: "4-bit",
                  repository: repository, bytes: 36_239_364_384, memoryBytes: 38_739_364_384, standard: true,
                  revision: revision, files: ["UD-Q4_K_XL/*.gguf"]),
            .init("ud-q5_k_s", "UD-Q5_K_S", detail: "5-bit: closer to the original (Unsloth Dynamic)", parameters: "35B", precision: "5-bit",
                  repository: repository, bytes: 41_258_550_048, memoryBytes: 43_758_550_048,
                  revision: revision, files: ["UD-Q5_K_S/*.gguf"]),
            .init("ud-q5_k_m", "UD-Q5_K_M", detail: "5-bit: closer to the original (Unsloth Dynamic)", parameters: "35B", precision: "5-bit",
                  repository: repository, bytes: 42_378_167_072, memoryBytes: 44_878_167_072,
                  revision: revision, files: ["UD-Q5_K_M/*.gguf"]),
            .init("ud-q5_k_xl", "UD-Q5_K_XL", detail: "5-bit: closer to the original (Unsloth Dynamic)", parameters: "35B", precision: "5-bit",
                  repository: repository, bytes: 43_198_980_896, memoryBytes: 45_698_980_896,
                  revision: revision, files: ["UD-Q5_K_XL/*.gguf"]),
            .init("ud-q6_k", "UD-Q6_K", detail: "6-bit: nearly the original (Unsloth Dynamic)", parameters: "35B", precision: "6-bit",
                  repository: repository, bytes: 50_947_469_600, memoryBytes: 53_447_469_600,
                  revision: revision, files: ["UD-Q6_K/*.gguf"]),
            .init("ud-q6_k_xl", "UD-Q6_K_XL", detail: "6-bit: nearly the original (Unsloth Dynamic)", parameters: "35B", precision: "6-bit",
                  repository: repository, bytes: 52_211_487_008, memoryBytes: 54_711_487_008,
                  revision: revision, files: ["UD-Q6_K_XL/*.gguf"]),
            .init("q8_0", "Q8_0", detail: "8-bit: as accurate as the original", parameters: "35B", precision: "8-bit",
                  repository: repository, bytes: 59_993_231_392, memoryBytes: 62_493_231_392,
                  revision: revision, files: ["Q8_0/*.gguf"]),
            .init("ud-q8_k_xl", "UD-Q8_K_XL", detail: "8-bit: as accurate as the original (Unsloth Dynamic)", parameters: "35B", precision: "8-bit",
                  repository: repository, bytes: 62_290_657_568, memoryBytes: 64_790_657_568,
                  revision: revision, files: ["UD-Q8_K_XL/*.gguf"]),
            .init("bf16", "BF16", detail: "16-bit: the original, unquantized", parameters: "35B", precision: "16-bit",
                  repository: repository, bytes: 112_810_988_000, memoryBytes: 115_310_988_000,
                  revision: revision, files: ["BF16/*.gguf"]),
            ],
            runtime: .init(python: "3.12", requirements: ["huggingface_hub==2.7.0"], worker: "qwen4",
                           loadSteps: [.init("weights", "Reading the model into memory"),
                                       .init("warmup", "Warming up")],
                           program: llamaServer),
            developer: false)
    }()

    /// llama.cpp's server, for the models in GGUF files.
    private static let llamaServer = EnginePackage.Program(
        url: URL(string: "https://github.com/ggml-org/llama.cpp/releases/download/"
                     + "b13304/llama-b13304-bin-macos-arm64.tar.gz")!,
        sha256: "6c4d5ed3789979c6fc1849fea865f81e1bb3cc076eda7c2dfeb5b8a00e27f769")

    /// DeepSeek V4.1 Flash, 748B parameters, run from its files
    /// (python/engines/deepseek.py): they don't fit in memory. Translates as
    /// Qwen4 does, told the same. Memory, on a Mac with 128 GB: the engine fits
    /// the experts it keeps to the Mac's.
    public static let deepSeekLocal = EnginePackage(
        id: "deepseek-v4.1-flash-gguf", model: .translation, name: "DeepSeek (local)",
        detail: "V4.1 Flash, with the whole sermon as context, partly run from the disk", engine: .python,
        group: .local, acceleration: .metal, languages: widelyTranslated, setup: 1, license: "MIT",
        source: URL(string: "https://huggingface.co/unsloth/DeepSeek-V4.1-Flash-1214-GGUF"),
        weights: [.init("ud-iq1_s", "1214 UD-IQ1_S", detail: "1-bit: 1 to 2 seconds a sentence",
                        parameters: "748B", precision: "1-bit",
                        repository: "unsloth/DeepSeek-V4.1-Flash-1214-GGUF", bytes: 232_979_612_925,
                        memoryBytes: 88_000_000_000, standard: true,
                        revision: "d84dcdef7b153330554f89c54070152486b12b8f", files: ["UD-IQ1_S/*.gguf"]),
                  .init("ud-q4_k_xl", "1214 UD-Q4_K_XL", detail: "4-bit: read from the disk as it runs, about 3 seconds a sentence",
                        parameters: "748B", precision: "4-bit",
                        repository: "unsloth/DeepSeek-V4.1-Flash-1214-GGUF", bytes: 506_851_760_870,
                        memoryBytes: 80_000_000_000,
                        revision: "d84dcdef7b153330554f89c54070152486b12b8f", files: ["UD-Q4_K_XL/*.gguf"])],
        runtime: .init(python: "3.12", requirements: ["huggingface_hub==2.7.0"], worker: "deepseek",
                       loadSteps: [.init("weights", "Reading the model"),
                                   .init("warmup", "Reading the instructions")],
                       program: llamaServer),
        developer: false)

    /// Qwen's Base model converted to MLX, speaking in cloned voices, as the
    /// Python app ran it, on
    /// mlx-audio's release (the commit that app pinned won't install: uv
    /// rejects its archive, which has a file with ":" in its name). 1.7B
    /// measured on MLX (CustomVoice, the same size): 4,920 MB loaded, 5,590
    /// MB at its peak speaking.
    public static let qwen3TTS = EnginePackage(
        id: "qwen3-tts-1.7b", model: .voice, name: "Qwen3-TTS",
        detail: "Voice, 1.7B parameters, cloned voices, on MLX", engine: .python, acceleration: .mlx, languages: qwen3TTSLanguages, setup: 1,
        license: "Apache-2.0", source: URL(string: "https://huggingface.co/collections/Qwen/qwen3-tts"),
        weights: [.init("1.7b-base", "1.7B Base", detail: "Speaks in a voice cloned from a short clip",
                  parameters: "1.7B", precision: "bf16",
                        repository: "mlx-community/Qwen3-TTS-12Hz-1.7B-Base-bf16", bytes: 4_540_000_000,
                        memoryBytes: 5_600_000_000, standard: true)],
        runtime: .init(python: "3.12",
                       requirements: ["mlx-audio==0.6.10", "mlx==0.32.5", "transformers==5.27.0"],
                       worker: "qwen3_tts",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// Boson AI's Higgs TTS 3, about 4B, on MLX (mlx-audio), speaking in the
    /// same cloned voices in 39 of the languages translated into, Romanian
    /// among them (python/engines/higgs_tts.py). Not streamed: a sentence
    /// plays once it is all made, in about half the time it takes to say on
    /// an M5 Max. 11.5 GB at its peak there (docs/voice-models.md). Its weights
    /// are for research and non-commercial use.
    public static let higgsTTS = EnginePackage(
        id: "higgs-tts-3-4b", model: .voice, name: "Higgs TTS 3", tabName: "Higgs",
        detail: "Voice in 39 languages, cloned voices, on MLX; non-commercial use", engine: .python,
        acceleration: .mlx, languages: higgsTTSLanguages, setup: 1,
        license: "Boson Higgs TTS 3 Research and Non-Commercial License",
        source: URL(string: "https://huggingface.co/bosonai/higgs-tts-3-4b"),
        weights: [.init("4b", "4B", detail: "Speaks in a voice cloned from a short clip", parameters: "4B", precision: "bf16",
                        repository: "bosonai/higgs-tts-3-4b", bytes: 9_321_521_482, memoryBytes: 11_500_000_000,
                        standard: true, revision: "239f63fb7b02b1aa085f98d9efae5e35cc5523e8")],
        runtime: .init(python: "3.12",
                       requirements: ["mlx-audio==0.6.12", "mlx==0.32.5", "transformers==5.27.1"],
                       worker: "higgs_tts",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        developer: false)

    /// No model: one Russian word per second. For trying setup and switching.
    public static let testWords = EnginePackage(
        id: "test-words", model: .recognition, name: "Test words",
        detail: "No model: one word per second, for testing", engine: .python, group: .local, setup: 1,
        license: "—", source: nil, weights: [],
        runtime: .init(python: "3.12", requirements: [], worker: "stand_in",
                       loadSteps: [.init("import", "Pretending to load"), .init("warmup", "Warming up")]),
        developer: true)

    // The cloud captioners (python/engines/cloud_stt.py): what is heard is sent,
    // as audio, to the company, which sends back the words. Nothing to download
    // but Python and two libraries; each needs the user's own API key.

    public static let sonioxCaptions = cloudCaptioner(
        "soniox-captions", "Soniox", detail: "Online, by Soniox, $0.12 an hour",
        .init(company: "soniox", companyName: "Soniox", model: "stt-rt-v6",
              keyPage: URL(string: "https://console.soniox.com/")!, keyPrefix: nil))

    public static let elevenLabsCaptions = cloudCaptioner(
        "elevenlabs-captions", "ElevenLabs", detail: "Online, by ElevenLabs, Scribe v3 Live, $0.22 an hour",
        .init(company: "elevenlabs", companyName: "ElevenLabs", model: "scribe_v3_live",
              keyPage: URL(string: "https://elevenlabs.io/app/developers/api-keys")!, keyPrefix: "sk_"))

    public static let geminiCaptions = cloudCaptioner(
        "gemini-captions", "Gemini", detail: "Online, by Google, Transcribe Live, $0.38 an hour; leaves out singing",
        .init(company: "gemini", companyName: "Google", model: "gemini-transcribe-live-1",
              keyPage: URL(string: "https://aistudio.google.com/app/apikey")!, keyPrefix: "AIza"))

    public static let openAICaptions = cloudCaptioner(
        "openai-captions", "OpenAI", detail: "Online, by OpenAI, Live Transcribe, $1.02 an hour",
        .init(company: "openai", companyName: "OpenAI", model: "gpt-live-transcribe",
              keyPage: URL(string: "https://platform.openai.com/api-keys")!))

    /// The languages offered for a cloud captioner: the services hear these and many more.
    static let cloudLanguages = ["ru", "en", "ro", "uk", "de", "es", "fr", "it", "pl", "pt"]

    private static func cloudCaptioner(_ id: String, _ name: String, detail: String,
                                       _ cloud: EnginePackage.Cloud) -> EnginePackage {
        EnginePackage(id: id, model: .recognition, name: name, detail: detail, engine: .python, group: .cloud,
                      cloud: cloud, languages: cloudLanguages, setup: 1, license: "—", source: nil, weights: [],
                      runtime: .init(python: "3.12", requirements: ["websockets==17.4", "numpy==2.5.5"],
                                     worker: "cloud_stt",
                                     loadSteps: [.init("connect", "Checking the key with \(cloud.companyName)")]),
                      developer: false)
    }

    // The cloud translators (python/engines/cloud.py). Nothing to download but Python
    // and the company's library; each needs the user's own API key.

    public static let gptLuna = cloudTranslator(
        "gpt-luna", "GPT-6 Luna", tab: "Luna", detail: "Online, by OpenAI, with the whole sermon as context", library: "openai==3.69.1",
        .init(company: "openai", companyName: "OpenAI", model: "gpt-6-luna",
              keyPage: URL(string: "https://platform.openai.com/api-keys")!))

    public static let claudeHaiku = cloudTranslator(
        "claude-haiku", "Claude Haiku 5.5", tab: "Haiku", detail: "Online, by Anthropic, with the whole sermon as context", library: "anthropic==2.21.0",
        .init(company: "anthropic", companyName: "Anthropic", model: "claude-haiku-5-5",
              keyPage: URL(string: "https://platform.claude.com/settings/keys")!))

    public static let deepSeek = cloudTranslator(
        "deepseek-flash", "DeepSeek V4.1 Flash", tab: "DeepSeek", detail: "Online, by DeepSeek in China, with the whole sermon as context", library: "openai==3.69.1",
        .init(company: "deepseek", companyName: "DeepSeek", model: "deepseek-flash",
              keyPage: URL(string: "https://platform.deepseek.com/api_keys")!))

    private static func cloudTranslator(_ id: String, _ name: String, tab: String, detail: String, library: String,
                                        _ cloud: EnginePackage.Cloud) -> EnginePackage {
        EnginePackage(id: id, model: .translation, name: name, tabName: tab, detail: detail, engine: .python, group: .cloud,
                      cloud: cloud, languages: widelyTranslated, setup: 1, license: "—", source: nil, weights: [],
                      runtime: .init(python: "3.12", requirements: [library], worker: "cloud",
                                     loadSteps: [.init("connect", "Checking the key with \(cloud.companyName)")]),
                      developer: false)
    }

    /// What a general model (and MADLAD, which knows 400) is offered to
    /// translate into: the languages of Europe and the churches' missions.
    public static let widelyTranslated = [
        "en", "ru", "uk", "ro", "de", "es", "fr", "it", "pt", "pl", "zh", "ja", "ko", "ar", "be", "bg", "cs",
        "da", "el", "et", "fa", "fi", "he", "hi", "hr", "hu", "hy", "id", "ka", "kk", "lt", "lv", "nl", "no",
        "sk", "sl", "sr", "sv", "tr", "vi"]
    /// Those of them among TranslateGemma's 55.
    public static let gemmaTargets = widelyTranslated.filter { !["be", "hy", "ka", "kk"].contains($0) }
    /// Those of them among HY-MT1.5's 33: no Romanian.
    public static let hyMTTargets = ["en", "ru", "uk", "de", "es", "fr", "it", "pt", "pl", "zh", "ja", "ko", "ar",
                                     "cs", "fa", "he", "hi", "id", "kk", "nl", "tr", "vi"]
    /// The ten Qwen3-TTS speaks.
    public static let qwen3TTSLanguages = ["zh", "en", "fr", "de", "it", "ja", "ko", "pt", "ru", "es"]
    /// Those translated into that Higgs TTS 3 read with under 10% of words
    /// wrong in Boson's cloning test of 110 languages (Higgs-Multilingual,
    /// 2026-12-02): all but Hebrew (11%).
    public static let higgsTTSLanguages = widelyTranslated.filter { $0 != "he" }

    /// In the order Settings and the Live page list them.
    public static let all = [sonioxCaptions, elevenLabsCaptions, geminiCaptions, openAICaptions,
                             gigaamMultilingual, gigaamV4, parakeetV3, testWords, gptLuna, claudeHaiku, deepSeek, qwen4, deepSeekLocal,
                             madlad, hyMT, translateGemma, qwen3TTS, higgsTTS]
    public static let cloudTranslators = all.filter { $0.cloud != nil && $0.model == .translation }
    public static let cloudCaptioners = all.filter { $0.cloud != nil && $0.model == .recognition }

    public static func of(_ model: Model) -> [EnginePackage] { all.filter { $0.model == model } }

    public static func named(_ id: String) -> EnginePackage? { all.first { $0.id == id } }
}

/// Where the app keeps what it sets up, under one folder the user picks:
///
///     engines/<package id>/venv          its Python environment
///     engines/<package id>/setup.json    what was set up, and where
///     python/                            the Pythons the environments use
///     cache/                             downloaded packages, reused
///
/// The weights are not there: they go to Hugging Face's own cache (`hub`),
/// where `hf` and other apps keep theirs, so a model is on disk once.
public struct EngineStore: Sendable {
    public let root: URL
    /// Hugging Face's cache of models, shared with other apps.
    public let hub: URL
    /// Caches of their own for some weights, by locator, in place of `hub`.
    public let hubs: [String: URL]

    public init(root: URL, hub: URL = EngineStore.hubCache(), hubs: [String: URL] = [:]) {
        self.root = root
        self.hub = hub
        self.hubs = hubs
    }

    /// The cache `weights` are in: their own, else the one for all.
    public func hub(_ weights: EnginePackage.Weights) -> URL { hubs[weights.locator] ?? hub }

    /// `weights` by the cache they are in, each with a store of that cache alone.
    private func caches(_ weights: [EnginePackage.Weights]) -> [(store: EngineStore, weights: [EnginePackage.Weights])] {
        Dictionary(grouping: weights) { hub($0).standardizedFileURL }
            .map { (EngineStore(root: root, hub: $0.key), $0.value) }
    }

    /// Where Hugging Face's own tools keep models: $HF_HUB_CACHE, else
    /// $HF_HOME/hub, else ~/.cache/huggingface/hub.
    public static func hubCache(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let path = { (value: String) in URL(fileURLWithPath: (value as NSString).expandingTildeInPath, isDirectory: true) }
        if let cache = environment["HF_HUB_CACHE"], !cache.isEmpty { return path(cache) }
        if let home = environment["HF_HOME"], !home.isEmpty { return path(home).appendingPathComponent("hub", isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
    }

    /// The models' cache in a folder the user picked: a Hugging Face cache
    /// itself, or the "hub" in it, where Hugging Face keeps one; an empty
    /// folder becomes one, and any other gets a "hub" folder of its own. For
    /// a model's own folder, or one in it, the cache the model is in.
    public static func cache(in folder: URL) -> URL {
        let parts = folder.standardizedFileURL.pathComponents
        if let model = parts.firstIndex(where: { $0.hasPrefix("models--") }) {
            return URL(fileURLWithPath: NSString.path(withComponents: Array(parts[..<model])), isDirectory: true)
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let hub = folder.appendingPathComponent("hub", isDirectory: true)
        if names.contains(where: { $0.hasPrefix("models--") }) { return folder }
        if names.contains("hub") { return hub }
        return names.allSatisfy { $0.hasPrefix(".") } && !isDisk(folder) ? folder : hub
    }

    private static func isDisk(_ folder: URL) -> Bool {
        (try? folder.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
    }

    /// The disk `folder` is on, when it isn't connected: the folder can't be
    /// reached. Nil for one that can, or is only not made yet.
    public static func missingDisk(_ folder: URL) -> String? {
        let parts = folder.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes",
              !isDisk(URL(fileURLWithPath: "/Volumes/" + parts[2], isDirectory: true)) else { return nil }
        return parts[2]
    }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiveTranslate", isDirectory: true)
    }

    public func folder(_ package: EnginePackage) -> URL {
        root.appendingPathComponent("engines/\(package.id)", isDirectory: true)
    }

    public func python(_ package: EnginePackage) -> URL {
        folder(package).appendingPathComponent("venv/bin/python")
    }

    /// The weights' folder in their Hugging Face cache: models--<owner>--<name>,
    /// as Hugging Face names it.
    public func folder(_ weights: EnginePackage.Weights) -> URL {
        hub(weights).appendingPathComponent("models--" + weights.repository.replacingOccurrences(of: "/", with: "--"),
                                   isDirectory: true)
    }

    /// Whether the weights are in the cache: for weights that name their
    /// files, those files, each part of a split one.
    public func has(_ weights: EnginePackage.Weights) -> Bool {
        guard weights.files.isEmpty else {
            let found = files(weights)
            return !found.isEmpty && found.allSatisfy { file in
                // "…-00001-of-00002.gguf": every part is there.
                guard let parts = Self.parts(file.lastPathComponent) else { return true }
                return found.filter { Self.parts($0.lastPathComponent) == parts }.count == parts
            }
        }
        let snapshots = folder(weights).appendingPathComponent("snapshots")
        return ((try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? []).contains { !$0.hasPrefix(".") }
    }

    /// The files of weights that name theirs, as the cache's snapshot links
    /// them (each a link to its blob), downloaded whole; none for others.
    /// Several sets of weights may share one repository: a GGUF repository
    /// has a folder for each quantization.
    public func files(_ weights: EnginePackage.Weights) -> [URL] {
        guard !weights.files.isEmpty else { return [] }
        let snapshots = folder(weights).appendingPathComponent("snapshots")
        let revisions = weights.revision.map { [$0] }
            ?? ((try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? [])
        var found: [URL] = []
        for revision in revisions {
            let snapshot = snapshots.appendingPathComponent(revision)
            guard let items = FileManager.default.enumerator(atPath: snapshot.path) else { continue }
            for case let path as String in items
            // Not "._name": macOS keeps a file's attributes in one beside it
            // on a disk of another system's format (exFAT).
            where weights.files.contains(where: { fnmatch($0, path, 0) == 0 })
                && !(path as NSString).lastPathComponent.hasPrefix("._") {
                let file = snapshot.appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: file.resolvingSymlinksInPath().path) { found.append(file) }
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    /// How many parts a split file has, from its name ("-00001-of-00003").
    static func parts(_ name: String) -> Int? {
        guard let range = name.range(of: #"-\d{5}-of-(\d{5})"#, options: .regularExpression) else { return nil }
        return Int(name[range].suffix(5))
    }

    private func record(_ package: EnginePackage) -> URL { folder(package).appendingPathComponent("setup.json") }

    public struct Record: Codable, Equatable, Sendable {
        public var setup: Int
        /// The folder it was set up in: an environment moved with the folder
        /// points at the old one, and needs setting up again.
        public var root: String
    }

    public enum Installed: Equatable, Sendable {
        case no
        /// Set up, but by an older app or in another folder: Set Up again
        /// (quick: its weights are kept).
        case stale
        case yes
    }

    public func installed(_ package: EnginePackage) -> Installed {
        guard let data = try? Data(contentsOf: record(package)),
              let record = try? JSONDecoder().decode(Record.self, from: data) else { return .no }
        guard FileManager.default.isExecutableFile(atPath: python(package).path) else { return .stale }
        return record.setup == package.setup && record.root == root.path ? .yes : .stale
    }

    public func markInstalled(_ package: EnginePackage) throws {
        let data = try JSONEncoder().encode(Record(setup: package.setup, root: root.path))
        try data.write(to: record(package), options: .atomic)
    }

    public enum RemovalError: LocalizedError {
        case unreadable(String)
        case needed(String)
        case busy

        public var errorDescription: String? {
            switch self {
            case .unreadable(let path):
                "nothing was deleted, as what else uses its files can't be checked (\(path) can't be read)"
            case .needed(let name): "nothing was deleted, as another model in Hugging Face's cache uses the files of \(name)"
            case .busy: "a file it shared is in use by another download, and stays"
            }
        }
    }

    /// Deletes its environment and setup if `engine`, and `weights`: never a
    /// file that anything staying in the cache uses. What to delete is settled
    /// before any of it goes, so a check that fails deletes nothing. Files it
    /// had in the store the cache's repositories share go once nothing else
    /// links to them.
    public func remove(_ package: EnginePackage, engine: Bool = true, weights: [EnginePackage.Weights] = []) throws {
        let caches = try caches(weights).map { cache in (store: cache.store, going: try cache.store.going(cache.weights)) }
        let folders = engine ? [folder(package).path] : []
        for path in caches.flatMap({ $0.going.links + $0.going.blobs + $0.going.folders }) + folders
        where (try? FileManager.default.attributesOfItem(atPath: path)) != nil {
            try FileManager.default.removeItem(atPath: path)
        }
        for cache in caches {
            for path in cache.going.stored { try cache.store.sweep(path) }
        }
    }

    /// The files Hugging Face's repositories share: blobs/<2 digits>/<hash>,
    /// each with a list of what uses it (.refs) and a lock (.lock), in a
    /// folder it marks as its own (huggingface_hub's utils/_shared_blobs.py).
    private var sharedStore: String { Self.place(hub.appendingPathComponent("blobs")) }

    /// Whether `path` is a file of the shared store, laid out as this app knows it.
    private func isStored(_ path: String) -> Bool {
        guard path.hasPrefix(sharedStore + "/"),
              path.dropFirst(sharedStore.count + 1).range(of: #"^([0-9a-f]{2})/\1[0-9a-f]{62}$"#, options: .regularExpression) != nil,
              (try? String(contentsOfFile: sharedStore + "/.huggingface-shared-blobs", encoding: .utf8)) == "1\n",
              FileManager.default.isReadableFile(atPath: path + ".refs") else { return false }
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeRegular
    }

    /// Deletes a file of the shared store if no link in the cache points to
    /// it, looking again under Hugging Face's own lock: a download may have
    /// linked to it since.
    private func sweep(_ path: String) throws {
        guard isStored(path) else { return }
        let lock = open(path + ".lock", O_WRONLY | O_CREAT | O_NOFOLLOW, 0o666)
        guard lock >= 0 else { throw RemovalError.busy }
        defer { close(lock) }
        var tries = 0
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            tries += 1
            guard tries < 20 else { throw RemovalError.busy }
            usleep(50_000)
        }
        defer { flock(lock, LOCK_UN) }
        guard try !links().values.contains(path) else { return }
        try FileManager.default.removeItem(atPath: path)
        try? FileManager.default.removeItem(atPath: path + ".refs")
    }

    /// How many of the bytes of `weights` stay on disk when it is removed
    /// along with `others`: files another model uses.
    public func kept(_ weights: EnginePackage.Weights, removing others: [EnginePackage.Weights] = []) -> Int64 {
        if !hubs.isEmpty {
            let cache = hub(weights).standardizedFileURL
            return EngineStore(root: root, hub: cache)
                .kept(weights, removing: others.filter { hub($0).standardizedFileURL == cache })
        }
        let all = size(weights)
        guard let going = try? going(others.contains(weights) ? others : others + [weights]) else { return all }
        let own: [String]
        if weights.files.isEmpty {
            let blobs = folder(weights).appendingPathComponent("blobs")
            own = ((try? FileManager.default.contentsOfDirectory(atPath: blobs.path)) ?? [])
                .map { Self.place(blobs.appendingPathComponent($0)) }
        } else {
            own = files(weights).compactMap(Self.target)
        }
        let freed = Set(own).filter { blob in
            going.blobs.contains(blob) || going.folders.contains { blob.hasPrefix($0 + "/") }
        }
        // A blob that links to the shared store frees the file there, if it goes.
        let files = Set(freed.compactMap { blob -> String? in
            guard let stored = Self.target(URL(fileURLWithPath: blob)) else { return blob }
            return going.stored.contains(stored) ? stored : nil
        })
        return max(0, all - files.reduce(0) { total, file in
            total + Int64((try? URL(fileURLWithPath: file)
                .resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        })
    }

    /// What removing `weights` deletes. Weights with a repository to
    /// themselves: its folder. Weights that name their files: those links,
    /// and each blob no other link in the cache points to (quantizations can
    /// have a part in common, kept once). And what only those used in the
    /// shared store. For weights in this store's `hub` (see `caches`).
    private func going(_ weights: [EnginePackage.Weights]) throws
        -> (links: [String], blobs: [String], folders: [String], stored: [String]) {
        guard !weights.isEmpty, FileManager.default.fileExists(atPath: hub.path) else { return ([], [], [], []) }
        let all = try links()
        let folders = weights.filter(\.files.isEmpty).map { Self.place(folder($0)) }
        let named = weights.filter { !$0.files.isEmpty }
        let files = named.flatMap(files)
        let gone = Set(files.map(Self.place))
        let goes = { (path: String) in gone.contains(path) || folders.contains { path.hasPrefix($0 + "/") } }
        // What the links that stay point to.
        let needed = Set(all.filter { !goes($0.key) }.values)
        for weights in weights {
            let own = weights.files.isEmpty ? [Self.place(folder(weights))] : self.files(weights).map(Self.place)
            let used = own.contains { path in
                needed.contains { $0 == path || path.hasPrefix($0 + "/")
                    || (weights.files.isEmpty && $0.hasPrefix(path + "/")) }
            }
            if used { throw RemovalError.needed(weights.name) }
        }
        let blobs = Set(files.compactMap(Self.target)).subtracting(needed)
        let (leaving, staying) = all.reduce(into: (Set<String>(), Set<String>())) { targets, link in
            if goes(link.key) || blobs.contains(link.key) { targets.0.insert(link.value) } else { targets.1.insert(link.value) }
        }
        let stored = leaving.subtracting(staying).filter(isStored)
        return (gone.sorted(), blobs.sorted(), folders, stored.sorted())
    }

    /// Every link in the cache's repositories, and where it points: a
    /// snapshot's to its blob, a blob's to the shared store. Throws if any of
    /// it can't be read.
    private func links() throws -> [String: String] {
        var links: [String: String] = [:]
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: hub.path) } catch {
            throw RemovalError.unreadable(hub.path)
        }
        // "models--owner--name", and datasets and spaces likewise.
        for name in names where name.contains("--") {
            var unreadable: URL?
            guard let items = FileManager.default.enumerator(
                at: hub.appendingPathComponent(name), includingPropertiesForKeys: [.isSymbolicLinkKey], options: [],
                errorHandler: { url, error in
                    // Gone since it was listed (a download's temporary file) is fine.
                    if (error as? CocoaError)?.code == .fileReadNoSuchFile { return true }
                    unreadable = url
                    return false
                }) else { throw RemovalError.unreadable(name) }
            for case let item as URL in items
            where (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                guard let target = Self.target(item) else { throw RemovalError.unreadable(item.path) }
                links[Self.place(item)] = target
            }
            if let unreadable { throw RemovalError.unreadable(unreadable.path) }
        }
        return links
    }

    /// A path to compare by: its folder's links followed, not its own.
    private static func place(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
    }

    /// Where a link points, one step; nil for a plain file.
    private static func target(_ link: URL) -> String? {
        guard let path = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
        let folder = link.deletingLastPathComponent().resolvingSymlinksInPath()
        return place(URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL)
    }

    /// The repository's unfinished files and their bytes on disk: those
    /// arriving, and any a stopped download left behind (never resumed).
    func unfinished(_ weights: EnginePackage.Weights) -> [String: Int64] {
        let blobs = folder(weights).appendingPathComponent("blobs")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: blobs.path)) ?? []
        return names.filter { $0.hasSuffix(".incomplete") }.reduce(into: [:]) { sizes, name in
            sizes[name] = Int64((try? blobs.appendingPathComponent(name)
                .resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
    }

    /// How much of `weights` a download has brought: their own files, and
    /// what is arriving. Not the repository's other weights, nor the files in
    /// `leftovers`, unfinished before the download began.
    func arrived(_ weights: EnginePackage.Weights, leftovers: Set<String>) -> Int64 {
        let unfinished = unfinished(weights)
        guard weights.files.isEmpty else {
            return size(weights) + unfinished.filter { !leftovers.contains($0.key) }.values.reduce(0, +)
        }
        return size(weights) - unfinished.filter { leftovers.contains($0.key) }.values.reduce(0, +)
    }

    /// Bytes on disk under `url`.
    public static func size(of url: URL) -> Int64 {
        guard let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey],
                                                         options: [], errorHandler: nil) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in items {
            total += Int64((try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Its environment alone: Python and packages, in the app's folder.
    public func size(_ package: EnginePackage) -> Int64 { Self.size(of: folder(package)) }

    /// The weights on disk, in the shared cache: a file another download
    /// stored in the cache's shared blobs, and linked to, counts too.
    public func size(_ weights: EnginePackage.Weights) -> Int64 {
        guard weights.files.isEmpty else {
            return files(weights).reduce(0) { total, file in
                total + Int64((try? file.resolvingSymlinksInPath()
                    .resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
            }
        }
        let folder = folder(weights)
        guard let items = FileManager.default.enumerator(at: folder.appendingPathComponent("blobs"),
                                                         includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                         options: [], errorHandler: nil) else { return Self.size(of: folder) }
        var linked: Int64 = 0
        for case let item as URL in items
        where (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            linked += Int64((try? item.resolvingSymlinksInPath()
                .resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return Self.size(of: folder) + linked
    }

    /// What a worker runs with. Offline once set up: the weights are here, and
    /// nothing is fetched while the app runs. Downloading (setup), Hugging
    /// Face's Xet transfer is off: it assembles each file only at the end,
    /// where a plain download grows on disk as it arrives, which is how its
    /// progress and speed are measured. `token` is the user's Hugging Face
    /// token, if they gave one: higher limits, faster downloads.
    public func environment(_ weights: EnginePackage.Weights?, offline: Bool, token: String? = nil) -> [String: String] {
        var environment = [
            "HF_HUB_CACHE": (weights.map(hub) ?? hub).path,
            "HF_HUB_OFFLINE": offline ? "1" : "0",
            "HF_HUB_DISABLE_TELEMETRY": "1",
            "PYTHONNOUSERSITE": "1",
        ]
        if !offline {
            environment["HF_HUB_DISABLE_XET"] = "1"
            if let token, !token.isEmpty { environment["HF_TOKEN"] = token }
        }
        return environment
    }

    /// For uv: its Pythons and cache here, no user config read. And no
    /// /usr/bin on its PATH: after downloading a Python, uv runs
    /// install_name_tool on its library, and on a Mac without the developer
    /// tools /usr/bin/install_name_tool is a stand-in that asks to install
    /// them. Not found, uv skips that step with a warning; it only matters for
    /// compiling against that Python, and the engines install prebuilt packages.
    public var uvEnvironment: [String: String] {
        [
            "PATH": "/bin:/usr/sbin:/sbin",
            "UV_PYTHON_INSTALL_DIR": root.appendingPathComponent("python").path,
            "UV_CACHE_DIR": root.appendingPathComponent("cache").path,
            "UV_NO_CONFIG": "1",
            "UV_MANAGED_PYTHON": "1",
            "UV_PYTHON_DOWNLOADS": "automatic",
        ]
    }

    /// Moves everything to `destination`, which must be empty or missing. The
    /// environments then point at the old folder: each package needs a quick
    /// Set Up again (installed → .stale), its weights moved with it.
    public func move(to destination: URL) throws {
        let manager = FileManager.default
        guard !destination.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else {
            throw StoreError.inside
        }
        if manager.fileExists(atPath: destination.path) {
            let contents = try manager.contentsOfDirectory(atPath: destination.path).filter { $0 != ".DS_Store" }
            guard contents.isEmpty else { throw StoreError.notEmpty(destination.path) }
            try manager.removeItem(at: destination)
        }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: root.path) {
            try manager.moveItem(at: root, to: destination)
        }
    }

    public enum StoreError: LocalizedError {
        case notEmpty(String)
        case inside
        public var errorDescription: String? {
            switch self {
            case .inside: "Choose a folder outside the current one"
            case .notEmpty(let path): "Choose an empty folder: \(path) already has files in it"
            }
        }
    }
}
