import Foundation

// What the media editor edits, and how it is saved: the Elm app's `Shared.MediaViewerPanel` editor (`EditState`, `metadataWithEdits`,
// `fieldErrors`) and Android's `MediaEdit.kt`. Keep the three in step: same fields, same order, same rules.

/// One credit or tag of a media item that can be typed in the editor, in the order the editor lists them.
enum MediaCreditField: String, CaseIterable, Identifiable, Sendable {
    case artist, album, composer, director, producer, starring, cast, crew, narrator, publisher
    case startBpm, endBpm, minBpm, maxBpm, startKey, endKey

    var id: String { rawValue }

    var label: String {
        switch self {
        case .artist: return "Artist"
        case .album: return "Album"
        case .composer: return "Composer"
        case .director: return "Director"
        case .producer: return "Producer"
        case .starring: return "Starring"
        case .cast: return "Cast"
        case .crew: return "Crew"
        case .narrator: return "Narrator"
        case .publisher: return "Publisher"
        case .startBpm: return "Start BPM"
        case .endBpm: return "End BPM"
        case .minBpm: return "Min BPM"
        case .maxBpm: return "Max BPM"
        case .startKey: return "Start Key"
        case .endKey: return "End Key"
        }
    }

    enum Style: Sendable { case text, bpm, key }

    var style: Style {
        switch self {
        case .startBpm, .endBpm, .minBpm, .maxBpm: return .bpm
        case .startKey, .endKey: return .key
        default: return .text
        }
    }

    /// Tempo and key are only offered for audio.
    var audioOnly: Bool { style != .text }

    var placeholder: String {
        switch style {
        case .text: return label
        case .bpm: return "BPM"
        case .key: return "e.g. F♯m"
        }
    }

    static func offered(for kind: MediaKind) -> [MediaCreditField] { allCases.filter { kind == .audio || !$0.audioOnly } }

    /// The field's text in `metadata` ("" when it isn't set).
    func text(in metadata: Rellm_MediaMetadata) -> String {
        func bpm(_ has: Bool, _ value: Float) -> String { has ? MediaDraft.formatBpm(value) : "" }
        switch self {
        case .artist: return metadata.artist
        case .album: return metadata.album
        case .composer: return metadata.composer
        case .director: return metadata.director
        case .producer: return metadata.producer
        case .starring: return metadata.starring
        case .cast: return metadata.cast
        case .crew: return metadata.crew
        case .narrator: return metadata.narrator
        case .publisher: return metadata.publisher
        case .startBpm: return bpm(metadata.hasStartBpm, metadata.startBpm)
        case .endBpm: return bpm(metadata.hasEndBpm, metadata.endBpm)
        case .minBpm: return bpm(metadata.hasMinBpm, metadata.minBpm)
        case .maxBpm: return bpm(metadata.hasMaxBpm, metadata.maxBpm)
        case .startKey: return metadata.startKey
        case .endKey: return metadata.endKey
        }
    }

    /// Writes the field's text into `metadata`; blank clears it.
    func write(_ text: String, to metadata: inout Rellm_MediaMetadata) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bpm = style == .bpm ? MediaDraft.parseBpm(value) : nil
        switch self {
        case .artist: if value.isEmpty { metadata.clearArtist() } else { metadata.artist = value }
        case .album: if value.isEmpty { metadata.clearAlbum() } else { metadata.album = value }
        case .composer: if value.isEmpty { metadata.clearComposer() } else { metadata.composer = value }
        case .director: if value.isEmpty { metadata.clearDirector() } else { metadata.director = value }
        case .producer: if value.isEmpty { metadata.clearProducer() } else { metadata.producer = value }
        case .starring: if value.isEmpty { metadata.clearStarring() } else { metadata.starring = value }
        case .cast: if value.isEmpty { metadata.clearCast() } else { metadata.cast = value }
        case .crew: if value.isEmpty { metadata.clearCrew() } else { metadata.crew = value }
        case .narrator: if value.isEmpty { metadata.clearNarrator() } else { metadata.narrator = value }
        case .publisher: if value.isEmpty { metadata.clearPublisher() } else { metadata.publisher = value }
        case .startBpm: if let bpm { metadata.startBpm = bpm } else { metadata.clearStartBpm() }
        case .endBpm: if let bpm { metadata.endBpm = bpm } else { metadata.clearEndBpm() }
        case .minBpm: if let bpm { metadata.minBpm = bpm } else { metadata.clearMinBpm() }
        case .maxBpm: if let bpm { metadata.maxBpm = bpm } else { metadata.clearMaxBpm() }
        case .startKey: if value.isEmpty { metadata.clearStartKey() } else { metadata.startKey = value }
        case .endKey: if value.isEmpty { metadata.clearEndKey() } else { metadata.endKey = value }
        }
    }
}

/// Who a media item can be shown to. (Media can't be `DIRECT`, and only media can be `LICENSED`, so this isn't `VisibilityChoice`.)
enum MediaVisibility: String, CaseIterable, Identifiable, Sendable {
    case privateOnly, limited, serverPublic, globalPublic, licensed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .privateOnly: return "Private"
        case .limited: return "Limited (followers)"
        case .serverPublic: return "Server Public"
        case .globalPublic: return "Global Public"
        case .licensed: return "Licensed"
        }
    }

    var summary: String {
        switch self {
        case .privateOnly: return "Only you."
        case .limited: return "You and your followers."
        case .serverPublic: return "Anyone signed in to this server."
        case .globalPublic: return "Anyone, including people who aren't signed in."
        case .licensed: return "Full quality only for people with a license; everyone else gets the preview."
        }
    }

    var proto: Rellm_Visibility {
        switch self {
        case .privateOnly: return .private
        case .limited: return .limited
        case .serverPublic: return .serverPublic
        case .globalPublic: return .globalPublic
        case .licensed: return .licensed
        }
    }

    init?(_ proto: Rellm_Visibility) {
        guard let match = Self.allCases.first(where: { $0.proto == proto }) else { return nil }
        self = match
    }
}

/// One copy of a file the server keeps (the original, or one the conversion job made).
struct StoredVersion: Equatable, Identifiable, Sendable {
    var conversion: Rellm_MediaConversion
    var bytes: UInt64

    var id: Int { conversion.rawValue }

    var label: String {
        switch conversion {
        case .original: return "Original"
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .videoPreviewThumbnailSmall: return "Video Preview (Small)"
        case .videoPreviewThumbnailMedium: return "Video Preview (Medium)"
        case .videoPreviewThumbnailLarge: return "Video Preview (Large)"
        case .audioPreviewThumbnailSmall: return "Audio Waveform (Small)"
        case .audioPreviewThumbnailMedium: return "Audio Waveform (Medium)"
        case .audioPreviewThumbnailLarge: return "Audio Waveform (Large)"
        case .audioCoverArtSmall: return "Cover Art (Small)"
        case .audioCoverArtMedium: return "Cover Art (Medium)"
        case .audioCoverArtLarge: return "Cover Art (Large)"
        case .unlicensedPreviewMedium: return "Unlicensed Preview (Medium)"
        default: return "Unknown"
        }
    }

    /// `media`'s stored copies, largest first.
    static func all(of media: Rellm_Media) -> [StoredVersion] {
        media.sizes.enumerated()
            .map { ($0.offset, StoredVersion(conversion: $0.element.conversion, bytes: $0.element.sizeBytes)) }
            .sorted { $0.1.bytes != $1.1.bytes ? $0.1.bytes > $1.1.bytes : $0.0 < $1.0 }
            .map(\.1)
    }

    static func totalBytes(_ versions: [StoredVersion]) -> UInt64 {
        versions.reduce(0) { let (sum, overflow) = $0.addingReportingOverflow($1.bytes); return overflow ? .max : sum }
    }

    /// Each version's share of the size bar (they add up to 1; an empty copy still counts one byte, so it isn't nothing).
    static func shares(_ versions: [StoredVersion]) -> [Double] {
        let weights = versions.map { Double(max($0.bytes, 1)) }
        let total = weights.reduce(0, +)
        return total > 0 ? weights.map { $0 / total } : []
    }
}

/// A media item being edited.
struct MediaDraft: Equatable, Sendable {
    /// The item as the server last described it. `UpdateMedia` replaces *all* of the metadata, so what the editor doesn't show is sent
    /// back from here.
    private(set) var base: Rellm_Media
    let kind: MediaKind
    var name: String
    var description: String
    /// Nil when the server says something the editor doesn't offer: it is left as it is.
    var visibility: MediaVisibility?
    private var credits: [MediaCreditField: String] = [:]
    /// The one credit shown although it has no text: just added, or just emptied.
    private(set) var openBlank: MediaCreditField?
    /// Milliseconds into the file; nil is "the server decides" (the `shown...` functions say what that comes to).
    var videoPreviewTime: UInt64?
    private(set) var previewStart: UInt64?
    private(set) var previewEnd: UInt64?
    var coverArtMediaId: String?

    init(_ media: Rellm_Media) {
        base = media
        kind = MediaKind(contentType: (media.sizes.first { $0.conversion == .original } ?? media.sizes.first)?.contentType ?? "")
        name = media.name
        description = media.description_p
        visibility = MediaVisibility(media.visibility)
        let metadata = media.metadata
        for field in MediaCreditField.allCases {
            let text = field.text(in: metadata)
            if !Self.isBlank(text) { credits[field] = text }
        }
        videoPreviewTime = metadata.hasVideoPreviewTimeMs ? metadata.videoPreviewTimeMs : nil
        previewStart = metadata.hasUnlicensedPreviewStartMs ? metadata.unlicensedPreviewStartMs : nil
        previewEnd = metadata.hasUnlicensedPreviewEndMs ? metadata.unlicensedPreviewEndMs : nil
        coverArtMediaId = metadata.hasCoverArtMediaID && !metadata.coverArtMediaID.isEmpty ? metadata.coverArtMediaID : nil
    }

    var isVideo: Bool { kind == .video }
    var isAudio: Bool { kind == .audio }
    var isAudioOrVideo: Bool { isAudio || isVideo }

    var versions: [StoredVersion] { StoredVersion.all(of: base) }

    /// Takes in what the server says after a stored copy was deleted, keeping what has been typed.
    mutating func rebase(_ media: Rellm_Media) { base = media }

    // MARK: Credits

    func text(_ field: MediaCreditField) -> String { credits[field] ?? "" }

    /// Emptying a field keeps it on screen (as the open blank one); there is only ever one of those.
    mutating func set(_ field: MediaCreditField, _ text: String) {
        credits[field] = text
        if Self.isBlank(text) { openBlank = field }
    }

    /// Shows a blank field to type into, in place of one that was opened and left blank.
    mutating func open(_ field: MediaCreditField) { openBlank = field }

    var shownFields: [MediaCreditField] {
        MediaCreditField.offered(for: kind).filter { !Self.isBlank(text($0)) || openBlank == $0 }
    }

    var addableFields: [MediaCreditField] {
        MediaCreditField.offered(for: kind).filter { Self.isBlank(text($0)) && openBlank != $0 }
    }

    // MARK: Preview times

    func shownVideoPreviewTime(duration: UInt64) -> UInt64 { min(videoPreviewTime ?? min(1000, duration / 2), duration) }
    func shownPreviewStart(duration: UInt64) -> UInt64 { min(previewStart ?? 0, duration) }
    func shownPreviewEnd(duration: UInt64) -> UInt64 { min(previewEnd ?? shownPreviewStart(duration: duration) + 30_000, duration) }

    /// Moving the start up to (or past) a chosen end pushes the end a second on.
    mutating func setPreviewStart(_ value: UInt64, duration: UInt64) {
        let start = min(value, duration > Self.step ? duration - Self.step : 0)
        previewStart = start
        if let end = previewEnd, start >= end { previewEnd = min(duration, start + 1000) }
    }

    /// Moving the end down to (or past) a chosen start pulls the start a second back.
    mutating func setPreviewEnd(_ value: UInt64, duration: UInt64) {
        let end = min(max(value, Self.step), duration)
        previewEnd = end
        if let start = previewStart, end <= start { previewStart = end > 1000 ? end - 1000 : 0 }
    }

    /// The preview goes back to what the server picks.
    mutating func clearPreviewRange() { previewStart = nil; previewEnd = nil }

    /// What a slider moves by, in milliseconds.
    static let step: UInt64 = 100

    /// "0:01.5"
    static func formatTime(_ milliseconds: UInt64) -> String {
        let tenths = milliseconds / 100
        let seconds = tenths / 10 % 60
        return "\(tenths / 600):\(seconds < 10 ? "0" : "")\(seconds).\(tenths % 10)"
    }

    // MARK: Validation (the server refuses the same things)

    var fieldErrors: [MediaCreditField: String] {
        guard isAudio else { return [:] }
        var errors: [MediaCreditField: String] = [:]
        for field in MediaCreditField.allCases {
            let value = text(field).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            switch field.style {
            case .text: break
            case .bpm: if Self.parseBpm(value) == nil { errors[field] = "Enter a number above 0, up to 999" }
            case .key:
                if !Self.isValidKey(value) {
                    errors[field] = "A letter A–G, then ♯ or ♭ (or # or b) if needed, then m for minor or M for major (or nothing): F♯m, Bb, C"
                }
            }
        }
        if let low = Self.parseBpm(text(.minBpm)), let high = Self.parseBpm(text(.maxBpm)), low > high {
            errors[.minBpm] = "Min BPM can't be above Max BPM"
        }
        return errors
    }

    /// A tempo: above 0, up to 999. (A decimal comma, which is what some keyboards have, reads as a point.)
    static func parseBpm(_ text: String) -> Float? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !value.isEmpty, value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let number = Double(value),
              number > 0, number <= 999 else { return nil }
        return Float(number)
    }

    /// "127.5", "120": at most three places, no trailing zeros.
    static func formatBpm(_ value: Float) -> String {
        let rounded = (Double(value) * 1000).rounded() / 1000
        return rounded == rounded.rounded() && abs(rounded) < 1e9 ? String(Int(rounded)) : String(rounded)
    }

    static func isValidKey(_ text: String) -> Bool {
        var rest = Array(text.unicodeScalars)[...]
        guard let letter = rest.popFirst(), ("A"..."G").contains(letter) else { return false }
        if let accidental = rest.first, "#b♯♭＃﹟".unicodeScalars.contains(accidental) {
            rest.removeFirst()
            if rest.first == "\u{FE0F}" { rest.removeFirst() }
        }
        if let mode = rest.first, "mM-".unicodeScalars.contains(mode) { rest.removeFirst() }
        return rest.isEmpty
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    // MARK: Saving

    /// The `UpdateMedia` request: everything the editor changed over what it doesn't show.
    var request: Rellm_Media {
        var request = Rellm_Media()
        request.id = base.id
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { request.name = title }
        if !Self.isBlank(description) { request.description_p = description }
        // (Unset is "leave it".)
        if let visibility { request.visibility = visibility.proto }
        var metadata = base.metadata
        for field in MediaCreditField.offered(for: kind) { field.write(text(field), to: &metadata) }
        if isVideo {
            if let videoPreviewTime { metadata.videoPreviewTimeMs = videoPreviewTime } else { metadata.clearVideoPreviewTimeMs() }
        }
        // (The server refuses preview bounds on anything that isn't audio or video.)
        if isAudioOrVideo, let previewStart { metadata.unlicensedPreviewStartMs = previewStart } else { metadata.clearUnlicensedPreviewStartMs() }
        if isAudioOrVideo, let previewEnd { metadata.unlicensedPreviewEndMs = previewEnd } else { metadata.clearUnlicensedPreviewEndMs() }
        if isAudioOrVideo {
            if let coverArtMediaId { metadata.coverArtMediaID = coverArtMediaId } else { metadata.clearCoverArtMediaID() }
        }
        request.metadata = metadata
        return request
    }

    /// Whether saving would change anything (leaving the editor then asks first).
    var hasChanges: Bool { request != MediaDraft(base).request }

    /// What the server's refusals mean, in words.
    static func message(forCode code: String?) -> String? {
        switch code {
        case "invalid_start_bpm", "invalid_end_bpm", "invalid_min_bpm", "invalid_max_bpm": return "A BPM must be a number above 0, up to 999."
        case "min_bpm_exceeds_max_bpm": return "Min BPM can't be above Max BPM."
        case "invalid_start_key", "invalid_end_key": return "That isn't a musical key the server knows. Try F♯m, Bb or C."
        case "cover_art_not_found": return "That cover art isn't on the server any more. Choose another image."
        case "cover_art_must_be_image": return "Cover art must be an image."
        case "unlicensed_preview_requires_audio_or_video": return "Only audio and video can have an unlicensed preview."
        case "unlicensed_preview_end_must_be_after_start": return "The unlicensed preview must end after it starts."
        case "invalid_visibility": return "Media can't have that visibility."
        case "would_leave_media_with_no_sizes": return "This is the only copy left. Delete the whole item instead."
        case "media_not_found": return "This item isn't on the server any more."
        default: return nil
        }
    }
}
