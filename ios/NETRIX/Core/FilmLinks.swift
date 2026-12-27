import Foundation

/// A link to game film the signed-in person sent (website: film_links, "Your uploads").
/// It shows as a pending game until the film is added, and its opponent and date can be fixed.
struct FilmLink: Codable, Hashable {
    /// Row id on the server; nil when the server emailed the link but couldn't save it.
    var serverId: String?
    /// Who sent it; only they can edit it.
    var ownerId: String? = nil
    /// Stable id on this device for links the server didn't save.
    var localId: String = UUID().uuidString
    var url: String
    var opponent: String
    var date: String
    var jersey: String?
    var goalieName: String?
    var teamGoals: Int?
    var opponentGoals: Int?
    var createdAt: Date

    var requestId: String { "link-" + (serverId ?? localId) }
}

/// One row of the film_links table.
struct FilmLinkRow: Decodable {
    let link: FilmLink?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        var opponent = c.flexString(AnyKey("opponent")) ?? "", date = c.flexString(AnyKey("game_date")) ?? ""
        // Links sent from version 1.0 only carry "2026-12-20 vs Hawks (Home), final 3-2".
        if opponent.isEmpty, let t = c.flexString(AnyKey("game_text")),
           let m = t.firstMatch(of: /^(\d{4}-\d{2}-\d{2}) vs (.+?) \((?:Home|Away|Neutral)\)/) {
            date = String(m.1); opponent = String(m.2)
        }
        guard let id = c.flexString(AnyKey("id")), !opponent.isEmpty else { link = nil; return }
        link = FilmLink(serverId: id, ownerId: c.flexString(AnyKey("user_id")), url: c.flexString(AnyKey("url")) ?? "", opponent: opponent, date: date,
                        jersey: c.flexString(AnyKey("jersey")), goalieName: c.flexString(AnyKey("goalie_name")),
                        createdAt: DateParse.parse(c.flexString(AnyKey("created_at"))) ?? Date())
    }
}

enum FilmLinks {
    /// A link nobody matched to a game stops showing as pending after this long.
    private static let maxAge: TimeInterval = 60 * 86400

    // MARK: Pasted text

    /// The film URL in whatever was pasted: "drive.google.com/…" without https, or a link inside a message.
    static func cleanURL(_ pasted: String) -> String? {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for m in detector.matches(in: text, range: range) {
            guard let url = m.url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host, host.contains("."), let r = Range(m.range, in: text) else { continue }
            let typed = String(text[r]).lowercased()
            var s = url.absoluteString
            if !typed.hasPrefix("http"), s.lowercased().hasPrefix("http://") { s = "https://" + s.dropFirst(7) }
            return s
        }
        return nil
    }

    // MARK: On this device (so a sent link shows at once, and even if the server couldn't save it)

    private static func key(_ user: String) -> String { "filmLinks.\(user)" }
    private static func saved(_ user: String) -> [FilmLink] {
        UserDefaults.standard.data(forKey: key(user)).flatMap { try? JSONDecoder().decode([FilmLink].self, from: $0) } ?? []
    }
    private static func write(_ links: [FilmLink], _ user: String) {
        let fresh = links.filter { $0.createdAt > Date().addingTimeInterval(-maxAge) }
        if let d = try? JSONEncoder().encode(fresh) { UserDefaults.standard.set(d, forKey: key(user)) }
    }
    /// Adds the link, or replaces the copy of the same one.
    private static func remember(_ link: FilmLink, _ user: String) {
        write([link] + saved(user).filter { $0.localId != link.localId && (link.serverId == nil || $0.serverId != link.serverId) }, user)
    }

    // MARK: Sending and editing

    static func send(_ link: FilmLink, note: String?, game: String) async throws {
        guard let user = await SupabaseClient.shared.session?.user.id else { throw AppError.signedOut }
        var sent = link
        sent.ownerId = user
        sent.serverId = try await APIClient.sendFilmLink(link, note: note, game: game)
        remember(sent, user)
    }

    /// Fixes the opponent and date. A link the server never saved is sent again with the right details.
    static func update(_ link: FilmLink, opponent: String, date: String) async throws {
        guard let user = await SupabaseClient.shared.session?.user.id else { throw AppError.signedOut }
        var new = link
        new.opponent = opponent; new.date = date
        if let id = link.serverId {
            try await APIClient.updateFilmLink(id: id, opponent: opponent, date: date)
        } else {
            new.serverId = try await APIClient.sendFilmLink(new, note: "Corrected game details for a link already sent. Was: \(link.date) vs \(link.opponent).",
                                                            game: "\(date) vs \(opponent)")
        }
        remember(new, user)
    }

    // MARK: Pending games

    /// Links still waiting for film to be added, for the goalie on screen.
    static func pending(goalieId: String, goalieName: String?, games: [Game], films: [GameVideo]) async -> [FilmLink] {
        guard let user = await SupabaseClient.shared.session?.user.id else { return [] }
        let local = saved(user)
        var links = local
        if let rows: [FilmLinkRow] = try? await SupabaseClient.shared.select(
            "film_links", query: "or=(user_id.eq.\(goalieId),user_id.eq.\(user))&select=*&order=created_at.desc&limit=200") {
            let server = rows.compactMap(\.link)
            links = server + local.filter { l in l.serverId == nil && !server.contains { $0.url == l.url } }
        }
        let name = ShotRules.norm(goalieName)
        links = links.filter { l in
            guard l.createdAt > Date().addingTimeInterval(-maxAge) else { return false }
            // A coach's links name the goalie they're for; a goalie's own don't.
            let forName = ShotRules.norm(l.goalieName)
            return forName.isEmpty ? l.ownerId == goalieId : forName == name
        }
        return unmatched(links, games: games, films: films)
    }

    /// Drops links whose game is already in the app: same opponent within 3 days, or film for a game
    /// on the same day that was added after the link was sent.
    static func unmatched(_ links: [FilmLink], games: [Game], films: [GameVideo]) -> [FilmLink] {
        let known = games.map { ($0.opponentName, $0.date) } + films.map { ($0.requested?.opponent ?? "", DateParse.parse($0.requested?.date)) }
        let gameDay = Dictionary(games.map { ($0.id.value, $0.dateString.map { String($0.prefix(10)) } ?? "") }, uniquingKeysWith: { a, _ in a })
        var used = Set<String>()
        return links.sorted { $0.createdAt < $1.createdAt }.filter { l in
            let opp = ShotRules.norm(l.opponent), day = DateParse.parse(l.date)
            let same = known.contains { o, d in
                guard ShotRules.norm(o) == opp, let d, let day else { return false }
                return abs(d.timeIntervalSince(day)) < 3.5 * 86400
            }
            if same { return false }
            if let film = films.first(where: { f in
                !used.contains(f.id.value) && (f.createdAt ?? .distantPast) > l.createdAt
                    && (f.gameId.flatMap { gameDay[$0] } ?? f.requested?.date) == l.date
            }) { used.insert(film.id.value); return false }
            return true
        }
    }
}
