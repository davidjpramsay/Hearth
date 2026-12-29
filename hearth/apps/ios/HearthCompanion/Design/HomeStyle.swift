import SwiftUI

@MainActor
enum HearthDevice {
    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    static var model: String { isPad ? "iPad" : "iPhone" }
    static var favourites: String { model + " Favourites" }
}

extension Color {
    static let pine = Color(red: 0.11, green: 0.36, blue: 0.28)
    static let ochre = Color(red: 0.69, green: 0.37, blue: 0.15)
    static let lake = Color(red: 0.18, green: 0.42, blue: 0.61)
    static let heather = Color(red: 0.42, green: 0.34, blue: 0.65)
    static let coral = Color(red: 0.72, green: 0.29, blue: 0.31)

    init(hearth hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x31745F
        self.init(
            red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255)
    }
}

struct Fern: View {
    var width: CGFloat = 30
    var body: some View {
        Image("Fern").renderingMode(.template).resizable().scaledToFit()
            .frame(width: width, height: width * 1.15)
            .foregroundStyle(.tint).accessibilityHidden(true)
    }
}

struct Emblem: View {
    let icon: String
    var tint = Color.pine
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(.white).frame(width: size, height: size)
            .background(tint.gradient, in: .rect(cornerRadius: size * 0.32))
            .accessibilityHidden(true)
    }
}

struct HomePage<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18, content: content)
                .padding(.horizontal, 17).padding(.top, 8).padding(.bottom, 26)
                .frame(maxWidth: 800).frame(maxWidth: .infinity)
        }
        .background(CompanionPalette.paper(scheme))
        .scrollDismissesKeyboard(.interactively)
    }
}

struct Heading: View {
    let label: String
    var detail: String?
    init(_ label: String, _ detail: String? = nil) {
        self.label = label
        self.detail = detail
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            if let detail { Text(detail).font(.subheadline.weight(.medium)).foregroundStyle(.secondary) }
        }
    }
}

struct Intro: View {
    let icon: String
    let title: String
    var caption: String?
    var tint = Color.pine
    var body: some View {
        HStack(spacing: 14) {
            Emblem(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                if let caption { Text(caption).font(.subheadline).foregroundStyle(.secondary) }
            }
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

struct Quiet: View {
    var text: String
    var icon: String
    init(_ text: String, icon: String = "checkmark.circle") {
        self.text = text
        self.icon = icon
    }
    var body: some View {
        Label(text, systemImage: icon).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct IssueLabel: View {
    let issue: HouseholdError
    var body: some View {
        Label(issue.localizedDescription, systemImage: "exclamationmark.circle.fill")
            .font(.callout).symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Hearth. " + issue.localizedDescription)
    }
}

struct EqualPair<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder var content: () -> Content
    var body: some View {
        let layout =
            size >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout { content() }
    }
}

struct Pills<Choice: Hashable>: View {
    let values: [Choice]
    let label: (Choice) -> String
    @Binding var selected: Choice
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let active = selected == value
                    Button {
                        selected = value
                    } label: {
                        Text(label(value)).font(.subheadline.weight(.semibold)).fixedSize()
                            .padding(.horizontal, 15).frame(minHeight: 40)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(active ? Color.pine : Color.secondary.opacity(0.12), in: .capsule)
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(active ? [.isSelected] : [])
                }
            }.padding(.vertical, 2)
        }.scrollIndicators(.hidden)
    }
}

struct SheetFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var cancel = "Cancel"
    @ViewBuilder var content: () -> Content
    var body: some View {
        NavigationStack {
            content()
                .scrollDismissesKeyboard(.immediately)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(cancel) { dismiss() } }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            UIApplication.shared.sendAction(
                                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }.accessibilityLabel("Dismiss keyboard")
                    }
                }
        }.sensitiveScreen()
    }
}

struct SensitiveScreen: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.privacySensitive().overlay {
            if phase != .active {
                CompanionPalette.paper(scheme).ignoresSafeArea()
                    .overlay { Fern(width: 62) }.accessibilityHidden(true)
            }
        }
    }
}

extension View {
    func sensitiveScreen() -> some View { modifier(SensitiveScreen()) }
    func machineInput() -> some View {
        textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.none)
    }
}

struct SelectedRow: View {
    let title: String
    let selected: Bool
    let choose: () -> Void
    var body: some View {
        Button(action: choose) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .font(.title3)
            }.frame(minHeight: 38).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityValue(selected ? "Selected" : "Unselected")
    }
}

extension String {
    var readable: String {
        replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }
}
