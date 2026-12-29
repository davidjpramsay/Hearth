import BackgroundTasks
import Photos
import SwiftUI

@main
struct HearthCompanionApp: App {
    @UIApplicationDelegateAdaptor(CompanionDelegate.self) private var delegate

    @ViewBuilder private var root: some View {
        #if DEBUG
            if PreviewHome.isFixture {
                FavouritesScreen(model: delegate.model)
            } else {
                HearthRoot(favourites: delegate.model)
            }
        #else
            HearthRoot(favourites: delegate.model)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            root
                .onChange(of: delegate.model.isEnabled, initial: true) { _, _ in
                    delegate.updateSharing()
                }
        }
    }
}

@MainActor
final class CompanionDelegate: NSObject, UIApplicationDelegate {
    private static let backgroundID = "app.hearth.companion.favourites"
    private var observer: PhotoChangeObserver?
    private var pending: Task<Void, Never>?
    private var registered = false
    let model: FavouritesModel

    override init() {
        #if DEBUG
            if let fixture = PreviewHome.launchFixture() {
                model = fixture
                super.init()
                return
            }
        #endif
        model = FavouritesModel(
            library: PhotoKitLibrary(), client: HearthPhotoClient(),
            store: ProtectedSharingStore())
        super.init()
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if DEBUG
            if PreviewHome.isFixture { return true }
        #endif
        PrivateClip.cleanup()
        registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.backgroundID, using: .main
        ) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.runBackground(task)
            }
        }
        updateSharing()
        return true
    }

    func updateSharing() {
        #if DEBUG
            if PreviewHome.isFixture { return }
        #endif
        if !model.isEnabled {
            pending?.cancel()
            if let observer {
                PHPhotoLibrary.shared().unregisterChangeObserver(observer)
                self.observer = nil
            }
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundID)
            return
        }

        if observer == nil {
            let observer = PhotoChangeObserver { [weak self] in
                guard let self, UIApplication.shared.applicationState == .active else { return }
                self.pending?.cancel()
                self.pending = Task {
                    do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                    guard UIApplication.shared.applicationState == .active else { return }
                    // Debounce only the delay. A later change should queue another pass
                    // instead of cancelling a live upload or visibility update.
                    self.pending = nil
                    await self.model.libraryChanged()
                }
            }
            self.observer = observer
            PHPhotoLibrary.shared().register(observer)
        }
        schedule()
    }

    private func schedule() {
        guard registered, model.isEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.backgroundID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        // Scheduling is discretionary, including when Background App Refresh is off.
        try? BGTaskScheduler.shared.submit(request)
    }

    private func runBackground(_ task: BGTask) {
        schedule()
        let operation = Task { @MainActor in
            await model.sync(background: true)
            task.setTaskCompleted(success: !Task.isCancelled && model.problem == nil)
        }
        task.expirationHandler = { operation.cancel() }
    }
}
