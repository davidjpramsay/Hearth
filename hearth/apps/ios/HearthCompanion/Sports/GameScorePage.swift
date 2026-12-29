import SwiftUI

struct GameScorePage: View {
    @Environment(Household.self) private var home
    let match: Wire.NbaGame
    var body: some View {
        Remote(Wire.NbaGameDetail.self, "/nba/games/" + match.id) { result in
            let game = result.game
            HomePage {
                HStack {
                    Text(home.clock.dayLabel(game.localDate))
                    Spacer()
                    Text(home.clock.time(game.startsAt))
                }.foregroundStyle(.secondary)
                Panel {
                    score(game.awayTeamId, game.awayScore)
                    score(game.homeTeamId, game.homeScore)
                    Divider()
                    Text(game.detail.orNil ?? game.status.readable).font(.callout).foregroundStyle(.secondary)
                }
                if result.status == "stale" {
                    Quiet("Showing the most recent box score available.", icon: "clock")
                }
                if let teams = result.teams {
                    ForEach(teams, id: \.teamId) { team in
                        BoxScore(team: team)
                    }
                } else {
                    Quiet("Player stats aren’t available for this game yet.", icon: "basketball")
                }
                Text(
                    [result.source, result.fetchedAt.map { home.clock.stamp($0) }].compactMap { $0 }.joined(
                        separator: " · ")
                )
                .foregroundStyle(.secondary).font(.footnote)
            }.environment(\.showSportsImages, result.source == "ESPN")
        }
    }

    private func score(_ club: String, _ number: Int?) -> some View {
        HStack {
            ClubMark(id: club, size: 44)
            Text(Wire.Club.find(club).name).font(.headline)
            Spacer()
            Text(number.map(String.init) ?? "—").font(.title.bold().monospacedDigit())
        }.accessibilityElement(children: .combine)
    }
}

private struct BoxScore: View {
    let team: Wire.NbaBoxTeam
    var body: some View {
        Heading(Wire.Club.find(team.teamId).name)
        Panel {
            ForEach(team.players) { player in
                if player.didNotPlay {
                    VStack(alignment: .leading) {
                        Text(player.name).fontWeight(.medium)
                        Text(player.reason?.orNil ?? "Did not play").font(.caption).foregroundStyle(
                            .secondary)
                    }
                } else {
                    DisclosureGroup {
                        StatDetail(line: player.stats)
                    } label: {
                        HStack {
                            ClubMark(id: team.teamId, player: player.id)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(player.name).fontWeight(.semibold)
                                Text(player.stats.shortLine).font(.callout.monospacedDigit())
                                Text(player.starter ? "Starter" : "Bench").font(.caption).foregroundStyle(
                                    .secondary)
                            }.foregroundStyle(.primary)
                        }
                    }
                }
                Divider()
            }
            DisclosureGroup {
                StatDetail(line: team.totals)
            } label: {
                VStack(alignment: .leading) {
                    Text("Team total").font(.headline)
                    Text(team.totals.shortLine).font(.callout.monospacedDigit())
                }.foregroundStyle(.primary)
            }
        }
    }
}

extension Wire.NbaBoxStats {
    static func number(_ value: Int?) -> String { value.map(String.init) ?? "—" }
    var shortLine: String {
        "\(Self.number(points)) PTS · \(Self.number(assists)) AST · \(Self.number(rebounds)) REB"
    }
    static func shots(_ made: Int?, _ attempts: Int?) -> String {
        guard let made, let attempts else { return "—" }
        let percentage =
            attempts > 0
            ? (Double(made) / Double(attempts)).formatted(.percent.precision(.fractionLength(1))) : "—"
        return "\(made)/\(attempts) · \(percentage)"
    }
}

private struct StatDetail: View {
    let line: Wire.NbaBoxStats
    var body: some View {
        VStack(spacing: 8) {
            LabeledContent("Points", value: Wire.NbaBoxStats.number(line.points))
            LabeledContent("Assists", value: Wire.NbaBoxStats.number(line.assists))
            LabeledContent("Rebounds", value: Wire.NbaBoxStats.number(line.rebounds))
            LabeledContent("Offensive", value: Wire.NbaBoxStats.number(line.offensiveRebounds))
            LabeledContent("Defensive", value: Wire.NbaBoxStats.number(line.defensiveRebounds))
            LabeledContent("Minutes", value: line.minutes ?? "—")
            LabeledContent("Steals", value: Wire.NbaBoxStats.number(line.steals))
            LabeledContent("Blocks", value: Wire.NbaBoxStats.number(line.blocks))
            LabeledContent("Turnovers", value: Wire.NbaBoxStats.number(line.turnovers))
            LabeledContent("Fouls", value: Wire.NbaBoxStats.number(line.fouls))
            LabeledContent("Plus/minus", value: Wire.NbaBoxStats.number(line.plusMinus))
            LabeledContent(
                "Field goals",
                value: Wire.NbaBoxStats.shots(line.fieldGoals?.made, line.fieldGoals?.attempted))
            LabeledContent(
                "Three-pointers",
                value: Wire.NbaBoxStats.shots(line.threePointers?.made, line.threePointers?.attempted))
            LabeledContent(
                "Free throws",
                value: Wire.NbaBoxStats.shots(line.freeThrows?.made, line.freeThrows?.attempted))
        }.font(.callout.monospacedDigit()).padding(.vertical, 10)
    }
}
