import SwiftUI

extension Wire.Club {
    static func find(_ id: String) -> Self {
        Wire.clubs.first { $0.id == id } ?? .init(id: id, name: "Team", shortName: "—", color: "#396E5D")
    }
}

struct NBASettingsPage: View {
    var body: some View {
        Remote(Wire.NbaSettings.self, "/nba/settings") { settings in
            TeamPicker(settings: settings)
        }.navigationBarTitleDisplayMode(.inline)
    }
}

private struct TeamPicker: View {
    @Environment(Household.self) private var home
    @State private var teams: [String]
    @State private var search = ""
    let settings: Wire.NbaSettings
    init(settings: Wire.NbaSettings) {
        self.settings = settings
        _teams = State(initialValue: settings.standoutTeamIds)
    }
    var body: some View {
        List {
            Section {
                ForEach(
                    Wire.clubs.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                ) { club in
                    SelectedRow(title: club.name, selected: teams.contains(club.id)) {
                        if teams.contains(club.id) {
                            teams.removeAll { $0 == club.id }
                        } else if teams.count < 5 {
                            teams.append(club.id)
                        }
                    }.disabled(teams.count >= 5 && !teams.contains(club.id))
                }
            } header: {
                Text("Highlight up to five teams · \(teams.count) selected")
            }
        }.searchable(text: $search, prompt: "Find team")
            .safeAreaInset(edge: .bottom) {
                CommandButton("Save favourite teams", prominent: true, closes: true) { id in
                    try await home.save(
                        "/nba/settings", Wire.UpdateNbaSettings(standoutTeamIds: teams, requestId: id),
                        method: "PUT")
                }.id(teams).disabled(teams == settings.standoutTeamIds).padding().background(.regularMaterial)
            }
    }
}

private enum LeagueSection: String, CaseIterable {
    case games = "Games"
    case standings = "Standings"
    case best = "Weekly best"
}

struct NBAPage: View {
    @State private var section = LeagueSection.games
    @Environment(Household.self) private var home
    var body: some View {
        Remote(Wire.NbaOverview.self, "/nba") { overview in
            HomePage {
                if overview.status == "stale" {
                    Quiet("Showing the last available update.", icon: "clock.arrow.circlepath")
                }
                if let data = overview.data {
                    Text("\(data.season) · \(data.phase)").font(.headline)
                    Picker("View", selection: $section) {
                        ForEach(LeagueSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    switch section {
                    case .games: GamesSchedule(overview: overview, games: data.games)
                    case .standings:
                        Standings(rows: data.standings, favourites: overview.settings.standoutTeamIds)
                    case .best: WeeklyBests(highlights: data.highlights)
                    }
                } else {
                    ContentUnavailableView(
                        "No update yet", systemImage: "basketball",
                        description: Text("Pull down to try again."))
                }
                Text(
                    [overview.source, overview.timezone, overview.fetchedAt.map { home.clock.stamp($0) }]
                        .compactMap { $0 }.joined(separator: " · ")
                ).font(.footnote).foregroundStyle(.secondary)
            }.environment(\.showSportsImages, overview.source == "ESPN")
        }.toolbar {
            NavigationLink(value: Destination.nbaSettings) { Label("Favourite teams", systemImage: "star") }
        }
    }
}

private struct SportsImagesKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var showSportsImages: Bool {
        get { self[SportsImagesKey.self] }
        set { self[SportsImagesKey.self] = newValue }
    }
}

struct ClubMark: View {
    @Environment(Household.self) private var home
    @Environment(\.showSportsImages) private var show
    let id: String
    var player: String?
    var size: CGFloat = 38
    private var team: Wire.Club { .find(id) }
    private var symbol: some View {
        Circle().fill(Color(hearth: team.color)).overlay {
            Text(team.shortName).font(.caption2.bold()).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.65).padding(2).shadow(color: .black, radius: 1)
        }
    }
    var body: some View {
        Group {
            if show {
                let path = player.map { "players/" + $0 } ?? "teams/" + id
                FamilyImage(path: home.base + "/nba/media/" + path, size: 180, mode: .fit) { symbol }
            } else {
                symbol
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct GamesSchedule: View {
    @Environment(Household.self) private var home
    let overview: Wire.NbaOverview
    let games: [Wire.NbaGame]
    @State private var nextWeek = false
    @State private var onlyFavourites = false
    @State private var game: Wire.NbaGame?
    private var favourites: [String] { overview.settings.standoutTeamIds }
    private var filtered: [Wire.NbaGame] {
        games.filter { item in
            (item.localDate >= overview.nextWeekStart) == nextWeek
                && (!onlyFavourites || favourites.isEmpty || favourites.contains(item.homeTeamId)
                    || favourites.contains(item.awayTeamId))
        }.sorted { $0.startsAt < $1.startsAt }
    }

    var body: some View {
        Picker("Week", selection: $nextWeek) {
            Text("This week").tag(false)
            Text("Next week").tag(true)
        }.pickerStyle(.segmented)
        if !favourites.isEmpty { Toggle("Only my teams", isOn: $onlyFavourites) }
        let groups = Dictionary(grouping: filtered, by: \.localDate)
        if filtered.isEmpty {
            Quiet("No games scheduled here.", icon: "calendar")
        } else {
            Quiet("Open a game to reveal the scores.", icon: "eye.slash")
        }
        ForEach(groups.keys.sorted(), id: \.self) { day in
            Heading(home.clock.dayLabel(day))
            ForEach(groups[day] ?? []) { match in
                // Never render the provider detail, scores or winner styling on a browsing card.
                Button {
                    game = match
                } label: {
                    Panel {
                        club(match.awayTeamId)
                        club(match.homeTeamId)
                        Divider()
                        HStack {
                            Text(home.clock.time(match.startsAt))
                            Text(match.status.readable)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }
        }
        .sheet(item: $game) { match in
            SheetFrame(title: "Game details", cancel: "Done") { GameScorePage(match: match) }
        }
    }
    private func club(_ id: String) -> some View {
        HStack {
            ClubMark(id: id)
            Text(Wire.Club.find(id).name).font(.headline).multilineTextAlignment(.leading)
            if favourites.contains(id) {
                Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityLabel("Favourite")
            }
        }
    }
}

private struct Standings: View {
    let rows: [Wire.NbaStanding]
    let favourites: [String]
    @State private var conference = "East"
    var body: some View {
        Picker("Conference", selection: $conference) {
            Text("East").tag("East")
            Text("West").tag("West")
        }.pickerStyle(.segmented)
        let teams = rows.filter { $0.conference == conference }.sorted { $0.rank < $1.rank }
        if teams.isEmpty { Quiet("Standings are unavailable.", icon: "basketball") }
        ForEach(teams, id: \.teamId) { row in
            HStack(spacing: 10) {
                Text("\(row.rank)").monospacedDigit().fontWeight(.medium).frame(minWidth: 26)
                ClubMark(id: row.teamId)
                VStack(alignment: .leading) {
                    Text(Wire.Club.find(row.teamId).name).font(.body.weight(.semibold))
                    Text(
                        "\(row.wins) W · \(row.losses) L · \(row.winPercent.formatted(.percent.precision(.fractionLength(1))))"
                    )
                    .font(.callout).foregroundStyle(.secondary)
                    Text("\(row.gamesBehind.formatted()) behind · \(row.streak)").font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if favourites.contains(row.teamId) { Image(systemName: "star.fill").foregroundStyle(.orange) }
            }.accessibilityElement(children: .combine)
        }
    }
}

private struct WeeklyBests: View {
    @Environment(Household.self) private var home
    let highlights: [Wire.NbaHighlight]
    var body: some View {
        Heading("Best single games")
        if highlights.isEmpty { Quiet("No player stats yet.", icon: "chart.bar") }
        ForEach(["points", "assists", "rebounds"], id: \.self) { category in
            let players = highlights.filter { $0.category == category }
            if !players.isEmpty {
                Panel {
                    Text(category.capitalized).font(.headline)
                    ForEach(Array(players.enumerated()), id: \.offset) { _, player in
                        HStack {
                            ClubMark(id: player.teamId, player: player.playerId, size: 50)
                            VStack(alignment: .leading) {
                                Text(player.player).fontWeight(.semibold)
                                Text(
                                    Wire.Club.find(player.teamId).shortName + " · "
                                        + home.clock.dayLabel(player.localDate)
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(player.value)").font(.title2.bold())
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
