import AVFoundation
import SwiftUI
import VisionKit

struct ConnectHousehold: View {
    let access: PhoneAccess
    let favourites: FavouritesModel
    @State private var input = ConnectInput()
    @State private var showingScanner = false
    @State private var showingPhotos = false
    @State private var confirmOwner = false
    @State private var issue: String?
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool

    var body: some View {
        ZStack {
            HomePage {
                HStack(spacing: 10) {
                    Fern(width: 32)
                    Text("Hearth").font(.title.bold())
                }.padding(.top, 16)
                if let message = issue {
                    Label(message, systemImage: "exclamationmark.circle").font(.callout)
                } else if let issue = access.error {
                    IssueLabel(issue: issue)
                }
                if let saved = access.connection {
                    if saved.state == .pending {
                        waiting
                    } else {
                        Panel {
                            if access.error == nil {
                                ProgressView("Opening your home…")
                            } else {
                                Heading("Can’t open this home")
                                if access.error == .disconnected {
                                    Text("Your connection is saved. Check your home network or VPN.")
                                }
                                PrimaryAction("Try again", busy: access.busy) {
                                    Task { await access.check() }
                                }
                            }
                        }
                    }
                } else if !access.started {
                    if access.error == nil {
                        ProgressView()
                    } else {
                        PrimaryAction("Try again") { Task { await access.foreground() } }
                    }
                } else {
                    form
                }

                if access.connection == nil || access.error != nil {
                    Button {
                        showingPhotos = true
                    } label: {
                        HStack {
                            Intro(
                                icon: "heart.fill", title: HearthDevice.favourites,
                                caption: favourites.sharingCaption(), tint: .coral)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.padding(16).background(.background, in: .rect(cornerRadius: 20))
                    }.buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            if input.address.isEmpty { input.address = favourites.phone?.origin.absoluteString ?? "" }
            if input.name.isEmpty { input.name = "Hearth on " + HearthDevice.model }
        }
        .onChange(of: favourites.phone?.origin) { _, origin in
            if input.address.isEmpty && input.link == nil { input.address = origin?.absoluteString ?? "" }
        }
        .onChange(of: access.connection?.state) { _, state in
            if state != nil {
                input.code = ""
                input.link = nil
            }
        }
        .sheet(isPresented: $showingPhotos) { FavouritesSheet(model: favourites) }
        .sheet(isPresented: $showingScanner) {
            SheetFrame(title: "Scan a Hearth QR") {
                QRScanner { link in
                    showingScanner = false
                    read(link)
                }.ignoresSafeArea(edges: .bottom)
            }
        }
        .confirmationDialog(
            "Replace the existing owner phone?", isPresented: $confirmOwner,
            titleVisibility: .visible
        ) {
            Button("Replace owner phone", role: .destructive) {
                if access.connection != nil {
                    Task { await access.check(confirmOwner: true) }
                } else {
                    connect()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The old owner phone will lose access. Other phones and screens stay connected.")
        }
        .task(id: phase) {
            guard phase == .active else { return }
            // Stay alive through the exchange. A task keyed to the session state would
            // cancel the first dashboard load when the token becomes active.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if access.connection != nil, access.home == nil, access.error == nil { await access.check() }
            }
        }
    }

    private var waiting: some View {
        Panel {
            if access.pending?.purpose == "recover-owner", let p = access.pending,
                p.state == "approved" || p.state == "connected"
            {
                Heading("Owner recovery approved")
                Text("Continue as \(p.adultName) to move the owner connection to this device.")
                Button("Replace owner phone", role: .destructive) { confirmOwner = true }
            } else {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.largeTitle).foregroundStyle(
                    .tint)
                Heading("Waiting for approval")
                if let p = access.pending {
                    Text(
                        "Ask the person who invited you to approve **\(p.phoneName ?? "this phone")** for **\(p.adultName)** in Phones & screens."
                    )
                }
                if access.error == nil {
                    ProgressView()
                } else {
                    Button("Check again") { Task { await access.check() } }
                }
            }
            Button("Cancel request", role: .cancel) { access.cancelInvitation() }
        }.disabled(access.busy)
    }

    private var form: some View {
        Group {
            if input.link == nil {
                Text("Bring your home together").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(
                    "In your Hearth web app, open **More → Phones & screens → Add phone**. Choose your name, then use the six letters here or scan the QR."
                )
                .foregroundStyle(.secondary)
                HStack {
                    Button {
                        scan()
                    } label: {
                        Label("Scan QR", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                    PasteButton(payloadType: String.self) { values in
                        if let first = values.first {
                            if first.normalisedCode.isInvitationCode {
                                input.code = first.normalisedCode
                            } else {
                                read(PhoneLink(first.trimmed))
                            }
                        }
                    }.accessibilityLabel("Paste invitation or setup link")
                }.controlSize(.large)
            } else {
                Heading(
                    input.link?.kind == .setup
                        ? "Set up your home"
                        : input.link?.kind == .invitation ? "Check your invitation" : "Recover owner access")
            }
            Panel {
                if let link = input.link {
                    Text("Connect only if you recognise this Hearth address.").font(.callout)
                    Text(link.origin.absoluteString).font(.headline).fixedSize(
                        horizontal: false, vertical: true)
                    Button("Use another invitation") {
                        input.link = nil
                        input.address = favourites.phone?.origin.absoluteString ?? ""
                        input.requestID = PhotoCommand().requestId
                    }
                    if link.kind == .setup {
                        field("Household", value: $input.home, prompt: "Home")
                        field("Your name", value: $input.adult, prompt: "First name")
                        ZonePicker(zone: $input.timezone)
                    }
                } else {
                    field("Hearth address", value: $input.address, prompt: "hearth.example.com")
                        .machineInput().keyboardType(.URL)
                    field("Six letters", value: $input.code, prompt: "ABCDEF")
                        .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(
                            .asciiCapable
                        )
                        .onChange(of: input.code) { _, value in
                            if value.normalisedCode != value { input.code = value.normalisedCode }
                        }
                }
                field(
                    HearthDevice.isPad ? "iPad name" : "Phone name", value: $input.name,
                    prompt: "My " + HearthDevice.model)
                let replacing = input.link?.kind == .recovery || input.link?.kind == .replacement
                PrimaryAction(
                    replacing
                        ? "Review owner recovery"
                        : input.link?.kind == .setup ? "Create household" : "Request connection",
                    busy: access.busy
                ) {
                    if replacing { confirmOwner = true } else { connect() }
                }.disabled(!input.isValid)
            }
            Label("Connecting won’t start photo sharing.", systemImage: "lock.fill")
                .font(.footnote).foregroundStyle(.secondary)
        }.disabled(access.busy)
    }

    private func field(_ label: String, value: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.bold())
            TextField(label, text: value, prompt: Text(prompt))
                .focused($editing).padding(13).background(
                    .secondary.opacity(0.09), in: .rect(cornerRadius: 12))
        }
    }
    private func connect() {
        editing = false
        issue = nil
        Task { await access.connect(input) }
    }
    private func read(_ link: PhoneLink?) {
        guard let link else {
            issue = "Use a Hearth phone invitation or setup QR. You can also enter the six letters."
            return
        }
        input.address = link.origin.absoluteString
        input.code = ""
        input.link = link
        input.requestID = PhotoCommand().requestId
        issue = nil
    }
    private func scan() {
        Task {
            guard DataScannerViewController.isSupported,
                await AVCaptureDevice.requestAccess(for: .video),
                DataScannerViewController.isAvailable
            else {
                issue = "Camera unavailable. Enter the six letters or paste a Hearth invitation."
                return
            }
            showingScanner = true
        }
    }
}

struct ZonePicker: View {
    @Binding var zone: String
    @State private var showing = false
    var body: some View {
        Button {
            showing = true
        } label: {
            LabeledContent("Time zone", value: zone.replacingOccurrences(of: "_", with: " "))
        }.sheet(isPresented: $showing) {
            SheetFrame(title: "Time zone", cancel: "Done") { ZoneList(zone: $zone) }
        }
    }
}

private struct ZoneList: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var zone: String
    @State private var query = ""
    var body: some View {
        List(
            TimeZone.knownTimeZoneIdentifiers.filter {
                query.isEmpty
                    || $0.localizedCaseInsensitiveContains(query.replacingOccurrences(of: " ", with: "_"))
            }, id: \.self
        ) { name in
            SelectedRow(title: name.replacingOccurrences(of: "_", with: " "), selected: name == zone) {
                zone = name
                dismiss()
            }
        }.searchable(text: $query).navigationTitle("Time zone")
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let complete: (PhoneLink?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(complete: complete) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() } catch { complete(nil) }
        }
        return scanner
    }
    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }
    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let complete: (PhoneLink?) -> Void
        private var finished = false
        init(complete: @escaping (PhoneLink?) -> Void) { self.complete = complete }
        func dataScanner(
            _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    finished = true
                    dataScanner.stopScanning()
                    complete(PhoneLink(value))
                    return
                }
            }
        }
    }
}
