import Foundation
import Observation

/// Synced lyrics from LRCLIB (lrclib.net, free, no key), looked up by song, artist, album and length.
/// A song with no synced lyrics there simply has none, and the player shows its normal controls.
@Observable
final class Lyrics {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    struct Line: Equatable { let time: Double; let text: String }
    /// Lines for the current song, in time order; empty when there are none.
    private(set) var lines: [Line] = []
    @ObservationIgnored private var key: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    private let live: Bool

    init(live: Bool) { self.live = live }

    /// Called with every music report; looks up only when the song changes.
    func song(title: String?, artist: String?, album: String?, duration: Double?) {
        let k = [title, artist].compactMap { $0 }.joined(separator: "\u{1}")
        guard k != key else { return }
        key = k
        lines = []
        task?.cancel()
        guard live, let title, !title.isEmpty, let artist, !artist.isEmpty,
              let url = Self.url(title: title, artist: artist, album: album, duration: duration) else { return }
        let loose = album == nil && duration == nil ? nil : Self.url(title: title, artist: artist, album: nil, duration: nil)
        task = Task { [weak self] in
            var found: [Line] = []
            for u in [url, loose].compactMap({ $0 }) where found.isEmpty && !Task.isCancelled {
                if let (data, answer) = try? await URLSession.shared.data(from: u), (answer as? HTTPURLResponse)?.statusCode == 200 {
                    found = Self.parse(json: data)
                }
            }
            guard !Task.isCancelled else { return }
            let lines = found
            await MainActor.run { if self?.key == k { self?.lines = lines } }
        }
    }

    static func url(title: String, artist: String, album: String?, duration: Double?) -> URL? {
        var c = URLComponents(string: "https://lrclib.net/api/get")
        c?.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
            + (album.map { [URLQueryItem(name: "album_name", value: $0)] } ?? [])
            + (duration.map { [URLQueryItem(name: "duration", value: String(Int($0.rounded())))] } ?? [])
        return c?.url
    }

    static func parse(json: Data) -> [Line] {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let lrc = o["syncedLyrics"] as? String else { return [] }
        return parse(lrc: lrc)
    }

    /// "[01:23.45] words" lines; a line may carry several time tags. Empty lines are kept as pauses.
    static func parse(lrc: String) -> [Line] {
        var out: [Line] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw), times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close].split(separator: ":")
                if tag.count == 2, let m = Double(tag[0]), let s = Double(tag[1]) { times.append(m * 60 + s) }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            out += times.map { Line(time: $0, text: text) }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// The line being sung at `position`, or nil before the first one.
    static func current(_ lines: [Line], at position: Double) -> Int? {
        lines.lastIndex { $0.time <= position + 0.2 }   // light a line a moment early, as it is read before it is sung
    }
}
