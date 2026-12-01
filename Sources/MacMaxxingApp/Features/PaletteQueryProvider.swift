import Foundation

/// A feature that answers free-text queries typed into the command palette (files, emoji, units…).
@MainActor
protocol PaletteQueryProvider: AnyObject {
    func results(for query: String) async -> [PaletteCommand]
    /// How many rows this provider may contribute (emoji lists show their recents).
    var resultLimit: Int { get }
    /// Slower answers, asked only after every provider's first results are shown (files on external disks).
    func followUpResults(for query: String) async -> [PaletteCommand]
}

extension PaletteQueryProvider {
    func followUpResults(for query: String) async -> [PaletteCommand] { [] }
    var resultLimit: Int { PaletteResultMerger.providerResultLimit }
}

/// Pure ordering of the palette rows so it can be unit-tested.
/// Order: calculator row, provider results (each provider capped), then the static matches.
enum PaletteResultMerger {
    static let providerResultLimit = 8

    /// `leadingMatches` are static commands that matched the query strongly; they go right after the calculator.
    static func merge(calculator: PaletteCommand?, leadingMatches: [PaletteCommand] = [],
                      providerResults: [[PaletteCommand]],
                      staticMatches: [PaletteCommand], limitPerProvider: Int = providerResultLimit) -> [PaletteCommand] {
        var seen = Set<String>()
        var merged: [PaletteCommand] = []
        if let calculator { merged.append(calculator); seen.insert(calculator.id) }
        for command in leadingMatches where seen.insert(command.id).inserted { merged.append(command) }
        for results in providerResults {
            for command in results.prefix(limitPerProvider) where seen.insert(command.id).inserted {
                merged.append(command)
            }
        }
        for command in staticMatches where seen.insert(command.id).inserted { merged.append(command) }
        return merged
    }
}

/// Asks the providers in two rounds so a slow source never holds the quick ones back:
/// every provider's first answer is published together, then each follow-up adds its rows when it arrives.
@MainActor
enum PaletteProviderCollector {
    static func collect(query: String, providers: [any PaletteQueryProvider],
                        publish: ([[PaletteCommand]]) -> Void) async {
        var collected: [[PaletteCommand]] = []
        for provider in providers {
            let results = await provider.results(for: query)
            guard !Task.isCancelled else { return }
            collected.append(Array(results.prefix(provider.resultLimit)))
        }
        publish(collected)
        for provider in providers {
            let results = await provider.followUpResults(for: query)
            guard !Task.isCancelled else { return }
            guard !results.isEmpty else { continue }
            collected.append(Array(results.prefix(provider.resultLimit)))
            publish(collected)
        }
    }
}
