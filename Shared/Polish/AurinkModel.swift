import Foundation

/// The Aurink 1 on-device language models: the two tiers the app offers, and the
/// one place that maps a tier onto the GGUF file that has to be on disk.
///
/// Both tiers are the same model family at different sizes, run locally through
/// llama.cpp behind `LlamaBridge`. Nothing here talks to a network.
///
/// `llmSpecID` is the `ModelCatalog` entry, so the download layer, the model
/// picker and the engine that loads the weights cannot drift apart: pick a tier,
/// and the file it needs is that entry's file.
enum AurinkModelID: String, CaseIterable, Sendable {
    /// Aurink 1 Light - 0.8B. Smallest and fastest; the tier for a phone that is
    /// also running the recogniser.
    case light
    /// Aurink 1 Pro - 2B. The default: noticeably better rewriting and summary.
    case pro

    var displayName: String {
        switch self {
        case .light: return "Aurink 1 Light"
        case .pro: return "Aurink 1 Pro"
        }
    }

    /// Parameter count as shown on the model row.
    var parameters: String {
        switch self {
        case .light: return "0.8B"
        case .pro: return "2B"
        }
    }

    var tagline: String {
        switch self {
        case .light: return "最快、最省記憶體,適合逐句潤飾"
        case .pro: return "預設。改寫與整理品質較好"
        }
    }

    /// `ModelCatalog` entry that names this tier's GGUF.
    var llmSpecID: String {
        switch self {
        case .light: return "llm-qwen3.5-0.8b-q4-k-m"
        case .pro: return "llm-qwen3.5-2b-q4-k-m"
        }
    }

    var spec: ModelSpec? { ModelCatalog.spec(llmSpecID) }

    /// The tier a catalog id belongs to, when it is one of ours. Catalog entries
    /// outside the lineup (the extra Qwen sizes) return nil.
    static func forSpec(_ id: String) -> AurinkModelID? {
        allCases.first { $0.llmSpecID == id }
    }
}

extension ModelSpec {
    /// The Aurink 1 tier this catalog entry holds, when it is part of the lineup.
    var aurinkTier: AurinkModelID? { AurinkModelID.forSpec(id) }
}
