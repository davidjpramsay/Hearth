import SwiftUI

struct HomeControlsPage: View {
    @Environment(Household.self) private var home
    @State private var receipt: Wire.HomeActionResult?
    @State private var pending: String?
    private let fixed = ["evening-mode", "goodnight", "screen-off"]
    var body: some View {
        Remote(Wire.HomeStatus.self, "/home") { status in
            HomePage {
                if let message = status.statusMessage { Quiet(message, icon: "info.circle") }
                Panel {
                    Heading(status.roomLabel)
                    LabeledContent("Presence", value: occupancy(status.occupancy))
                    LabeledContent("TV", value: status.televisionPower.readable)
                    Quiet(status.powerProtectionLabel, icon: "shield")
                }
                if let receipt {
                    Quiet(receipt.message + " · " + home.clock.stamp(receipt.executedAt))
                }
                ForEach(status.actions.filter { fixed.contains($0.id) }) { action in
                    Panel {
                        Intro(
                            icon: action.icon == "moon"
                                ? "moon.fill" : action.icon == "sun" ? "sun.horizon" : "power",
                            title: action.label, caption: action.description, tint: .heather)
                        if let issue = action.unavailableReason { Quiet(issue, icon: "info.circle") }
                        if action.enabled {
                            CommandButton(
                                "Run " + action.label, icon: "play.fill",
                                confirm: "Run \(action.label) in \(status.roomLabel)?"
                            ) { id in
                                guard pending == nil, action.enabled, fixed.contains(action.id),
                                    home.enabled.home
                                else { throw HouseholdError.notAllowed }
                                pending = action.id
                                defer { pending = nil }
                                receipt = try await home.send(
                                    "/home/actions/" + action.id,
                                    Wire.ExecuteHomeActionRequest(requestId: id, confirmed: true),
                                    as: Wire.HomeActionResult.self)
                            }.disabled(pending != nil || status.freshness != "current")
                        }
                    }
                }
                NavigationLink(value: Destination.connections) { Label("Connections", systemImage: "link") }
            }
        }
    }
    private func occupancy(_ status: String) -> String {
        switch status {
        case "occupied": "Someone is home"
        case "clear": "Away"
        default: "Unknown"
        }
    }
}

struct ConnectionsPage: View {
    @Environment(Household.self) private var home
    var body: some View {
        List {
            Section("Household") {
                if home.enabled.calendar {
                    link("Calendar", "Calendars and people", .calendar) { CalendarConnectionPage() }
                }
                if home.enabled.weather {
                    link("Weather", "Home location", .weather) { WeatherLocationPage() }
                }
                if home.enabled.photos {
                    NavigationLink(value: Destination.photoSettings) {
                        Intro(
                            icon: Destination.photos.icon, title: "Photos",
                            caption: "Favourites and shared devices", tint: .coral)
                    }
                }
                NavigationLink(value: Destination.phones) {
                    Intro(
                        icon: "iphone", title: "Phones & screens", caption: "Invite and manage devices",
                        tint: .lake)
                }
            }
            Section("Optional smart home") {
                NavigationLink {
                    AssistantPage().navigationTitle("Home Assistant").navigationBarTitleDisplayMode(.inline)
                } label: {
                    Intro(
                        icon: "house.fill", title: "Home Assistant",
                        caption: "Screen controls and automations", tint: .lake)
                }
                if home.enabled.weather {
                    link(
                        "Indoor sensors", "Room temperature and humidity", .weather,
                        icon: "thermometer.medium"
                    ) { IndoorSettingsPage() }
                }
            }
        }
    }
    private func link<V: View>(
        _ title: String, _ caption: String, _ route: Destination, icon: String? = nil,
        @ViewBuilder view: @escaping () -> V
    ) -> some View {
        NavigationLink {
            Group {
                if route.available(home) {
                    view()
                } else {
                    ContentUnavailableView("Module off", systemImage: "square.grid.2x2")
                }
            }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: {
            Intro(icon: icon ?? route.icon, title: title, caption: caption, tint: route.tint)
        }
    }
}
