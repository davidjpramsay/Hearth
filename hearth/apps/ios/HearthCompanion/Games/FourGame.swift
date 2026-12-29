import SwiftUI

struct FourMoves: Codable, Equatable {
    var starter: Int = 1
    var moves: [Int] = []
}

struct FourBoard: Equatable {
    private(set) var cells = Array(repeating: 0, count: 42)
    private(set) var player = 1
    private(set) var line = Set<Int>()
    private(set) var history = FourMoves()
    var finished: Bool { !line.isEmpty || history.moves.count == 42 }

    init(starter: Int = 1) {
        player = starter == 2 ? 2 : 1
        history.starter = player
    }
    static func restored(_ input: FourMoves?) -> FourBoard {
        guard let input, [1, 2].contains(input.starter), input.moves.count <= 42 else { return FourBoard() }
        var result = FourBoard(starter: input.starter)
        for column in input.moves where !result.drop(column) { return FourBoard() }
        return result
    }
    @discardableResult mutating func drop(_ column: Int) -> Bool {
        guard !finished, (0..<7).contains(column),
            let row = (0..<6).reversed().first(where: { cells[$0 * 7 + column] == 0 })
        else { return false }
        history.moves.append(column)
        let position = row * 7 + column
        cells[position] = player
        for (dy, dx) in [(0, 1), (1, 0), (1, 1), (1, -1)] {
            var run = [position]
            for sign in [-1, 1] {
                for step in 1...5 {
                    let y = row + dy * step * sign
                    let x = column + dx * step * sign
                    guard (0..<6).contains(y), (0..<7).contains(x), cells[y * 7 + x] == player else { break }
                    run.append(y * 7 + x)
                }
            }
            if run.count >= 4 { line.formUnion(run) }
        }
        if !finished { player = 3 - player }
        return true
    }
}

struct FourGame: View {
    private static let key = "four"
    let shelf: GameShelf
    @State private var board: FourBoard
    @State private var restart = false
    @State private var saved = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    init(shelf: GameShelf) {
        self.shelf = shelf
        _board = State(initialValue: .restored(shelf.read(Self.key)))
    }
    private var turn: String {
        if !board.line.isEmpty { return "Player \(board.player) wins!" }
        if board.finished { return "A draw!" }
        return "Player \(board.player)’s turn"
    }
    var body: some View {
        HomePage {
            Panel {
                Intro(
                    icon: board.player == 1 ? "sun.max.fill" : "moon.fill", title: turn,
                    caption: board.finished ? "Round complete" : "Tap a column to drop your piece.",
                    tint: board.player == 1 ? .ochre : .heather)
            }
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { column in
                    Button {
                        withAnimation(reduce ? nil : .easeOut(duration: 0.18)) { _ = board.drop(column) }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "arrow.down").font(.callout.bold()).foregroundStyle(.white)
                                .opacity(board.cells[column] == 0 && !board.finished ? 1 : 0)
                            ForEach(0..<6, id: \.self) { row in
                                let index = row * 7 + column
                                Disk(value: board.cells[index], won: board.line.contains(index))
                            }
                        }.contentShape(.rect)
                    }.buttonStyle(.plain).disabled(board.finished || board.cells[column] != 0)
                        .accessibilityLabel("Column \(column + 1)")
                        .accessibilityValue(
                            (0..<6).reversed().map { board.cells[$0 * 7 + column] }
                                .map { $0 == 0 ? "empty" : "player \($0)" }.joined(separator: ", "))
                }
            }.padding(11).background(Color.pine.gradient, in: .rect(cornerRadius: 20))
                .frame(maxWidth: 510).frame(maxWidth: .infinity)
            if !saved { GameSaveWarning() }
            Button(board.finished ? "Next round" : "Start over") {
                if board.finished {
                    board = FourBoard(starter: 3 - board.history.starter)
                } else {
                    restart = true
                }
            }.buttonStyle(.bordered).controlSize(.large)
                .disabled(board.history.moves.isEmpty)
                .confirmationDialog("Restart this round?", isPresented: $restart, titleVisibility: .visible) {
                    Button("Start over", role: .destructive) {
                        board = FourBoard(starter: board.history.starter)
                    }
                }
        }.onChange(of: board.history) { _, history in saved = shelf.save(history, key: Self.key) }
    }
}

private struct Disk: View {
    let value: Int
    let won: Bool
    var body: some View {
        Circle().fill(
            (value == 0 ? Color.black.opacity(0.28) : value == 1 ? Color.orange : Color.indigo).gradient
        )
        .aspectRatio(1, contentMode: .fit)
        .overlay {
            if value > 0 {
                Image(systemName: value == 1 ? "sun.max.fill" : "moon.fill")
                    .resizable().scaledToFit().foregroundStyle(.white).padding(7)
            }
        }.overlay { if won { Circle().strokeBorder(.white, lineWidth: 3) } }
    }
}
