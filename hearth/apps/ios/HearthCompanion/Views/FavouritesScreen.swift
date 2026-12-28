import SwiftUI

struct FavouritesScreen: View {
    let model: FavouritesModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var review: Review?
    @State private var confirmingDisconnect = false
    @State private var address = ""

    private struct Review: Identifiable {
        let id = UUID()
        let items: [Favourite]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 8) {
                        Image("Fern").renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 34, height: 40).foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text("Hearth").font(.title2.weight(.bold))
                        Spacer()
                        if model.isPaired {
                            Menu {
                                Button("Disconnect iPhone", systemImage: "xmark.circle", role: .destructive) {
                                    confirmingDisconnect = true
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title2).frame(
                                    width: 44, height: 44)
                            }
                            .accessibilityLabel("Connection options")
                        }
                    }
                    if let message = model.problem?.errorDescription, model.problem != .access {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(.callout).foregroundStyle(.primary)
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.orange.opacity(0.13), in: .rect(cornerRadius: 18))
                            .accessibilityLabel("Sharing issue. " + message)
                    }
                    if !model.ready {
                        Text("Unlock this iPhone to read your sharing settings.")
                        PrimaryAction("Try again") { model.restore() }
                    } else if let phone = model.phone {
                        if let pending = phone.pending {
                            ApprovalView(model: model, pairing: pending)
                        } else {
                            SharingPanel(model: model) {
                                review = Review(items: model.earlier)
                            }
                        }
                        Label(phone.origin.absoluteString, systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(CompanionPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ConnectView(model: model, address: $address)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(CompanionPalette.paper(scheme))
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $review) { selection in
                EarlierFavouritesSheet(model: model, items: selection.items)
                    .overlay { privacyCover }
            }
            .confirmationDialog(
                "Disconnect this iPhone?", isPresented: $confirmingDisconnect,
                titleVisibility: .visible
            ) {
                Button("Disconnect iPhone", role: .destructive) {
                    Task { await model.disconnect() }
                }
            } message: {
                Text("Sharing stops on this phone. Pictures already on Hearth stay there.")
            }
        }
        .tint(CompanionPalette.green(scheme))
        .task(id: phase) {
            if phase == .active { await model.onActive() }
            if phase == .background {
                review = nil
                if model.work == .syncing { model.cancel() }
            }
        }
        .onChange(of: model.isEnabled) { _, enabled in
            if !enabled { review = nil }
        }
        .overlay { privacyCover }
    }

    @ViewBuilder private var privacyCover: some View {
        if phase != .active {
            CompanionPalette.paper(scheme).ignoresSafeArea()
                .overlay(
                    Image("Fern").renderingMode(.template).resizable().scaledToFit().frame(width: 68)
                        .foregroundStyle(CompanionPalette.green(scheme))
                )
                .accessibilityHidden(true)
        }
    }
}

enum CompanionPalette {
    static let muted = Color.primary.opacity(0.68)

    static func green(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.54, green: 0.86, blue: 0.70) : Color(red: 0.10, green: 0.39, blue: 0.30)
    }

    static func paper(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.065, green: 0.095, blue: 0.085) : Color(red: 0.975, green: 0.967, blue: 0.944)
    }
}

struct Panel<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(
                scheme == .dark ? Color.white.opacity(0.07) : Color.white,
                in: .rect(cornerRadius: 24))
    }
}

struct PrimaryAction: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let busy: Bool
    let action: () -> Void

    init(_ title: String, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                if busy { ProgressView().tint(.white) }
                Text(title).font(.headline)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 34)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 15))
        .tint(CompanionPalette.green(.light))
        .foregroundStyle(isEnabled && !busy ? Color.white : CompanionPalette.muted)
        .disabled(busy)
    }
}
