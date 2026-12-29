import SwiftUI

extension String {
    var orNil: String? { trimmed.isEmpty ? nil : trimmed }
}

struct LocalDateField: View {
    @Environment(Household.self) private var home
    let title: String
    @Binding var value: String

    var body: some View {
        let clock = home.clock
        DatePicker(
            title, selection: Binding(get: { clock.date(value) }, set: { value = clock.key($0) }),
            displayedComponents: .date)
    }
}

struct LocalTimeField: View {
    @Environment(Household.self) private var home
    let title: String
    @Binding var value: String
    var body: some View {
        let clock = home.clock
        DatePicker(
            title,
            selection: Binding(
                get: { clock.date(clock.today, at: value) },
                set: { value = clock.timeKey($0) }), displayedComponents: .hourAndMinute)
    }
}

struct OptionalTimeField: View {
    let title: String
    @Binding var value: String?
    var initial: String = "08:00"
    var body: some View {
        Toggle(title, isOn: Binding(get: { value != nil }, set: { value = $0 ? initial : nil }))
        if value != nil {
            LocalTimeField(title: title, value: Binding(get: { value ?? initial }, set: { value = $0 }))
        }
    }
}

enum Weekdays {
    static let keys = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
    static let labels = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    static func name(_ key: String) -> String {
        keys.firstIndex(of: key).map { labels[$0] } ?? key.readable
    }
    static func summary(_ keys: [String]) -> String {
        let selected = Set(keys)
        if selected == Set(Self.keys) { return "Every day" }
        if selected == Set(Self.keys.prefix(5)) { return "Weekdays" }
        if selected == Set(Self.keys.suffix(2)) { return "Weekends" }
        return keys.map { String(name($0).prefix(3)) }.joined(separator: " · ")
    }
}

struct DaysPicker: View {
    @Binding var days: [String]
    var values = Weekdays.keys
    var exclusions: [String] = []
    var body: some View {
        ForEach(values, id: \.self) { day in
            SelectedRow(title: Weekdays.name(day), selected: days.contains(day)) {
                var set = Set(days)
                set.toggle(day)
                days = values.filter(set.contains)
            }.disabled(exclusions.contains(day))
        }
    }
}

struct PeoplePicker: View {
    @Environment(Household.self) private var home
    @Binding var selected: [String]
    var body: some View {
        ForEach(home.members) { member in
            Button {
                if selected.contains(member.id) {
                    selected.removeAll { $0 == member.id }
                } else {
                    selected.append(member.id)
                }
            } label: {
                HStack(spacing: 12) {
                    Avatar(member, size: 34)
                    Text(member.displayName)
                    Spacer()
                    Image(systemName: selected.contains(member.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(
                            selected.contains(member.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }.frame(minHeight: 42).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityValue(selected.contains(member.id) ? "Selected" : "Unselected")
        }
    }
}

struct Swatches: View {
    @Binding var chosen: String
    let choices: [String]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
            ForEach(choices, id: \.self) { color in
                Button {
                    chosen = color
                } label: {
                    Circle().fill(Color(hearth: color)).frame(width: 35, height: 35)
                        .overlay {
                            if chosen.lowercased() == color.lowercased() {
                                Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(.white)
                                    .shadow(radius: 2)
                            }
                        }.frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(color)
                    .accessibilityAddTraits(chosen.lowercased() == color.lowercased() ? .isSelected : [])
            }
        }
    }
}

struct AddControl: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(label, systemImage: "plus") }.accessibilityLabel(label)
    }
}

struct FormText: View {
    let label: String
    @Binding var text: String
    var max = 120
    var multiline = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: $text, axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 2...8 : 1...1)
            if text.count > max {
                Text("Keep this under \(max + 1) characters.").font(.caption).foregroundStyle(.red)
            }
        }.padding(.vertical, 4)
    }
}
