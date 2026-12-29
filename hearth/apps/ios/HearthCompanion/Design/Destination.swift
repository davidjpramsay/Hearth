import SwiftUI

enum Destination: String, Identifiable, CaseIterable, Hashable {
    case today
    case calendar
    case weather
    case chores
    case more
    case morningRoutine
    case afternoonRoutine
    case fitness
    case reminders
    case meals
    case lists
    case photos
    case home
    case games
    case nba
    case family
    case phones
    case modules
    case todaySettings
    case connections
    case system
    case activity
    case photoSettings
    case choreSettings
    case pocketMoney
    case morningSettings
    case afternoonSettings
    case fitnessSettings
    case nbaSettings
    case listSettings
    case notices
    case mealSettings

    var id: Self { self }
    var title: String { style.0 }
    var icon: String { style.1 }
    var tint: Color { style.2 }

    private var style: (String, String, Color) {
        switch self {
        case .today: ("Today", "house.fill", .pine)
        case .calendar: ("Calendar", "calendar", .coral)
        case .weather: ("Weather", "cloud.sun.fill", .lake)
        case .chores: ("Chores", "checklist", .ochre)
        case .more: ("More", "square.grid.2x2.fill", .pine)
        case .morningRoutine: ("Morning", "sunrise.fill", .ochre)
        case .afternoonRoutine: ("Afternoon", "sun.horizon.fill", .coral)
        case .fitness: ("Fitness", "figure.run", .pine)
        case .reminders: ("Reminders", "bell.fill", .heather)
        case .meals: ("Meals", "fork.knife", .ochre)
        case .lists: ("Lists", "list.bullet", .lake)
        case .photos: ("Photos", "photo.stack.fill", .coral)
        case .home: ("Home controls", "lightswitch.on.fill", .pine)
        case .games: ("Games", "gamecontroller.fill", .heather)
        case .nba: ("NBA", "basketball.fill", .ochre)
        case .family: ("Household & people", "person.2.fill", .pine)
        case .phones: ("Phones & screens", "iphone.and.arrow.forward", .lake)
        case .modules: ("Modules", "square.grid.2x2.fill", .heather)
        case .todaySettings: ("Customise Today", "square.grid.3x1.below.line.grid.1x2", .ochre)
        case .connections: ("Connections", "link", .pine)
        case .system: ("System", "server.rack", .lake)
        case .activity: ("Activity", "clock.arrow.circlepath", .heather)
        case .photoSettings: ("Manage photos", "photo.on.rectangle.angled", .coral)
        case .choreSettings: ("Manage chores", "list.bullet.clipboard", .ochre)
        case .pocketMoney: ("Pocket money", "banknote.fill", .pine)
        case .morningSettings: ("Morning routine", "sunrise.fill", .ochre)
        case .afternoonSettings: ("Afternoon routine", "sun.horizon.fill", .coral)
        case .fitnessSettings: ("Manage fitness", "dumbbell.fill", .pine)
        case .nbaSettings: ("Favourite teams", "basketball.fill", .ochre)
        case .listSettings: ("Manage lists", "list.bullet.rectangle", .lake)
        case .notices: ("Notices", "megaphone.fill", .heather)
        case .mealSettings: ("Saved meals", "book.closed.fill", .pine)
        }
    }

    @MainActor func available(_ home: Household) -> Bool {
        switch self {
        case .calendar: home.enabled.calendar
        case .weather: home.enabled.weather
        case .chores: home.enabled.chores
        case .morningRoutine: home.enabled.morningRoutine
        case .afternoonRoutine: home.enabled.afternoonRoutine
        case .fitness: home.enabled.fitness
        case .reminders: home.enabled.reminders
        case .meals: home.enabled.meals
        case .lists: home.enabled.lists
        case .photos: home.enabled.photos
        case .home: home.enabled.home
        case .games: home.enabled.games
        case .nba: home.enabled.nba
        case .photoSettings: home.enabled.photos
        case .choreSettings: home.enabled.chores
        case .pocketMoney: home.enabled.chores
        case .morningSettings: home.enabled.morningRoutine
        case .afternoonSettings: home.enabled.afternoonRoutine
        case .fitnessSettings: home.enabled.fitness
        case .nbaSettings: home.enabled.nba
        case .listSettings: home.enabled.lists
        case .notices: home.enabled.notices
        case .mealSettings: home.enabled.meals
        default: true
        }
    }
}

struct DestinationView: View {
    let route: Destination
    @Environment(Household.self) private var home
    var body: some View {
        Group {
            if route.available(home) {
                switch route {
                case .today: TodayPage()
                case .calendar: CalendarPage()
                case .weather: WeatherPage()
                case .chores: ChoresPage()
                case .more: MorePage()
                case .morningRoutine: RoutinePage(afternoon: false)
                case .afternoonRoutine: RoutinePage(afternoon: true)
                case .fitness: FitnessPage()
                case .reminders: RemindersPage()
                case .meals: MealsPage()
                case .lists: ListsPage()
                case .photos: PhotosPage()
                case .home: HomeControlsPage()
                case .games: GamesPage()
                case .nba: NBAPage()
                case .family: FamilyPage()
                case .phones: DevicesPage()
                case .modules: ModulesPage()
                case .todaySettings: TodaySettingsPage()
                case .connections: ConnectionsPage()
                case .system: SystemPage()
                case .activity: ActivityPage()
                case .photoSettings: PhotoSettingsPage()
                case .choreSettings: ChoreSettingsPage()
                case .pocketMoney: PocketMoneyPage()
                case .morningSettings: RoutineSettingsPage(afternoon: false)
                case .afternoonSettings: RoutineSettingsPage(afternoon: true)
                case .fitnessSettings: FitnessSettingsPage()
                case .nbaSettings: NBASettingsPage()
                case .listSettings: ListSettingsPage()
                case .notices: NoticesPage()
                case .mealSettings: SavedMealsPage()
                }
            } else {
                ContentUnavailableView(
                    "Module off", systemImage: "square.grid.2x2",
                    description: Text("Enable this module in More → Settings → Modules."))
            }
        }
        .navigationTitle(route.title)
    }
}
