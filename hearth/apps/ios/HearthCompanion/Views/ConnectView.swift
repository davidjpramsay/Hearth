import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ConnectView: View {
    let model: FavouritesModel
    @Binding var address: String
    @FocusState private var editing: Bool

    private var valid: Bool { (try? PhotoConnection.validatedOrigin(address)) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "photo.stack.fill")
                .font(.system(size: 56, weight: .medium)).foregroundStyle(.tint)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "heart.fill").font(.title2)
                        .foregroundStyle(Color(red: 0.85, green: 0.34, blue: 0.29))
                        .padding(5).background(.background, in: Circle())
                        .offset(x: 12, y: 5)
                }
                .padding(.bottom, 8).accessibilityHidden(true)
            Text("Share your favourites").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text("Tap the heart in Apple Photos to add a picture to your family’s Hearth.")
                .font(.title3).foregroundStyle(CompanionPalette.muted)
        }
        Panel {
            Text("Hearth address").font(.headline)
            TextField(
                "Hearth address", text: $address,
                prompt: Text("hearth.example.com").foregroundColor(CompanionPalette.muted)
            )
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .submitLabel(.go).focused($editing)
            .padding(14).background(.secondary.opacity(0.09), in: .rect(cornerRadius: 12))
            .accessibilityLabel("Hearth address")
            .onSubmit { if valid { connect() } }
            if !address.isEmpty && !valid && !editing {
                Text(SharingError.address.localizedDescription).font(.footnote)
            }
            Text(
                "On your connected phone, open **More → Manage photos → iPhone Favourites** to find the address."
            )
            .font(.callout).foregroundStyle(CompanionPalette.muted)
            PrimaryAction("Get connection code", busy: model.isBusy, action: connect)
                .disabled(!valid)
        }
        Label("Connecting won’t share any photos. You’ll choose when to start.", systemImage: "hand.raised")
            .font(.callout).foregroundStyle(CompanionPalette.muted)
    }

    private func connect() {
        editing = false
        Task { await model.connect(address: address) }
    }
}

struct ApprovalView: View {
    let model: FavouritesModel
    let pairing: Pairing
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var copied = false

    var body: some View {
        Text("Connect this \(HearthDevice.model)").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
        Panel {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Your six letters").font(.headline)
                    Spacer()
                    copyButton
                }
                VStack(alignment: .leading) {
                    Text("Your six letters").font(.headline)
                    copyButton
                }
            }
            Text(pairing.code).font(.system(.largeTitle, design: .monospaced).bold())
                .tracking(6).foregroundStyle(.tint)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, minHeight: 86)
                .background(CompanionPalette.green(scheme).opacity(0.09), in: .rect(cornerRadius: 16))
                .accessibilityLabel(pairing.code.map(String.init).joined(separator: " "))
            Text(
                "In **More → Manage photos → iPhone Favourites**, paste these letters, name this device and tap **Approve iPhone**."
            )
            Text("Code expires at \(pairing.expiresAt.formatted(date: .omitted, time: .shortened)).")
                .font(.callout).foregroundStyle(CompanionPalette.muted)
            PrimaryAction("Check approval", busy: model.isBusy) {
                Task { await model.checkApproval() }
            }
            Button("Cancel connection") { Task { await model.disconnect() } }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .task(id: phase) {
            guard phase == .active else {
                copied = false
                return
            }
            while !Task.isCancelled && model.phone?.pending == pairing {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                await model.checkApproval()
            }
        }
    }

    private var copyButton: some View {
        Button {
            copied = pairing.copyLetters(to: .general)
        } label: {
            Label(copied ? "Copied" : "Copy letters", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.callout.weight(.semibold)).frame(minHeight: 44)
        }
        .disabled(pairing.expiresAt <= Date())
        .accessibilityHint("Copies six letters on this device until the code expires.")
    }
}

extension Pairing {
    // Only these letters go on this device's clipboard, never the phone key.
    @MainActor
    func copyLetters(to pasteboard: UIPasteboard) -> Bool {
        guard expiresAt > Date(), code.wholeMatch(of: /[A-HJ-NP-Z]{6}/) != nil else { return false }
        pasteboard.setItems(
            [[UTType.utf8PlainText.identifier: code]],
            options: [.localOnly: true, .expirationDate: expiresAt])
        return true
    }
}
