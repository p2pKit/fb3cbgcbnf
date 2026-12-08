import AppIntents
import MediaIntents

@available(iOS 27, *)
@UnionValue
enum AudioItem {
    case song(SongEntity)
    case album(AlbumEntity)
    case artist(ArtistEntity)
}

@available(iOS 27, *)
@AppEntity(schema: .audio.song)
struct SongEntity: IndexedEntity {
    static let defaultQuery = SongEntityQuery()
    let id: Int
    @Property(indexingKey: \.title) var title: String
    var artists: [ArtistEntity]
    var album: AlbumEntity?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(title: String) {
        self.id = title.hashValue
        self.title = title
        self.artists = []
        self.album = nil
    }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.album)
struct AlbumEntity {
    static let defaultQuery = AlbumEntityQuery()
    let id: Int
    var title: String
    var artists: [ArtistEntity]
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(title: String) {
        self.id = title.hashValue
        self.title = title
        self.artists = []
    }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.artist)
struct ArtistEntity {
    static let defaultQuery = ArtistEntityQuery()
    let id: Int
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    init(name: String) {
        self.id = name.hashValue
        self.name = name
    }
}

@available(iOS 27, *)
struct SongEntityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [SongEntity] { [] }
}
@available(iOS 27, *)
struct AlbumEntityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [AlbumEntity] { [] }
}
@available(iOS 27, *)
struct ArtistEntityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [ArtistEntity] { [] }
}
