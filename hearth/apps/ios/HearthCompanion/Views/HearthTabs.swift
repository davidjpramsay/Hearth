import SwiftUI

struct HearthTabs: View {
    @Environment(Household.self) private var home
    @State private var selected = Destination.today
    private var tabs: [Destination] {
        [.today, .calendar, .weather, .chores, .more].filter { $0.available(home) }
    }

    var body: some View {
        TabView(selection: $selected) {
            ForEach(tabs) { tab in
                NavigationStack {
                    DestinationView(route: tab)
                        .navigationDestination(for: Destination.self) { DestinationView(route: $0) }
                }
                .tabItem { Label(tab.title, systemImage: tab.icon) }
                .tag(tab)
            }
        }
        .onChange(of: tabs) { _, current in
            if !current.contains(selected) { selected = .today }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if home.problem != nil {
                HStack {
                    Label(
                        home.problem == .disconnected
                            ? "Offline · Showing last update" : "Couldn’t refresh · Showing last update",
                        systemImage: "wifi.slash"
                    ).font(.callout)
                    Spacer()
                    if home.refreshing {
                        ProgressView()
                    } else {
                        Button("Retry") { Task { await home.refresh() } }.fontWeight(.semibold)
                    }
                }.padding(.horizontal).padding(.vertical, 10).background(.regularMaterial)
            }
        }
        .overlay {
            if !home.ready && home.problem == nil {
                ProgressView().controlSize(.large).padding().background(
                    .regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
    }
}

struct MorePage: View {
    @Environment(Household.self) private var home
    @AppStorage("hearth.appearance") private var appearance = "system"
    @State private var query = ""
    @State private var settings = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var minimumTile: CGFloat = 148
    @Environment(\.horizontalSizeClass) private var width
    @State private var selectedPage: Destination?
    @Environment(\.colorScheme) private var scheme
    @State private var showFavourites = false
    @Environment(FavouritesModel.self) private var favourites
    private let family: [Destination] = [
        .morningRoutine, .afternoonRoutine, .reminders, .lists, .meals, .fitness, .photos, .home, .games,
        .nba,
    ]
    private let setup: [Destination] = [.family, .phones, .modules, .todaySettings, .connections]
    private let manage: [Destination] = [
        .morningSettings, .afternoonSettings, .choreSettings, .pocketMoney, .fitnessSettings, .mealSettings,
        .listSettings, .photoSettings, .notices, .nbaSettings,
    ]

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    Picker("More", selection: $settings) {
                        Text("Around home").tag(false)
                        Text("Settings").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            if !query.isEmpty {
                links("Around home", family)
            } else if settings {
                Section {
                    NavigationLink(value: Destination.phones) {
                        Intro(
                            icon: "person.crop.circle.fill", title: home.actor.displayName,
                            caption: home.home.name + (home.isOwner ? " · Owner" : " · Administrator"))
                    }
                }
            } else {
                destinations
            }
            if (home.enabled.photos || favourites.phone != nil) && matches(HearthDevice.favourites) {
                Section {
                    Button {
                        showFavourites = true
                    } label: {
                        HStack {
                            Intro(
                                icon: "heart.fill", title: HearthDevice.favourites,
                                caption: favourites.sharingCaption(for: home.origin), tint: .coral)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(
                                .secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }
            if settings || !query.isEmpty {
                links("Household", setup)
                links("Manage", manage)
                links("Server", [.system, .activity])
            }
            if query.isEmpty ? settings : matches("Appearance") {
                Section("This device") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    if !home.isOwner {
                        CommandButton(
                            "Disconnect this app", destructive: true,
                            confirm:
                                "Disconnect this app from \(home.home.name)? Photo sharing approved through this login will need approval again.",
                            refresh: false
                        ) { _ in
                            try await home.disconnect()
                            await favourites.recheckAfterSignOut(from: home.origin)
                        }
                    }
                }
            }
        }
        .listSectionSpacing(14)
        .navigationDestination(item: $selectedPage) { DestinationView(route: $0) }
        .searchable(text: $query, prompt: "Find a page or setting")
        .refreshable { await home.refresh() }
        .sheet(isPresented: $showFavourites) { FavouritesSheet(model: favourites, home: home) }
    }

    @ViewBuilder private var destinations: some View {
        let items = family.filter { $0.available(home) }
        if items.isEmpty {
            Section {
                Button("Choose modules", systemImage: "slider.horizontal.3") { settings = true }
            }
        } else if typeSize.isAccessibilitySize {
            links("Around home", items)
        } else {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumTile), spacing: 10)], spacing: 10) {
                    ForEach(items) { route in
                        // A List row containing several NavigationLinks forwards a tap
                        // to every link. Choose one destination with independent buttons.
                        Button {
                            selectedPage = route
                        } label: {
                            let wide = width == .regular
                            let layout =
                                wide
                                ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 9))
                            layout {
                                Emblem(icon: route.icon, tint: route.tint, size: wide ? 50 : 32)
                                Text(route.title).font(wide ? .headline : .subheadline.weight(.semibold))
                                    .multilineTextAlignment(wide ? .center : .leading).foregroundStyle(
                                        .primary
                                    )
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 12)
                            .frame(
                                maxWidth: .infinity, minHeight: wide ? 119 : 64,
                                alignment: wide ? .center : .leading
                            )
                            .background(
                                scheme == .dark ? Color.white.opacity(0.12) : Color.white,
                                in: .rect(cornerRadius: 18)
                            )
                            .contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }

    private func matches(_ value: String) -> Bool {
        query.isEmpty || value.localizedCaseInsensitiveContains(query)
    }
    @ViewBuilder private func links(_ title: String, _ routes: [Destination]) -> some View {
        let visible = routes.filter { $0.available(home) && matches($0.title) }
        if !visible.isEmpty {
            Section(title) {
                ForEach(visible) { item in
                    NavigationLink(value: item) {
                        HStack(spacing: 12) {
                            Emblem(icon: item.icon, tint: item.tint, size: 32)
                            Text(item.title)
                        }.frame(minHeight: 40)
                    }
                }
            }
        }
    }
}
