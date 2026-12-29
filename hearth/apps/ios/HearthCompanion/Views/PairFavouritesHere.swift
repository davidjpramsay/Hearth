import SwiftUI

/// An adult can explicitly grant this installation upload access. Approval and
/// sharing are separate actions. The adult session is never used for uploads.
struct PairFavouritesHere: View {
    let model: FavouritesModel
    let home: Household
    @State private var label = ""
    var body: some View {
        Panel {
            Intro(icon: "heart.fill", title: HearthDevice.favourites, caption: home.home.name, tint: .coral)
            Text(
                "Share new pictures you heart in Apple Photos. You’ll choose when to start, and whether to include earlier favourites."
            )
            TextField("Phone name", text: $label).textFieldStyle(.roundedBorder)
            CommandButton(
                "Connect photo sharing", prominent: true,
                confirm: "Allow this device to send favourite photos to \(home.home.name)?"
            ) { id in
                guard home.enabled.photos else { throw HouseholdError.disabled }
                if model.phone == nil { await model.connect(address: home.origin.absoluteString) }
                guard let phone = model.phone, phone.origin == home.origin,
                    let code = phone.pending?.code
                else {
                    if model.isPaired && model.phone?.origin == home.origin { return }
                    throw HouseholdError.disconnected
                }
                _ = try await home.send(
                    "/photo-companions/approvals",
                    Wire.PhotoCompanionApproval(requestId: id, code: code, label: label.trimmed),
                    as: Wire.PhotoCompanionDevice.self)
                await model.checkApproval()
            }.disabled(
                !home.enabled.photos || model.isBusy || label.trimmed.isEmpty || label.trimmed.count > 40)
        }.onAppear {
            if label.isEmpty { label = home.actor.displayName + "’s " + HearthDevice.model }
        }
    }
}
