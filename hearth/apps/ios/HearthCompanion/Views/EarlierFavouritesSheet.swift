import SwiftUI

struct EarlierFavouritesSheet: View {
    let model: FavouritesModel
    let items: [Favourite]
    @State private var selected = Set<String>()
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(
                        "Choose older favourites for the family screens. Only pictures that still have a heart will be sent."
                    )
                    .foregroundStyle(CompanionPalette.muted)
                    Button(selected.count == items.count ? "Deselect all" : "Select all") {
                        selected = selected.count == items.count ? [] : Set(items.map(\.key))
                    }
                    .frame(minHeight: 44)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                            FavouriteTile(
                                model: model, item: item, number: index + 1,
                                selected: selected.contains(item.key)
                            ) {
                                if !selected.insert(item.key).inserted { selected.remove(item.key) }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Earlier favourites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryAction(selected.isEmpty ? "Share selected" : "Share selected (\(selected.count))") {
                    confirming = true
                }
                .disabled(selected.isEmpty || model.isBusy || !model.isEnabled)
                .padding().background(.bar)
            }
            .confirmationDialog(
                "Share \(selected.count) with your household?",
                isPresented: $confirming, titleVisibility: .visible
            ) {
                Button("Share with Hearth") {
                    let keys = selected
                    dismiss()
                    Task { await model.includeEarlier(keys) }
                }
            } message: {
                Text("These pictures can appear on family screens. You can remove copies in Manage photos.")
            }
        }
    }
}

private struct FavouriteTile: View {
    let model: FavouritesModel
    let item: Favourite
    let number: Int
    let selected: Bool
    let toggle: () -> Void
    @State private var preview: UIImage?

    var body: some View {
        Button(action: toggle) {
            Color.secondary.opacity(0.1)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFill()
                    } else {
                        Image(systemName: "icloud").font(.title)
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .tint)
                        .background(.black.opacity(0.4), in: Circle())
                        .padding(7)
                }
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.tint, lineWidth: selected ? 4 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Favourite \(number)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: item.key) {
            if let data = await model.thumbnail(for: item), !Task.isCancelled {
                preview = UIImage(data: data)
            }
        }
        .onDisappear { preview = nil }
    }
}
