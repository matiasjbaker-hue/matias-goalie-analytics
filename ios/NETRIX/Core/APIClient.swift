import Foundation

/// The website's serverless endpoints (`api/` in the repo). Each takes the caller's
/// Supabase access token in the JSON body and checks it server-side.
enum APIClient {
    struct StartUpload: Decodable {
        struct PartURL: Decodable { let partNumber: Int; let url: URL }
        let key: String
        let uploadId: String
        let partSize: Int
        let partUrls: [PartURL]
    }

    struct Part: Codable, Hashable { let PartNumber: Int; let ETag: String }

    static func startUpload(fileName: String, size: Int64, contentType: String, ownerId: String?) async throws -> StartUpload {
        var body: [String: AnyEncodable] = [
            "fileName": AnyEncodable(fileName),
            "fileSizeBytes": AnyEncodable(size),
            "contentType": AnyEncodable(contentType),
        ]
        if let ownerId { body["ownerId"] = AnyEncodable(ownerId) }
        return try await post("api/video/r2-start-upload", body)
    }

    /// Fresh part links for an upload already under way (the originals last 24 hours).
    static func resignParts(key: String, uploadId: String, partNumbers: [Int]) async throws -> [Int: URL] {
        struct Res: Decodable { let partUrls: [StartUpload.PartURL] }
        struct Resume: Encodable { let key: String; let uploadId: String; let partNumbers: [Int] }
        let res: Res = try await post("api/video/r2-start-upload",
                                      ["resume": AnyEncodable(Resume(key: key, uploadId: uploadId, partNumbers: partNumbers))])
        return Dictionary(uniqueKeysWithValues: res.partUrls.map { ($0.partNumber, $0.url) })
    }

    static func completeUpload(key: String, uploadId: String, parts: [Part], expectedSize: Int64) async throws {
        struct Done: Decodable { let key: String? }
        let _: Done = try await post("api/video/r2-complete-upload", [
            "key": AnyEncodable(key),
            "uploadId": AnyEncodable(uploadId),
            "parts": AnyEncodable(parts),
            "expectedSize": AnyEncodable(expectedSize),
        ])
    }

    static func abortUpload(key: String, uploadId: String) async {
        struct Done: Decodable { let aborted: Bool? }
        let _: Done? = try? await post("api/video/r2-complete-upload", [
            "key": AnyEncodable(key), "uploadId": AnyEncodable(uploadId), "abort": AnyEncodable(true),
        ])
    }

    /// Emails the link to the analysts and saves it. Returns the saved row's id (nil if only the email went out).
    static func sendFilmLink(_ link: FilmLink, note: String?, game: String) async throws -> String? {
        struct Done: Decodable { let id: FlexID? }
        var body: [String: AnyEncodable] = ["url": AnyEncodable(link.url), "game": AnyEncodable(game),
                                            "opponent": AnyEncodable(link.opponent), "date": AnyEncodable(link.date)]
        if let note, !note.isEmpty { body["note"] = AnyEncodable(note) }
        if let jersey = link.jersey, !jersey.isEmpty { body["jerseyColor"] = AnyEncodable(jersey) }
        if let goalie = link.goalieName, !goalie.isEmpty { body["goalie"] = AnyEncodable(goalie) }
        let done: Done = try await post("api/admin/film-link", body)
        return done.id?.value
    }

    /// Fixes the opponent and date of a link already sent (own links only; the analysts get an email).
    static func updateFilmLink(id: String, opponent: String, date: String) async throws {
        struct Done: Decodable { let updated: Bool? }
        let _: Done = try await post("api/admin/film-link", ["updateId": AnyEncodable(id), "opponent": AnyEncodable(opponent), "date": AnyEncodable(date)])
    }

    /// Scout report data (api/scout): "get" for what's unlocked, "stats" for one season's verified numbers.
    static func scout<T: Decodable>(action: String, season: String = "") async throws -> T {
        try await post("api/scout", ["action": AnyEncodable(action), "season": AnyEncodable(season)], bearer: true)
    }

    /// A signed link (30 minutes) to stream a game film or clip the caller can see.
    static func watchURL(gameVideoId: String) async throws -> URL {
        struct Res: Decodable { let url: URL? }
        func ask() async throws -> URL {
            let res: Res = try await post("api/video/get-watch-url", ["gameVideoId": AnyEncodable(gameVideoId)])
            guard let url = res.url else { throw AppError(message: "This film isn't available to watch yet.") }
            return url
        }
        do {
            return try await ask()
        } catch let e as AppError where e.status == 401 {
            // The server didn't accept the sign-in: renew it and ask once more.
            try await SupabaseClient.shared.refresh()
            return try await ask()
        } catch let e as AppError where e == .network || (e.status ?? 0) >= 500 {
            try? await Task.sleep(for: .seconds(1))
            return try await ask()
        }
    }

    /// Any non-admin user may delete their own account (see api/_lib/admin-delete-account.js).
    static func deleteAccount(userId: String) async throws {
        struct Done: Decodable { let ok: Bool? }
        let _: Done = try await post("api/admin/delete-account", ["targetId": AnyEncodable(userId)])
    }

    // MARK: Transport

    /// Admin endpoints (api/admin/:action); the server checks the admin role on every call.
    static func adminPost<T: Decodable>(_ path: String, _ fields: [String: AnyEncodable]) async throws -> T {
        try await post(path, fields)
    }

    private static func post<T: Decodable>(_ path: String, _ fields: [String: AnyEncodable], bearer: Bool = false) async throws -> T {
        let session = try await SupabaseClient.shared.validSession()
        var body = fields
        if !bearer { body["accessToken"] = AnyEncodable(session.accessToken) }
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if bearer { request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw AppError.network }
        guard let http = response as? HTTPURLResponse else { throw AppError.network }
        guard (200..<300).contains(http.statusCode) else {
            throw AppError(message: SupabaseClient.readableError(data, status: http.statusCode), status: http.statusCode)
        }
        if data.isEmpty, let empty = try? JSONDecoder().decode(T.self, from: Data("{}".utf8)) { return empty }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            if let empty = try? JSONDecoder().decode(T.self, from: Data("{}".utf8)) { return empty }
            throw AppError(message: "Unexpected reply from the server.")
        }
    }
}

/// Type-erased Encodable for small heterogeneous JSON bodies.
struct AnyEncodable: Encodable {
    private let encodeFn: (Encoder) throws -> Void
    init<T: Encodable>(_ value: T) { encodeFn = value.encode }
    func encode(to encoder: Encoder) throws { try encodeFn(encoder) }
}
