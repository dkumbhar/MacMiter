import SwiftUI

/// Renders a keyboard shortcut string (e.g. "⌃⌥←", "⌥⇥", "⌃⌘↑") as individual macOS-style keycap badges.
struct KeycapView: View {
    let chord: String
    /// When true, renders larger badges with readable key names (e.g. "⌃ Ctrl", "⇥ Tab").
    var prominent: Bool = false

    var body: some View {
        HStack(spacing: prominent ? 6 : 4) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                keycap(for: token)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenDescription(for: chord))
    }

    @ViewBuilder
    private func keycap(for token: String) -> some View {
        let label = prominent ? Self.shortLabel(for: token) : nil
        HStack(spacing: 4) {
            Text(token)
                .font(prominent ? .callout.weight(.semibold) : .caption.weight(.semibold).monospaced())
            if let label {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, prominent ? (label == nil ? 10 : 9) : (token.count > 1 ? 7 : 6))
        .padding(.vertical, prominent ? 5 : 3)
        .frame(minWidth: prominent ? 30 : 20, minHeight: prominent ? 28 : 20)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: prominent ? 6 : 4.5))
        .overlay(
            RoundedRectangle(cornerRadius: prominent ? 6 : 4.5)
                .stroke(Color.primary.opacity(0.22), lineWidth: prominent ? 1 : 0.8)
        )
        .shadow(color: .black.opacity(0.1), radius: prominent ? 1 : 0.5, y: 1)
    }

    private var tokens: [String] { Self.tokenize(chord) }

    static func spokenDescription(for chord: String) -> String {
        tokenize(chord).map(spokenName(for:)).joined(separator: " + ")
    }

    private static func tokenize(_ chord: String) -> [String] {
        var result: [String] = []
        var iterator = chord.makeIterator()
        while let char = iterator.next() {
            if char == "S" {
                // Handle "Space"
                var word = "S"
                while let next = iterator.next() {
                    word.append(next)
                    if word == "Space" { break }
                }
                result.append(word)
            } else {
                result.append(String(char))
            }
        }
        return result.isEmpty ? [chord] : result
    }

    private static func shortLabel(for token: String) -> String? {
        switch token {
        case "⌃": "Ctrl"
        case "⌥": "Opt"
        case "⇧": "Shift"
        case "⌘": "Cmd"
        case "⇥": "Tab"
        case "↩": "Return"
        case "⌫": "Delete"
        case "⎋": "Esc"
        default: nil
        }
    }

    private static func spokenName(for token: String) -> String {
        switch token {
        case "⌃": "Control"
        case "⌥": "Option"
        case "⇧": "Shift"
        case "⌘": "Command"
        case "⇥": "Tab"
        case "↩": "Return"
        case "⌫": "Delete"
        case "⎋": "Escape"
        case "←": "Left Arrow"
        case "→": "Right Arrow"
        case "↑": "Up Arrow"
        case "↓": "Down Arrow"
        default: token
        }
    }
}
