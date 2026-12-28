import Foundation

enum PhotoAccess: Sendable { case unknown, denied, restricted, limited, full }

/// Identifiers live only in this process. The UI never uses them as labels.
struct Favourite: Identifiable, Hashable, Sendable {
    let id: String
    let key: String
}

protocol FavouriteLibrary: Sendable {
    var access: PhotoAccess { get }
    func requestAccess() async -> PhotoAccess
    func favourites(for phone: PhotoConnection) async throws -> [Favourite]
    func isStillFavourite(_ item: Favourite) async -> Bool
    func jpeg(_ item: Favourite, thumbnail: Bool) async throws -> Data
}
