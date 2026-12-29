import SwiftUI

struct PhotosPage: View {
    @Environment(Household.self) private var home
    @Environment(FavouritesModel.self) private var favourites
    @State private var showingSharing = false
    @State private var selection: String?
    @State private var play = false

    var body: some View {
        Remote(Wire.PhotoGallery.self, "/photos") { gallery in
            HomePage {
                if let status = gallery.statusMessage { Quiet(status, icon: "info.circle") }
                if gallery.photos.isEmpty {
                    ContentUnavailableView(
                        "No shared photos", systemImage: "photo.on.rectangle",
                        description: Text(
                            favourites.isEnabled && favourites.phone?.origin == home.origin
                                ? "New favourites from Apple Photos will appear here after syncing."
                                : "Choose when this device shares pictures you heart in Apple Photos."))
                } else {
                    HStack {
                        Text(gallery.collection.name).font(.title3.bold())
                        Spacer()
                        Button {
                            play = true
                            selection = gallery.photos.randomElement()?.id
                        } label: {
                            Label("Slideshow", systemImage: "play.fill")
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
                Button {
                    showingSharing = true
                } label: {
                    HStack {
                        Intro(
                            icon: "heart.fill", title: HearthDevice.favourites,
                            caption: favourites.sharingCaption(for: home.origin), tint: .coral)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.contentShape(.rect)
                }.buttonStyle(.plain)
                LazyVGrid(columns: PhotoTile.columns, spacing: 5) {
                    ForEach(gallery.photos) { photo in
                        Button {
                            play = false
                            selection = photo.id
                        } label: {
                            PhotoTile(path: photo.thumbnailUrl, favourite: photo.favourite)
                        }.buttonStyle(.plain).accessibilityLabel(photo.alt)
                    }
                }
            }
            .fullScreenCover(
                isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })
            ) {
                if let selection {
                    PhotoViewer(photos: gallery.photos, start: selection, autoPlay: play)
                        .sensitiveScreen()
                }
            }
        }
        .sheet(isPresented: $showingSharing) { FavouritesSheet(model: favourites, home: home) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Destination.photoSettings) {
                    Image(systemName: "slider.horizontal.3")
                }.accessibilityLabel("Manage photos")
            }
        }
    }
}

struct PhotoTile: View {
    static let columns = [GridItem(.adaptive(minimum: 91, maximum: 160), spacing: 5)]
    let path: String
    let favourite: Bool
    var hidden = false
    var selected: Bool?
    var body: some View {
        Color.secondary.opacity(0.1).aspectRatio(1, contentMode: .fit)
            .overlay {
                FamilyImage(path: path, size: 360) { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 5) {
                    if favourite { Image(systemName: "heart.fill") }
                    if hidden { Image(systemName: "eye.slash.fill") }
                }.foregroundStyle(.white).font(.caption).shadow(radius: 2).padding(8)
            }
            .overlay(alignment: .topTrailing) {
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .symbolRenderingMode(.palette).foregroundStyle(Color.white, Color.pine)
                        .font(.title2).shadow(radius: 2).padding(6)
                }
            }.clipShape(.rect(cornerRadius: 9))
            .overlay {
                if selected == true { RoundedRectangle(cornerRadius: 9).strokeBorder(.tint, lineWidth: 3) }
            }
            .contentShape(.rect)
    }
}

private struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let photos: [Wire.PhotoAsset]
    @State private var selection: String
    @State private var playing: Bool
    @State private var remaining: [String] = []

    init(photos: [Wire.PhotoAsset], start: String, autoPlay: Bool) {
        self.photos = photos
        _selection = State(initialValue: start)
        _playing = State(initialValue: autoPlay && photos.count > 1)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(photos) { photo in
                    FamilyImage(path: photo.displayUrl, size: 2048, mode: .fit) {
                        Label("Photo unavailable", systemImage: "photo")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel(photo.alt).tag(photo.id)
                }
            }.tabViewStyle(.page(indexDisplayMode: .never))
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Done") { dismiss() }.frame(minHeight: 44)
                Spacer()
                if let i = photos.firstIndex(where: { $0.id == selection }) {
                    Text("\(i + 1) of \(photos.count)").font(.callout.monospacedDigit())
                }
                Spacer()
                if photos.count > 1 {
                    Button {
                        playing.toggle()
                    } label: {
                        Label(
                            playing ? "Pause" : "Play slideshow",
                            systemImage: playing ? "pause.fill" : "play.fill"
                        )
                        .labelStyle(.iconOnly).frame(width: 48, height: 44)
                    }
                }
            }.padding(.horizontal, 20).background(.black)
        }
        .preferredColorScheme(.dark).foregroundStyle(.white).tint(.white)
        .onChange(of: photos.map(\.id), initial: true) { _, ids in
            if !ids.contains(selection) { dismiss() }
            remaining = []
            if ids.count < 2 { playing = false }
        }
        .task(id: playing && phase == .active ? selection : nil) {
            guard playing, phase == .active, photos.count > 1 else { return }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            remaining.removeAll { $0 == selection }
            if remaining.isEmpty { remaining = photos.map(\.id).filter { $0 != selection }.shuffled() }
            if let next = remaining.popLast() { withAnimation { selection = next } }
        }
    }
}
