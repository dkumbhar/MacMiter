import Foundation

/// Ephemeral display metadata. The registry's session ID is the only identity used for focus.
package struct WindowSearchCandidate: Equatable, Identifiable, Sendable {
    package let id: WindowID
    package let appName: String
    package let title: String?
    package let isMinimized: Bool

    package init(id: WindowID, appName: String, title: String?, isMinimized: Bool) {
        self.id = id
        self.appName = appName
        self.title = title
        self.isMinimized = isMinimized
    }
}

/// Pure Find Window state. Input is in MRU order; ties preserve that order.
package struct WindowSearchState: Sendable {
    private var candidates: [WindowSearchCandidate] = []
    /// Folded app/title text per candidate, computed once per refresh instead of once per keystroke.
    private var folded: [(app: String, title: String)] = []
    private var query = ""
    package private(set) var results: [WindowSearchCandidate] = []
    package private(set) var selectedID: WindowID?

    package init() {}

    package mutating func replaceCandidates(_ candidates: [WindowSearchCandidate]) {
        self.candidates = candidates
        self.folded = candidates.map { (Self.normalized($0.appName), Self.normalized($0.title ?? "")) }
        updateResults(preservingSelection: true)
    }

    package mutating func updateQuery(_ query: String) {
        let normalized = Self.normalized(query)
        guard self.query != normalized else { return }
        self.query = normalized
        updateResults(preservingSelection: false)
    }

    package mutating func moveSelection(forward: Bool) {
        guard !results.isEmpty else { return }
        guard let current = results.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = forward ? results.first?.id : results.last?.id
            return
        }
        let step = forward ? 1 : -1
        selectedID = results[(current + step + results.count) % results.count].id
    }

    private mutating func updateResults(preservingSelection: Bool) {
        if query.isEmpty {
            results = candidates
        } else {
            let terms = query.split(whereSeparator: \.isWhitespace)
            let ranked = folded.indices.compactMap { index -> (index: Int, rank: Int)? in
                let (app, title) = folded[index]
                if app == query || title == query { return (index, 0) }
                if app.hasPrefix(query) || title.hasPrefix(query) { return (index, 1) }
                guard terms.allSatisfy({ app.contains($0) || title.contains($0) }) else { return nil }
                return (index, 2)
            }
            results = ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map { candidates[$0.index] }
        }
        if !preservingSelection || !results.contains(where: { $0.id == selectedID }) {
            selectedID = results.first?.id
        }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
