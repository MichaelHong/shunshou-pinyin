import SwiftUI

struct SpellingPrompt: View {
    let hint: SpellingSuggestion
    let respond: (Bool) -> Void

    var body: some View {
        HStack(spacing: 7) {
            Text("是想输入 \(hint.spelling)（\(hint.text)）吗？")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Button { respond(true) } label: {
                Text("Yes ⌥Y")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Ink.accent, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Yes，使用 \(hint.spelling)")
            Button { respond(false) } label: {
                Text("No ⌥N")
                    .foregroundStyle(Ink.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("No，保留原拼音")
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Ink.tile, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct CandidateRow: View {
    let words: [Candidate]
    let active: Bool
    let selection: Int
    let font: Double
    var compact = false
    let select: (Candidate) -> Void

    var body: some View {
        HStack(spacing: compact ? 4 : 7) {
            ForEach(Array(words.enumerated()), id: \.element.id) { index, candidate in
                Button {
                    select(candidate)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(active ? "\(index + 1)" : "⌥\(index + 1)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .opacity(0.72)
                        Text(candidate.text)
                            .font(.system(size: font, weight: index == selection && active ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.52)
                        if let step = candidate.characterStep {
                            Text(step.reading)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .opacity(0.72)
                        }
                        if candidate.personal && !compact {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 9))
                                .opacity(0.65)
                                .accessibilityLabel("个人词库")
                        }
                    }
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.vertical, compact ? 6 : 9)
                    .foregroundStyle(active && index == selection ? .white : Ink.primary)
                    .background(active && index == selection ? Ink.accent : Ink.tile, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.characterStep.map { candidate.text + "，" + $0.reading } ?? candidate.text)
            }
            Spacer(minLength: 0)
        }
    }
}

enum Ink {
    static let primary = Color(red: 0.11, green: 0.20, blue: 0.17)
    static let muted = Color(red: 0.33, green: 0.39, blue: 0.35)
    static let accent = Color(red: 0.10, green: 0.32, blue: 0.25)
    static let paper = Color(red: 0.97, green: 0.96, blue: 0.92)
    static let tile = Color(red: 0.92, green: 0.94, blue: 0.90)
    static let border = Color(red: 0.86, green: 0.88, blue: 0.83)
}
