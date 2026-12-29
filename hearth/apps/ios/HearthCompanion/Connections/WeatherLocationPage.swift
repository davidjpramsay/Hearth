import SwiftUI

struct WeatherLocationPage: View {
    @Environment(Household.self) private var home
    @State private var query = ""
    @State private var searched = false
    @State private var results: [Wire.WeatherLocationSearchResult] = []
    @State private var preview: Wire.WeatherLocationTestResult?
    @State private var checking = CommandState()
    var body: some View {
        Remote(Wire.WeatherLocation?.self, "/weather-location") { current in
            Form {
                if let current {
                    Section("Home forecast") {
                        Label(current.label, systemImage: "location.fill")
                    }
                }
                Section {
                    TextField("Town or suburb", text: $query)
                        .autocorrectionDisabled().submitLabel(.search)
                        .onSubmit { if !checking.busy { Task { await search() } } }
                        .onChange(of: query) {
                            results = []
                            preview = nil
                            searched = false
                            checking.reset()
                        }
                    Button("Find location", systemImage: "magnifyingglass") { Task { await search() } }
                        .disabled(!(2...100).contains(query.trimmed.count))
                    if checking.busy { ProgressView() }
                    if let issue = checking.failure { IssueLabel(issue: issue) }
                } footer: {
                    Text(
                        "Search by name to set the weather for everyone. This leaves your phone’s location private."
                    )
                }
                .disabled(checking.busy || !home.ready)
                if searched && results.isEmpty {
                    Quiet("No match. Try a nearby town.", icon: "location.slash")
                }
                ForEach(results) { item in
                    Button(item.label) {
                        Task {
                            preview = nil
                            await checking.run(in: home, refresh: false) { _ in
                                let request = Wire.WeatherLocationTestRequest(
                                    label: item.label, latitude: item.latitude,
                                    longitude: item.longitude, source: "search")
                                preview = try await home.send(
                                    "/weather-location-tests", request,
                                    as: Wire.WeatherLocationTestResult.self)
                            }
                        }
                    }.disabled(checking.busy)
                }
            }
            .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
                if let preview {
                    SheetFrame(title: "Check location") {
                        Form {
                            Intro(
                                icon: "location.fill", title: preview.location.label,
                                caption: "\(preview.current.temperatureCelsius)° · "
                                    + preview.current.condition.readable, tint: .lake)
                            CommandButton("Use this location", prominent: true, closes: true) { key in
                                let body = Wire.SaveWeatherLocationRequest(
                                    requestId: key, testId: preview.testId)
                                try await home.save("/weather-location", body, method: "PUT")
                            }
                        }
                    }
                }
            }
        }
    }
    private func search() async {
        guard (2...100).contains(query.trimmed.count) else { return }
        await checking.run(in: home, refresh: false) { _ in
            let request = Wire.WeatherLocationSearchRequest(query: query.trimmed)
            results = try await home.send(
                "/weather-location-searches", request, as: Wire.WeatherLocationSearchResults.self
            ).results
            searched = true
        }
    }
}
