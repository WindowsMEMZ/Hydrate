//
//  Models.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/4/30.
//

import SwiftUI

struct WorkPage: Decodable {
    let works: [Work]
    let pagination: Pagination?
    
    var totalPages: Int {
        guard let pagination, pagination.pageSize > 0, pagination.totalCount > 0 else { return 1 }
        return (pagination.totalCount - 1) / pagination.pageSize + 1
    }
    
    struct Pagination: Decodable {
        let pageSize: Int
        let totalCount: Int
    }
}

struct Work: Identifiable, Equatable, Codable {
    var id: Int
    var title: String
    var circle_id: Int
    var name: String
    var nsfw: Bool
    var release: String
    var dl_count: Int
    var price: Int
    var review_count: Int
    var rate_count: Int
    var rate_average_2dp: Double
    var rank: [Rank]?
    var has_subtitle: Bool
    var create_date: String
    var vas: [VA]
    var tags: [Tag]
    var original_workno: String?
    var other_language_editions_in_db: [LanguageEditionInDB]
    var translation_info: TranslationInfo
    var work_attributes: String
    var age_category_string: String
    var duration: Int
    var source_type: String
    var source_id: String
    var source_url: String
    var userRating: Int?
    var samCoverUrl: String
    var thumbnailCoverUrl: String
    var mainCoverUrl: String
    
    var artistNames: String {
        vas.map(\.name).joined(separator: "/")
    }
    
    var previewView: some View {
        _WorkPreviewView(work: self)
    }
    var contextActions: some View {
        _WorkContextActions(work: self)
    }
    
    static func ==(lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
    
    struct Rank: Codable {
        var term: String
        var category: String
        var rank: Int
        var rank_date: String
    }
    struct VA: Identifiable, Hashable, Codable {
        var id: UUID
        var name: String
    }
    struct Tag: Identifiable, Hashable, Codable {
        var id: Int
        var name: String
        var upvote: Int?
        var downvote: Int?
        var voteRank: Int?
        var voteStatus: Int?
    }
    struct LanguageEditionInDB: Identifiable, Codable {
        var id: Int
        var lang: String
        var title: String
        var source_id: String
        var is_original: Bool
        var source_type: String
    }
    struct TranslationInfo: Codable {
        var lang: String?
        var is_child: Bool
        var is_parent: Bool
        var is_original: Bool
        var is_volunteer: Bool
        var child_worknos: [String]
        var parent_workno: String?
        var original_workno: String?
        var is_translation_agree: Bool
        var is_translation_bonus_child: Bool
    }
}

struct TrackStructure: Codable {
    var type: FileType
    var hash: String?
    var title: String
    var workTitle: String?
    var mediaStreamUrl: String?
    var mediaDownloadUrl: String?
    var duration: Double?
    var size: UInt64?
    var children: [TrackStructure]?
    
    enum FileType: String, Codable, StableHashable {
        case folder
        case audio
        case text
        case image
        case other
    }
}
extension TrackStructure: StableHashable {
    func stableHash(into hasher: inout StableHasher) {
        hasher.combine(type)
        hasher.combine(hash)
        hasher.combine(title)
        hasher.combine(workTitle)
        hasher.combine(duration)
        hasher.combine(size ?? 0)
        hasher.combine(children)
    }
}
extension TrackStructure: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(stableHashValue)
    }
}
extension TrackStructure: Identifiable {
    var id: Int { stableHashValue }
}
extension Array<TrackStructure> {
    var flattened: [TrackStructure] {
        var result: [TrackStructure] = []
        for track in self {
            result.append(track)
            if let children = track.children {
                result.append(contentsOf: children.flattened)
            }
        }
        return result
    }
    
    func folderContents(containing track: TrackStructure) -> [TrackStructure]? {
        if contains(track) {
            return self
        }
        for folder in self where folder.type == .folder {
            if let contents = folder.children?.folderContents(containing: track) {
                return contents
            }
        }
        return nil
    }
}

struct NowPlayingInfo: Codable {
    var sourceWork: Work
    var sourceTracks: [TrackStructure]
    var currentTrack: TrackStructure
    var playURL: String
    var playFileName: String
    var lyrics: [ClosedRange<Double>: String]?
    var preventAutoPlaying: Bool = false
}
extension NowPlayingInfo {
    static var persistent: Self? {
        let decoder = PropertyListDecoder()
        if let _data = try? Data(contentsOf: URL(
            filePath: NSHomeDirectory() + "/Documents/LatestNowPlaying.plist"
        )), var latestNowPlaying = try? decoder.decode(Self.self, from: _data) {
            latestNowPlaying.preventAutoPlaying = true
            return latestNowPlaying
        } else {
            return nil
        }
    }
    
    func makePersistent() {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(self) {
            try? data.write(to: URL(
                filePath: NSHomeDirectory() + "/Documents/LatestNowPlaying.plist"
            ))
        }
    }
}

struct SearchToken: Identifiable, Hashable, Codable {
    let kind: Kind
    let value: String
    
    init(_ kind: Kind, _ value: String) {
        self.kind = kind
        self.value = value
    }
    
    init?(prompt: String) {
        guard prompt.first == "$", prompt.last == "$" else { return nil }
        let parts = prompt.dropFirst().dropLast().split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let kind = Kind.allCases.first(where: { $0.prefix == parts[0] }) else { return nil }
        self.init(kind, String(parts[1]))
    }
    
    // Preserve the associated-value enum format used by saved searches.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Kind.self)
        guard container.allKeys.count == 1, let kind = container.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid search token"))
        }
        self.init(kind, try container.decode(Payload.self, forKey: kind)._0)
    }
    
    var id: Self { self }
    
    var searchPrompt: String {
        "$\(kind.prefix):\(value)$ "
    }
    
    var representingSymbol: String {
        switch kind {
        case .tag: "tag"
        case .circle: "person.3"
        case .va: "person"
        case .duration: "clock"
        case .rate: "star.leadinghalf.filled"
        case .price: "dollarsign"
        case .sell: "checkmark.rectangle.stack"
        case .age: "figure.and.child.holdinghands"
        case .lang: "globe"
        case .antiTag: "tag.slash"
        case .antiDuration: "clock.badge.questionmark"
        case .antiCircle: "person.2.slash"
        case .antiVA: "person.slash"
        case .antiAge: "figure.child.and.lock"
        case .antiLang: "globe.badge.chevron.backward"
        }
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Kind.self)
        try container.encode(Payload(_0: value), forKey: kind)
    }
    
    enum Kind: String, CodingKey, CaseIterable {
        case tag, circle, va, duration, rate, price, sell, age, lang
        case antiTag, antiDuration, antiCircle, antiVA, antiAge, antiLang
        
        var prefix: String {
            switch self {
            case .antiTag: "-tag"
            case .antiDuration: "-duration"
            case .antiCircle: "-circle"
            case .antiVA: "-va"
            case .antiAge: "-age"
            case .antiLang: "-lang"
            default: rawValue
            }
        }
    }
    
    private struct Payload: Codable {
        let _0: String
    }
}

struct RecentSearchItem: Identifiable, Hashable, Equatable, Codable {
    var id: UUID = UUID()
    var tokens: [SearchToken]
    var text: String
    
    static func ==(lhs: Self, rhs: Self) -> Bool {
        lhs.tokens == rhs.tokens && lhs.text == rhs.text
    }
}

struct DownloadWorkBundleInfo: Codable {
    var bundleVersion: Int = 2
    var work: Work
    var allTracks: [TrackStructure]
    var availableTracks: [Int: TrackStructure]
    var dateCreated: Date
    var dateModified: Date
}

enum AudioType: String, CaseIterable, Hashable, Codable {
    case mp3
    case flac
    case wav
    case opus
    case m4a
    case aac
}
