import SwiftUI

struct PhotoSettingsPage: View {
    @Environment(Household.self) private var home
    @Environment(FavouritesModel.self) private var favourites
    @State private var showingSharing = false
    @State private var approval = false

    var body: some View {
        Remote(Wire.PhotoSourceIndexStatus.self, "/photo-source") { source in
            HomePage {
                Panel {
                    Button {
                        showingSharing = true
                    } label: {
                        HStack {
                            Intro(
                                icon: "heart.fill", title: HearthDevice.favourites,
                                caption: favourites.sharingCaption(for: home.origin), tint: .coral)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(.rect)
                    }.buttonStyle(.plain)
                    Divider()
                    DisclosureGroup("Sharing devices") {
                        Remote([Wire.PhotoCompanionDevice].self, "/photo-companions") { devices in
                            ForEach(devices.filter(\.active)) { device in
                                HStack {
                                    Text(device.label)
                                    Spacer()
                                    CommandButton(
                                        "Disconnect", destructive: true,
                                        confirm:
                                            "Stop photo sharing from \(device.label)? Pictures already shared stay in Hearth."
                                    ) { key in
                                        try await home.save(
                                            "/photo-companions/\(device.id)/revocations",
                                            PhotoCommand(requestId: key))
                                    }
                                }
                            }
                            Button("Approve another device", systemImage: "plus") { approval = true }
                                .frame(minHeight: 44, alignment: .leading)
                        }
                    }.padding(.vertical, 6)
                }
                PhotoManager(source: source)
                Panel {
                    DisclosureGroup("Photo source") {
                        Text(source.collection.source.label).font(.headline)
                        if let message = source.collection.source.message { Text(message) }
                        if source.folderImport.configured { Text(source.folderImport.message) }
                        if source.scanInProgress {
                            ProgressView("Checking pictures")
                        } else {
                            CommandButton("Check for changes", icon: "arrow.clockwise") { id in
                                try await home.save(
                                    "/photo-source/refreshes", PhotoCommand(requestId: id), timeout: 120)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingSharing) { FavouritesSheet(model: favourites, home: home) }
        .sheet(isPresented: $approval) { PhotoApproval() }
    }
}

private struct PhotoApproval: View {
    @Environment(Household.self) private var home
    @State private var code = ""
    @State private var label = ""
    var body: some View {
        SheetFrame(title: "Approve photo sharing") {
            Form {
                Section {
                    TextField("Six letters", text: $code).textInputAutocapitalization(.characters)
                        .autocorrectionDisabled().onChange(of: code) { _, next in code = next.normalisedCode }
                    TextField("Device name", text: $label)
                } footer: {
                    Text(
                        "Use the letters on the other device’s Favourites screen. This only lets that device send its chosen photos."
                    )
                }
                CommandButton(
                    "Approve device", prominent: true, closes: true,
                    confirm: "Allow \(label.trimmed) to share photos with \(home.home.name)?"
                ) { key in
                    let request = Wire.PhotoCompanionApproval(
                        requestId: key, code: code, label: label.trimmed)
                    try await home.save("/photo-companions/approvals", request)
                }.disabled(!code.isInvitationCode || !(1...40).contains(label.trimmed.count)).id(code + label)
            }
        }
    }
}

enum GalleryFilter: String, CaseIterable {
    case visible = "Showing"
    case favourites = "Favourites"
    case hidden = "Hidden"
    func includes(_ photo: Wire.PhotoCurationAsset) -> Bool {
        switch self {
        case .visible: !photo.hidden
        case .favourites: !photo.hidden && photo.favourite
        case .hidden: photo.hidden
        }
    }
}

private struct PhotoManager: View {
    let source: Wire.PhotoSourceIndexStatus
    @Environment(Household.self) private var home
    @State private var filter = GalleryFilter.visible
    @State private var selected: [String: PhotoCommand] = [:]
    @State private var selecting = false
    @State private var inspected: Wire.PhotoCurationAsset?
    @State private var removing = false
    @State private var confirmation = false
    @State private var failure: HouseholdError?
    private var photos: [Wire.PhotoCurationAsset] { source.photos.filter(filter.includes) }
    private var allowed: Set<String> { Set(photos.filter(\.canDeletePermanently).map(\.id)) }

    var body: some View {
        HStack {
            Heading("Photos", String(photos.count))
            if selecting || !allowed.isEmpty {
                Button(selecting ? "Cancel" : "Select") {
                    selecting.toggle()
                    selected = [:]
                    failure = nil
                }.buttonStyle(.bordered)
            }
        }.disabled(removing)
        Pills(values: GalleryFilter.allCases, label: { $0.rawValue }, selected: $filter)
            .disabled(selecting)
        if photos.isEmpty { Quiet("No photos here", icon: "photo") }
        if selecting {
            Quiet(
                "Only photos stored by Hearth can be removed. Your originals stay in Apple Photos.",
                icon: "info.circle")
        }
        LazyVGrid(columns: PhotoTile.columns, spacing: 5) {
            ForEach(photos) { photo in
                Button {
                    if !selecting {
                        inspected = photo
                    } else if selected.removeValue(forKey: photo.id) == nil {
                        selected[photo.id] = PhotoCommand()
                    }
                } label: {
                    PhotoTile(
                        path: photo.thumbnailUrl, favourite: photo.favourite, hidden: photo.hidden,
                        selected: selecting && photo.canDeletePermanently ? selected[photo.id] != nil : nil
                    )
                    .opacity(selecting && !photo.canDeletePermanently ? 0.4 : 1)
                }.buttonStyle(.plain).disabled(removing || (selecting && !photo.canDeletePermanently))
                    .accessibilityLabel(photo.alt).accessibilityAddTraits(
                        selected[photo.id] != nil ? [.isSelected] : [])
            }
        }
        .onChange(of: allowed) { _, ids in selected = selected.filter { ids.contains($0.key) } }
        .sheet(item: $inspected) { photo in PhotoActions(photo: photo) }
        .toolbar {
            if selecting {
                ToolbarItem(placement: .primaryAction) {
                    if removing {
                        ProgressView()
                    } else {
                        Button("Remove (\(selected.count))", role: .destructive) { confirmation = true }
                            .disabled(!home.ready || selected.isEmpty)
                            .confirmationDialog(
                                "Permanently delete \(selected.count) selected photos from Hearth?",
                                isPresented: $confirmation, titleVisibility: .visible
                            ) {
                                Button("Delete from Hearth", role: .destructive) { Task { await remove() } }
                            }
                    }
                }
            }
        }
        .alert(
            "Removal stopped",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) { failure = nil }
        } message: {
            Text(
                (failure?.localizedDescription ?? "") + " Only photos still to be confirmed remain selected.")
        }
    }

    private func remove() async {
        guard !removing, !selected.isEmpty, Set(selected.keys).isSubset(of: allowed) else { return }
        removing = true
        defer {
            home.images.clear()
            home.changed()
            removing = false
            selecting = !selected.isEmpty
        }
        for (id, command) in selected {
            guard home.enabled.photos, allowed.contains(id) else { break }
            do {
                try await home.save("/photo-assets/\(id)/deletions", command)
                selected.removeValue(forKey: id)
            } catch {
                failure = HouseholdError.safe(error)
                break
            }
        }
    }
}

private struct PhotoActions: View {
    @Environment(Household.self) private var home
    let photo: Wire.PhotoCurationAsset
    var body: some View {
        SheetFrame(title: "Shared photo", cancel: "Done") {
            HomePage {
                FamilyImage(
                    path: photo.hidden ? photo.thumbnailUrl : photo.displayUrl, size: 1500, mode: .fit
                ) {
                    Label("Photo unavailable", systemImage: "photo")
                }.aspectRatio(CGFloat(photo.width) / CGFloat(max(1, photo.height)), contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 430)
                    .accessibilityLabel(photo.alt)
                Panel {
                    action(
                        photo.favourite ? "Remove from Hearth favourites" : "Favourite in Hearth",
                        photo.favourite ? "heart.slash" : "heart",
                        photo.favourite ? "unfavourite" : "favourite")
                    Divider()
                    action(
                        photo.hidden ? "Show in Hearth" : "Hide in Hearth",
                        photo.hidden ? "eye" : "eye.slash", photo.hidden ? "unhide" : "hide")
                    if photo.canDeletePermanently {
                        Divider()
                        CommandButton(
                            "Delete from Hearth", icon: "trash", destructive: true, closes: true,
                            confirm: "Permanently delete this copy? Your original stays in Apple Photos."
                        ) { key in
                            try await home.save(
                                "/photo-assets/\(photo.id)/deletions", PhotoCommand(requestId: key))
                            home.images.clear()
                        }
                    }
                }
            }
        }
    }
    private func action(_ title: String, _ icon: String, _ action: String) -> some View {
        CommandButton(title, icon: icon, closes: true) { key in
            let request = Wire.UpdatePhotoCurationRequest(requestId: key, action: action)
            try await home.save("/photo-assets/\(photo.id)/curation-actions", request)
            home.images.clear()
        }
    }
}
