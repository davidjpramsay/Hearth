import CryptoKit
import SwiftUI

/// Only moves and indices. Never persist the server's word list, puzzles, or credentials.
struct GameShelf: Sendable {
    private let root: URL
    @MainActor init(_ home: Household) {
        self.init(scope: [home.origin.absoluteString, home.base, home.actor.id])
    }
    init(scope: [String], base: URL = .applicationSupportDirectory) {
        root = base.appending(path: "HearthGames-v1", directoryHint: .isDirectory)
            .appending(path: Self.fingerprint(scope), directoryHint: .isDirectory)
    }
    static func fingerprint(_ fields: [String]) -> String {
        let value = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func file(_ key: String) -> URL { root.appending(path: Self.fingerprint([key])) }
    func read<T: Decodable>(_ key: String, as: T.Type = T.self) -> T? {
        guard let data = try? Data(contentsOf: file(key)), data.count <= 65536 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult func save<T: Encodable>(_ value: T, key: String) -> Bool {
        do {
            let data = try JSONEncoder().encode(value)
            guard data.count <= 65536 else { return false }
            var directory = root
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
            try data.write(to: file(key), options: [.atomic, .completeFileProtection])
            return true
        } catch { return false }
    }
}

struct GamesPage: View {
    @Environment(Household.self) private var home
    var body: some View {
        HomePage {
            let shelf = GameShelf(home)
            if home.games.connections {
                game("Connections", "Find four groups of four words.", "square.grid.2x2", .heather) {
                    if home.enabled.games && home.games.connections {
                        GroupsGame(shelf: shelf)
                    } else {
                        ContentUnavailableView("Game off", systemImage: "gamecontroller")
                    }
                }
            }
            if home.games.wordGuess {
                game("Word Guess", "Five letters, six tries.", "textformat.abc", .pine) {
                    if home.enabled.games && home.games.wordGuess {
                        WordGuessGame(shelf: shelf)
                    } else {
                        ContentUnavailableView("Game off", systemImage: "gamecontroller")
                    }
                }
            }
            if home.games.connectFour {
                game("Connect Four", "Take turns to make a line of four.", "circle.grid.3x3.fill", .ochre) {
                    if home.enabled.games && home.games.connectFour {
                        FourGame(shelf: shelf)
                    } else {
                        ContentUnavailableView("Game off", systemImage: "gamecontroller")
                    }
                }
            }
            if !home.games.connections && !home.games.wordGuess && !home.games.connectFour {
                ContentUnavailableView("No games selected", systemImage: "gamecontroller")
            }
            NavigationLink(value: Destination.modules) {
                Label("Manage games", systemImage: "slider.horizontal.3")
            }
        }
    }

    private func game<V: View>(
        _ title: String, _ subtitle: String, _ icon: String, _ color: Color,
        @ViewBuilder content: @escaping () -> V
    ) -> some View {
        NavigationLink {
            content().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: {
            Panel {
                HStack {
                    Intro(icon: icon, title: title, caption: subtitle, tint: color)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
        }.buttonStyle(.plain)
    }
}

struct GameSaveWarning: View {
    var body: some View {
        Quiet(
            "Play can continue, but this round couldn’t be saved on this device.",
            icon: "exclamationmark.circle")
    }
}

struct MissingGame: View {
    let name: String
    var body: some View {
        ContentUnavailableView(
            "No \(name) available", systemImage: "books.vertical",
            description: Text("This home needs a private \(name) collection. Check the Hearth server setup."))
    }
}
