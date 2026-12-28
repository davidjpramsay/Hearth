import SwiftUI

struct SharingPanel: View {
    let model: FavouritesModel
    let showEarlier: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var scheme

    private var status: (title: String, symbol: String) {
        guard model.isEnabled else { return ("Sharing is off", "pause.circle") }
        switch model.problem {
        case .unavailable: return ("Waiting for Hearth", "wifi.slash")
        case .disabled: return ("Photos is off", "pause.circle")
        case .invalidPhoto: return ("Some photos are waiting", "icloud")
        case .some: return ("Sharing interrupted", "exclamationmark.circle")
        case nil: return ("Sharing is on", "checkmark.circle.fill")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Favourites").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Label(status.title, systemImage: status.symbol)
                .font(.headline).foregroundStyle(.tint)
        }

        if model.isEnabled {
            sharing
        } else {
            Panel {
                if model.access == .full {
                    Text("Share new favourites").font(.title2.bold())
                    Text(
                        "Photos you heart from now on can appear on family screens. Your existing favourites stay private until you choose them."
                    )
                    PrimaryAction("Start sharing new favourites", busy: model.isBusy) {
                        Task { await model.enable() }
                    }
                } else {
                    access
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Label("A copy for your family", systemImage: "photo.stack")
                .font(.headline)
            Text(
                "Only stills without location data are sent. Videos and hidden photos stay private. Removing a heart hides your copy on the next check. Other people’s copies can still appear."
            )
            .font(.callout).foregroundStyle(CompanionPalette.muted)
        }
    }

    @ViewBuilder private var access: some View {
        switch model.access {
        case .unknown:
            Text("Find your favourites").font(.title2.bold())
            Text(
                "Choose **Full Access** so Hearth can see when you tap a heart in Photos. It won’t edit your library or share anything until you turn sharing on."
            )
            PrimaryAction("Allow Photos access", busy: model.isBusy) {
                Task { await model.requestAccess() }
            }
        case .restricted:
            Text("Photos access is restricted").font(.headline)
            Text(
                "This iPhone’s restrictions prevent automatic sharing. You can still add pictures in Manage photos."
            )
        case .limited, .denied:
            Text(model.access == .limited ? "Limited Photos access" : "Photos access is off").font(.headline)
            Text(
                "To detect new favourites, choose **Photos → Full Access** in Settings. You can also add individual pictures in Manage photos."
            )
            PrimaryAction("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .full:
            EmptyView()
        }
    }

    @ViewBuilder private var sharing: some View {
        Panel {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "heart.fill").font(.title2).foregroundStyle(.tint)
                    .frame(width: 58, height: 58)
                    .background(CompanionPalette.green(scheme).opacity(0.11), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(model.sharedCount)").font(.largeTitle.weight(.semibold))
                    Text("Shared from this iPhone").font(.subheadline)
                }
            }.accessibilityElement(children: .combine)
            if let progress = model.progress {
                ProgressView(value: Double(progress.current - 1), total: Double(progress.total)) {
                    Text("Sharing \(progress.current) of \(progress.total)…")
                }
            } else if let checked = model.record?.lastChecked {
                Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(CompanionPalette.muted)
            }
            PrimaryAction(model.isBusy ? "Checking…" : "Check now", busy: model.isBusy) {
                Task { await model.sync() }
            }
            Button("Pause sharing") { model.pause() }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        if !model.earlier.isEmpty {
            Button(action: showEarlier) {
                HStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle.angled").font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Earlier favourites").font(.headline)
                        Text("\(model.earlier.count) available to choose").font(.subheadline)
                            .foregroundStyle(Color.primary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.subheadline)
                }
                .multilineTextAlignment(.leading)
                .padding(18)
                .background(CompanionPalette.green(scheme).opacity(0.09), in: .rect(cornerRadius: 20))
            }
            .disabled(model.isBusy)
        }
        Text("Hearth checks while open. iOS can also check while this phone is charging and online.")
            .font(.callout).foregroundStyle(CompanionPalette.muted)
    }
}
