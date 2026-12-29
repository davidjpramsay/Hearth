import SwiftUI

struct GroupMoves: Codable, Equatable {
    var attempts: [[Int]] = []
    var order = Array(0..<16)
    var pending: [Int] = []
}

struct GroupRound {
    let puzzle: Wire.WordGroupsPuzzle
    var moves = GroupMoves()
    private(set) var solved: [Int] = []
    private(set) var misses = 0
    var finished: Bool { solved.count == 4 || misses >= 4 }
    var remaining: [Int] {
        let found = Set(solved.flatMap { puzzle.groups[$0].words })
        return moves.order.filter { !found.contains(puzzle.board[$0]) }
    }

    init(_ puzzle: Wire.WordGroupsPuzzle, restoring: GroupMoves? = nil) {
        self.puzzle = puzzle
        guard let saved = restoring, saved.attempts.count <= 8, saved.order.sorted() == Array(0..<16),
            Set(saved.pending).count == saved.pending.count, saved.pending.count <= 4
        else { return }
        var replay = self
        replay.moves.order = saved.order
        for guess in saved.attempts {
            guard !replay.finished, replay.accepts(guess), !replay.repeated(guess) else { return }
            replay.moves.pending = guess
            _ = replay.submit()
        }
        guard saved.pending.allSatisfy(replay.remaining.contains),
            saved.pending.isEmpty || !replay.finished
        else { return }
        replay.moves.pending = saved.pending
        moves = replay.moves
        solved = replay.solved
        misses = replay.misses
    }

    private func accepts(_ guess: [Int]) -> Bool {
        guess.count == 4 && Set(guess).count == 4 && guess.allSatisfy(remaining.contains)
    }
    private func repeated(_ guess: [Int]) -> Bool { moves.attempts.contains { Set($0) == Set(guess) } }

    mutating func toggle(_ index: Int) {
        guard !finished, remaining.contains(index) else { return }
        if moves.pending.contains(index) {
            moves.pending.removeAll { $0 == index }
        } else if moves.pending.count < 4 {
            moves.pending.append(index)
        }
    }
    mutating func submit() -> String {
        let guess = moves.pending
        guard !finished, accepts(guess) else { return "Choose four available words." }
        guard !repeated(guess) else { return "You already tried that group." }
        moves.attempts.append(guess)
        moves.pending = []
        let chosen = Set(guess.map { puzzle.board[$0] })
        let counts = puzzle.groups.map { chosen.intersection($0.words).count }
        if let index = counts.firstIndex(of: 4) {
            solved.append(index)
            return solved.count == 4 ? "All four groups found!" : "That’s a group!"
        }
        misses += 1
        return counts.contains(3) ? "Three belong together." : "Try another set."
    }
}

struct GroupsGame: View {
    let shelf: GameShelf
    @State private var selection: String?
    @State private var picker = false
    @State private var query = ""
    @State private var saved = true
    init(shelf: GameShelf) {
        self.shelf = shelf
        _selection = State(initialValue: shelf.read("chosen-puzzle", as: String.self))
    }
    var body: some View {
        Remote(Wire.GameCatalogue.self, "/games/word-groups") { catalogue in
            let puzzles = catalogue.puzzles.sorted { $0.number < $1.number }
            if let chosen = puzzles.first(where: { $0.id == selection }) ?? puzzles.first,
                chosen.id.isHearthID
            {
                let index = puzzles.firstIndex(of: chosen) ?? 0
                Remote(Wire.WordGroupsPuzzle.self, "/games/word-groups/" + chosen.id) { puzzle in
                    if puzzle.id == chosen.id && puzzle.validGrid {
                        GroupGrid(
                            puzzle: puzzle, shelf: shelf, stale: catalogue.status == "stale",
                            savedChoice: saved,
                            previous: index > 0 ? { select(puzzles[index - 1]) } : nil,
                            next: index + 1 < puzzles.count ? { select(puzzles[index + 1]) } : nil,
                            choose: {
                                query = ""
                                picker = true
                            }
                        ).id(puzzle)
                    } else {
                        MissingGame(name: "puzzles")
                    }
                }.onAppear { if selection != chosen.id { select(chosen) } }
                    .sheet(isPresented: $picker) {
                        SheetFrame(title: "Choose a puzzle") {
                            List(
                                puzzles.filter {
                                    query.isEmpty || "\($0.number)".contains(query) || $0.date.contains(query)
                                }
                            ) { puzzle in
                                SelectedRow(
                                    title: "Puzzle \(puzzle.number) · \(puzzle.date)",
                                    selected: chosen.id == puzzle.id
                                ) {
                                    select(puzzle)
                                    picker = false
                                }
                            }.searchable(text: $query, prompt: "Number or date")
                        }
                    }
            } else {
                MissingGame(name: "puzzles")
            }
        }
    }
    private func select(_ puzzle: Wire.WordGroupsPuzzleIdentity) {
        selection = puzzle.id
        saved = shelf.save(puzzle.id, key: "chosen-puzzle")
    }
}

extension Wire.WordGroupsPuzzle {
    var validGrid: Bool {
        let words = groups.flatMap(\.words)
        return groups.count == 4 && groups.allSatisfy { $0.words.count == 4 } && board.count == 16
            && Set(board).count == 16 && Set(board) == Set(words)
    }
    var storageKey: String { GameShelf.fingerprint([id] + board + groups.flatMap(\.words)) }
}

private struct GroupGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let shelf: GameShelf
    let stale: Bool
    let savedChoice: Bool
    let previous: (() -> Void)?
    let next: (() -> Void)?
    let choose: () -> Void
    @State private var round: GroupRound
    @State private var feedback = ""
    @State private var saved = true
    @State private var restart = false
    private var puzzle: Wire.WordGroupsPuzzle { round.puzzle }
    init(
        puzzle: Wire.WordGroupsPuzzle, shelf: GameShelf, stale: Bool, savedChoice: Bool,
        previous: (() -> Void)?, next: (() -> Void)?, choose: @escaping () -> Void
    ) {
        self.shelf = shelf
        self.stale = stale
        self.savedChoice = savedChoice
        self.previous = previous
        self.next = next
        self.choose = choose
        _round = State(initialValue: GroupRound(puzzle, restoring: shelf.read(puzzle.storageKey)))
    }

    var body: some View {
        HomePage {
            HStack {
                Button {
                    previous?()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(previous == nil).accessibilityLabel("Previous puzzle")
                Spacer()
                Button("Puzzle \(puzzle.number)", systemImage: "list.number", action: choose).font(.headline)
                Spacer()
                Button {
                    next?()
                } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(next == nil).accessibilityLabel("Next puzzle")
            }
            if !saved || !savedChoice { GameSaveWarning() }
            if stale { Quiet("Using the last available puzzles.", icon: "clock") }
            if round.finished {
                Heading(
                    round.solved.count == 4 ? "All groups found!" : "Round over", "\(round.solved.count) of 4"
                )
            }
            let groups = round.finished ? Array(puzzle.groups.indices) : round.solved
            ForEach(groups, id: \.self) { index in
                let group = puzzle.groups[index]
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        group.category,
                        systemImage: round.solved.contains(index) ? "checkmark.circle.fill" : "lightbulb"
                    ).font(.headline)
                    Text(group.words.joined(separator: " · ")).font(.callout)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.pine.opacity(0.14), in: .rect(cornerRadius: 14))
            }
            if !round.finished {
                let count = typeSize.isAccessibilitySize ? 1 : 2
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: count), spacing: 7) {
                    ForEach(round.remaining, id: \.self) { index in
                        let active = round.moves.pending.contains(index)
                        Button {
                            round.toggle(index)
                            feedback = ""
                        } label: {
                            Text(puzzle.board[index]).font(.callout.weight(.semibold)).multilineTextAlignment(
                                .center
                            )
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(5).frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(
                                active ? Color.heather : Color.secondary.opacity(0.12),
                                in: .rect(cornerRadius: 13))
                        }.buttonStyle(.plain).accessibilityAddTraits(active ? [.isSelected] : [])
                            .disabled(!active && round.moves.pending.count == 4)
                    }
                }
                if !feedback.isEmpty { Text(feedback).font(.headline) }
                HStack {
                    Button("Shuffle", systemImage: "shuffle") { round.moves.order.shuffle() }
                    Spacer()
                    Button("Clear") {
                        round.moves.pending = []
                        feedback = ""
                    }.disabled(round.moves.pending.isEmpty)
                }
                PrimaryAction("Check \(round.moves.pending.count) of 4") { feedback = round.submit() }
                    .disabled(round.moves.pending.count != 4)
                Text("\(4 - round.misses) mistakes left").font(.callout).foregroundStyle(.secondary)
            } else if let next {
                PrimaryAction("Next puzzle", action: next)
            }
            if !round.moves.attempts.isEmpty {
                Button("Start over") { restart = true }
                    .confirmationDialog(
                        "Clear this puzzle’s progress?", isPresented: $restart, titleVisibility: .visible
                    ) {
                        Button("Start over", role: .destructive) {
                            round = GroupRound(puzzle)
                            feedback = ""
                        }
                    }
            }
        }.onChange(of: round.moves) { _, moves in saved = shelf.save(moves, key: puzzle.storageKey) }
    }
}
