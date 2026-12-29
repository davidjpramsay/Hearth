import SwiftUI

enum LetterMark: String {
    case exact = "Right spot"
    case elsewhere = "Move this letter"
    case absent = "No match"
    var color: Color {
        switch self {
        case .exact: .pine
        case .elsewhere: .ochre
        case .absent: Color(white: 0.33)
        }
    }
    var icon: String {
        switch self {
        case .exact: "checkmark"
        case .elsewhere: "arrow.left.and.right"
        case .absent: "minus"
        }
    }
}

struct LetterRound: Codable, Equatable {
    let snapshot: String
    var index = 0
    var guesses: [String] = []
    var draft = ""

    static func marks(_ guess: String, answer: String) -> [LetterMark] {
        guard guess.count == 5, answer.count == 5 else { return [] }
        let tiles = Array(guess)
        let target = Array(answer)
        var spare: [Character: Int] = [:]
        var result = Array(repeating: LetterMark.absent, count: 5)
        for i in target.indices {
            if tiles[i] == target[i] { result[i] = .exact } else { spare[target[i], default: 0] += 1 }
        }
        for i in tiles.indices where result[i] != .exact && spare[tiles[i], default: 0] > 0 {
            result[i] = .elsewhere
            spare[tiles[i], default: 0] -= 1
        }
        return result
    }
    func finished(_ answer: String) -> Bool { guesses.count >= 6 || guesses.contains(answer) }

    mutating func play(_ input: String, answer: String, allowed: Set<String>) -> String? {
        if finished(answer) { return "This round is complete." }
        guard input.wholeMatch(of: /[a-z]{5}/) != nil else { return "Use five letters." }
        guard allowed.contains(input) else { return "Try another word from your list." }
        guard !guesses.contains(input) else { return "You tried this one already." }
        guesses.append(input)
        draft = ""
        return nil
    }
    static func restored(_ input: Self?, words: Wire.WordGuessSnapshot, allowed: Set<String>) -> Self {
        let fresh = Self(snapshot: words.id)
        guard let input, words.answers.indices.contains(input.index), input.snapshot == words.id,
            input.guesses.count <= 6, input.draft.wholeMatch(of: /[a-z]{0,5}/) != nil
        else { return fresh }
        let answer = words.answers[input.index]
        var result = Self(snapshot: words.id, index: input.index)
        for word in input.guesses {
            if result.play(word, answer: answer, allowed: allowed) != nil { return fresh }
        }
        if result.finished(answer) && !input.draft.isEmpty { return fresh }
        result.draft = input.draft
        return result
    }
}

struct WordGuessGame: View {
    let shelf: GameShelf
    var body: some View {
        Remote(Wire.WordGuessCatalogue.self, "/games/word-guess") { data in
            if let words = data.snapshot, !words.answers.isEmpty {
                LetterBoard(words: words, shelf: shelf, stale: data.status == "stale").id(words.id)
            } else {
                MissingGame(name: "words")
            }
        }
    }
}

private struct LetterBoard: View {
    private static let key = "guess"
    let words: Wire.WordGuessSnapshot
    let shelf: GameShelf
    let stale: Bool
    let allowed: Set<String>
    @State private var round: LetterRound
    @State private var notice: String?
    @State private var confirm = false
    @State private var saved = true
    @FocusState private var focused: Bool

    init(words: Wire.WordGuessSnapshot, shelf: GameShelf, stale: Bool) {
        self.words = words
        self.shelf = shelf
        self.stale = stale
        let allowed = Set(words.allowedGuesses)
        self.allowed = allowed
        _round = State(initialValue: .restored(shelf.read(Self.key), words: words, allowed: allowed))
    }

    var body: some View {
        let answer = words.answers[round.index]
        HomePage {
            Heading("Word \(round.index + 1)", "\(round.guesses.count) of 6 tries")
            if stale { Quiet("Using the last available word list.", icon: "clock") }
            if !saved { GameSaveWarning() }
            Panel {
                if round.guesses.isEmpty {
                    Intro(
                        icon: "textformat.abc", title: "Find the five-letter word",
                        caption: "Each guess gives you clues. You have six tries.")
                }
                ForEach(round.guesses, id: \.self) { guess in
                    GuessLine(guess: guess, answer: answer)
                }
                if round.finished(answer) {
                    Text(
                        round.guesses.contains(answer)
                            ? "You got it!" : "The word was \(answer.uppercased())."
                    )
                    .font(.title2.bold())
                    PrimaryAction("Next word") {
                        round = LetterRound(
                            snapshot: words.id, index: (round.index + 1) % words.answers.count)
                        notice = nil
                    }
                } else {
                    TextField(
                        "Five letters",
                        text: Binding(
                            get: { round.draft.uppercased() },
                            set: { text in
                                round.draft = String(
                                    text.lowercased().filter { $0.isASCII && $0.isLetter }.prefix(5))
                                notice = nil
                            })
                    ).font(.title2.monospaced().bold()).tracking(4).textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center).focused($focused)
                        .keyboardType(.asciiCapable).textInputAutocapitalization(.characters)
                        .autocorrectionDisabled().submitLabel(.go).onSubmit { submit(answer) }
                    if let notice { Quiet(notice, icon: "lightbulb") }
                    PrimaryAction("Guess") { submit(answer) }.disabled(round.draft.count != 5)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach([LetterMark.exact, .elsewhere, .absent], id: \.self) { mark in
                    VStack(spacing: 6) {
                        Image(systemName: mark.icon).font(.caption.bold()).foregroundStyle(.white)
                            .frame(width: 26, height: 26).background(mark.color, in: .circle)
                        Text(mark.rawValue).font(.caption).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity)
                }
            }
            if !round.finished(answer) && (!round.guesses.isEmpty || !round.draft.isEmpty) {
                Button("Restart word") { confirm = true }.frame(minHeight: 44)
                    .confirmationDialog(
                        "Clear your guesses for this word?", isPresented: $confirm, titleVisibility: .visible
                    ) {
                        Button("Restart", role: .destructive) {
                            round = LetterRound(snapshot: words.id, index: round.index)
                            notice = nil
                        }
                    }
            }
        }.onChange(of: round) { _, updated in saved = shelf.save(updated, key: Self.key) }
    }

    private func submit(_ answer: String) {
        let draft = round.draft
        notice = round.play(draft, answer: answer, allowed: allowed)
        focused = false
    }
}

private struct GuessLine: View {
    let guess: String
    let answer: String
    var body: some View {
        HStack(spacing: 5) {
            ForEach(
                Array(zip(Array(guess), LetterRound.marks(guess, answer: answer)).enumerated()), id: \.offset
            ) { _, value in
                VStack(spacing: 3) {
                    Text(String(value.0).uppercased()).font(.title2.bold()).lineLimit(1).minimumScaleFactor(
                        0.5)
                    Image(systemName: value.1.icon).font(.caption2.bold())
                }.frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(.white)
                    .background(value.1.color.gradient, in: .rect(cornerRadius: 12))
                    .accessibilityElement(children: .ignore).accessibilityLabel(
                        "\(String(value.0)), \(value.1.rawValue)")
            }
        }
    }
}
