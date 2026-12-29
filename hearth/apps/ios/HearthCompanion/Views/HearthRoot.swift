import SwiftUI

struct HearthRoot: View {
    @State private var access = PhoneAccess(store: KeychainControllerStore(), http: IsolatedHTTP())
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var phase
    @AppStorage("hearth.appearance") private var appearance = "system"
    let favourites: FavouritesModel

    private var preferred: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var body: some View {
        Group {
            if let home = access.home {
                HearthTabs().id(home.id).environment(home)
                    .environment(\.timeZone, home.clock.timezone)
            } else {
                ConnectHousehold(access: access, favourites: favourites)
            }
        }
        .environment(favourites)
        .preferredColorScheme(preferred)
        .tint(CompanionPalette.green(preferred ?? systemScheme))
        .sensitiveScreen()
        .onChange(of: phase) { _, phase in
            if phase == .background {
                access.background()
                if favourites.work == .syncing { favourites.cancel() }
            }
        }
        .onChange(of: favourites.work) { previous, next in
            // The first dashboard read can finish before PhotoKit sends a new favourite.
            guard phase == .active, previous == .syncing, next == nil,
                let home = access.home, home.origin == favourites.phone?.origin, home.enabled.photos
            else { return }
            home.changed()
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await access.foreground()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                if access.connection?.state == .connected { await access.check() }
            }
        }
        .task(id: phase) {
            if phase == .active { await favourites.onActive() }
        }
    }
}

struct FavouritesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: FavouritesModel
    var home: Household?
    var body: some View {
        FavouritesScreen(model: model, home: home, managedLifecycle: true, close: { dismiss() })
    }
}
