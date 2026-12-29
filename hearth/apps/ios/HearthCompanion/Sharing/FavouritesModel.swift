import Foundation
import Observation

@MainActor
@Observable
final class FavouritesModel {
    enum Work { case connecting, checking, permission, enabling, syncing, backgroundSync, disconnecting }
    private(set) var phone: PhotoConnection?
    private(set) var record: SharingRecord?
    private(set) var access: PhotoAccess = .unknown
    private(set) var work: Work?
    private(set) var problem: SharingError?
    private(set) var earlier: [Favourite] = []
    private(set) var progress: (current: Int, total: Int)?
    private(set) var lastSkipped = 0
    private(set) var ready = false

    var sharedCount: Int {
        guard let record else { return 0 }
        return record.delivered.subtracting(record.hidden).count
    }
    var isEnabled: Bool { record?.enabled == true }
    var isPaired: Bool { phone != nil && phone?.pending == nil }
    var isBusy: Bool { work != nil }

    private let library: any FavouriteLibrary
    private let client: any PhotoClient
    private let store: any SharingStore
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var changedWhileBusy = false

    init(library: any FavouriteLibrary, client: any PhotoClient, store: any SharingStore) {
        self.library = library
        self.client = client
        self.store = store
        restore()
    }

    func restore() {
        do {
            let saved = try store.connection()
            record = try saved.map { try store.record(for: $0) }
            phone = saved
            ready = true
            problem = nil
            checkAccess()
        } catch {
            ready = false
            problem = .storage
        }
    }

    func connect(address: String) async {
        guard ready, phone == nil else { return }
        await perform(.connecting) {
            var next = try PhotoConnection.make(address: address)
            next.pending = try await self.client.start(next)
            try Task.checkCancellation()
            try self.store.save(next)
            self.phone = next
            self.record = SharingRecord(phone: next)
        }
    }

    func checkApproval() async {
        guard var next = phone, let pending = next.pending else { return }
        await perform(.checking) {
            let status = try await self.client.session(next)
            try Task.checkCancellation()
            if status == .connected {
                next.pending = nil
                try self.store.save(next)
                self.phone = next
                self.checkAccess()
            } else if pending.expiresAt <= Date() {
                throw SharingError.expired
            }
        }
    }

    // Only the server knows which adult session approved this device. Recheck that
    // grant without fetching favourites, exporting images or changing sharing consent.
    func recheckAfterSignOut(from origin: URL) async {
        guard ready, isPaired, let phone, phone.origin == origin else { return }
        await perform(.checking) { try await self.validate(phone) }
    }

    func requestAccess() async {
        guard isPaired, access == .unknown else { return }
        await perform(.permission) {
            _ = await self.library.requestAccess()
            try Task.checkCancellation()
            self.checkAccess()
        }
    }

    // The baseline is taken on this tap, never from capture dates or from a background wake.
    func enable() async {
        guard isPaired, !isEnabled, let phone, var next = record else { return }
        await perform(.enabling) {
            guard self.library.access == .full else { throw SharingError.access }
            try await self.validate(phone)
            let items = try await self.library.favourites(for: phone)
            try self.ensureAccess()
            let previous = items.filter {
                !next.delivered.contains($0.key) && !next.uncertainUploads.contains($0.key)
            }
            next.excluded = Set(previous.map(\.key))
            next.enabled = true
            next.lastChecked = Date()
            try self.commit(next)
            self.earlier = previous
            self.lastSkipped = 0
        }
        if isEnabled && (!next.delivered.isEmpty || !next.uncertainUploads.isEmpty) { await sync() }
    }

    func includeEarlier(_ keys: Set<String>) async {
        guard isEnabled, !isBusy, var next = record else { return }
        let allowed = keys.intersection(earlier.map(\.key))
        guard !allowed.isEmpty else { return }
        next.excluded.subtract(allowed)
        do { try commit(next) } catch {
            problem = .storage
            return
        }
        earlier.removeAll { allowed.contains($0.key) }
        await sync()
    }

    func thumbnail(for item: Favourite) async -> Data? {
        guard isEnabled, access == .full else { return nil }
        return try? await library.jpeg(item, thumbnail: true)
    }

    func pause() {
        cancel()
        guard var next = record else { return }
        next.enabled = false
        earlier = []
        lastSkipped = 0
        record = next
        do {
            try store.save(next)
            problem = nil
        } catch {
            // If a disk failure prevents saving "off", remove the local grant instead.
            try? store.clear()
            phone = nil
            record = nil
            problem = .storage
        }
    }

    func disconnect() async {
        guard let phone else { return }
        if phone.pending != nil {
            // An unreachable server must never trap the user on a pairing screen.
            // Forget the local key first. An unapproved server request also expires on its own.
            cancel()
            do { try forget() } catch {
                problem = .storage
                return
            }
            problem = nil
            try? await client.disconnect(phone)
            return
        }
        pause()
        await perform(.disconnecting) {
            do {
                try await self.client.disconnect(phone)
            } catch SharingError.expired {
                // Already revoked by the household.
            }
            try Task.checkCancellation()
            try self.forget()
        }
    }

    func cancel() {
        generation += 1
        worker?.cancel()
        worker = nil
        work = nil
        progress = nil
        changedWhileBusy = false
    }

    func onActive() async {
        if !ready { restore() }
        if work == .backgroundSync { cancel() }
        checkAccess()
        if isEnabled { await sync() }
    }

    func libraryChanged() async {
        checkAccess()
        if isBusy { changedWhileBusy = true } else if isEnabled { await sync() }
    }

    func sync(background: Bool = false) async {
        guard ready, isPaired, isEnabled, let phone else { return }
        await perform(background ? .backgroundSync : .syncing) {
            repeat {
                self.changedWhileBusy = false
                try self.ensureAccess()
                try await self.validate(phone)
                try await self.sendFavourites(phone, background: background)
            } while self.changedWhileBusy && !background
        }
    }

    private func sendFavourites(_ phone: PhotoConnection, background: Bool) async throws {
        let items = try await library.favourites(for: phone)
        try ensureAccess()
        guard var next = record, next.enabled else { throw CancellationError() }
        // Give pending hides first use of the background budget. A later check resumes
        // from the last successful operation even if iOS suspends this process.
        let budget = background ? 16 : Int.max
        let sent = try await reconcileVisibility(phone, items: items, next: &next, limit: budget)
        earlier = items.filter { next.excluded.contains($0.key) }
        let eligible = items.filter { !next.excluded.contains($0.key) && !next.delivered.contains($0.key) }
        lastSkipped = 0
        // Limit background work. Successfully sent items are checkpointed one by one.
        for (index, item) in eligible.prefix(budget - sent).enumerated() {
            try ensureAccess()
            progress = (index + 1, eligible.count)
            let bytes: Data
            do {
                bytes = try await library.jpeg(item, thumbnail: false)
            } catch {
                try ensureAccess()
                lastSkipped += 1
                continue
            }
            guard await library.isStillFavourite(item) else { continue }
            try ensureAccess()
            next.uncertainUploads.insert(item.key)
            try commit(next)
            let receipt = try await client.upload(bytes, requestID: "photo_" + item.key, on: phone)
            try ensureAccess()
            guard receipt.accepted else { throw SharingError.rejected }
            next.uncertainUploads.remove(item.key)
            next.delivered.insert(item.key)
            try commit(next)
        }
        try ensureAccess()
        next.lastChecked = Date()
        try commit(next)
        if lastSkipped > 0 { problem = .invalidPhoto }
    }

    // Only compare a successful full read with this installation's previous uploads.
    // A permission change, read failure or a missing ledger cannot clear the gallery.
    private func reconcileVisibility(
        _ phone: PhotoConnection, items: [Favourite],
        next: inout SharingRecord, limit: Int
    ) async throws -> Int {
        let current = Set(items.map(\.key))
        let hidden = next.delivered.union(next.uncertainUploads).subtracting(current)
        var changes = next.hidden.symmetricDifference(hidden).sorted()
        if let pending = next.pendingVisibility {
            let key = String(pending.uploadId.dropFirst("photo_".count))
            changes.removeAll { $0 == key }
            changes.insert(key, at: 0)
        }
        for key in changes.prefix(limit) {
            try ensureAccess()
            let uploadID = "photo_" + key
            let visible = !hidden.contains(key)
            let change: VisibilityCommand
            if let pending = next.pendingVisibility, pending.uploadId == uploadID, pending.visible == visible
            {
                change = pending
            } else {
                next.revision += 1
                change = VisibilityCommand(
                    requestId: PhotoCommand().requestId, uploadId: uploadID,
                    visible: visible, revision: next.revision)
                next.pendingVisibility = change
                try commit(next)
            }
            try await client.setVisibility(change, on: phone)
            try ensureAccess()
            if visible { next.hidden.remove(key) } else { next.hidden.insert(key) }
            next.pendingVisibility = nil
            try commit(next)
        }
        return min(limit, changes.count)
    }

    private func checkAccess() {
        access = library.access
        if isEnabled && access != .full {
            pause()
            problem = .access
        }
    }

    private func ensureAccess() throws {
        try Task.checkCancellation()
        guard library.access == .full else { throw SharingError.access }
    }

    private func validate(_ phone: PhotoConnection) async throws {
        let status = try await client.session(phone)
        try Task.checkCancellation()
        guard status == .connected else { throw SharingError.expired }
    }

    private func commit(_ next: SharingRecord) throws {
        try Task.checkCancellation()
        try store.save(next)
        record = next
    }

    private func forget() throws {
        try store.clear()
        phone = nil
        record = nil
        earlier = []
        lastSkipped = 0
    }

    private func perform(_ kind: Work, _ body: @escaping @MainActor () async throws -> Void) async {
        guard !isBusy, !Task.isCancelled else { return }
        generation += 1
        let ticket = generation
        work = kind
        let syncing = kind == .syncing || kind == .backgroundSync
        if kind != .checking && !syncing { problem = nil }
        let action = Task { @MainActor in
            do {
                try Task.checkCancellation()
                try await body()
                try Task.checkCancellation()
                if kind == .checking || (syncing && self.lastSkipped == 0) {
                    self.problem = nil
                }
            } catch {
                guard !Task.isCancelled, self.generation == ticket else { return }
                let issue = error as? SharingError ?? .unavailable
                if issue == .expired {
                    do { try self.forget() } catch {
                        self.problem = .storage
                        return
                    }
                }
                if issue == .access { self.checkAccess() }
                self.problem = issue
            }
        }
        worker = action
        await withTaskCancellationHandler {
            await action.value
        } onCancel: {
            action.cancel()
        }
        guard generation == ticket else { return }
        work = nil
        worker = nil
        progress = nil
    }
}
