#if os(macOS)
import Foundation
import Observation
import Security
import CryptoKit
import SingCore

public struct AntraDownloadItem: Codable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable {
        case waiting, downloading, imported, failed
    }

    public var id: String
    public var track: CatalogTrack
    public var state: State
    public var detail: String
    public var jobID: String?
    public var trackIndex: Int
    public var updatedAt: Date

    init(track: CatalogTrack) {
        id = track.id
        self.track = track
        state = .waiting
        detail = "Waiting for Antra"
        jobID = nil
        trackIndex = 0
        updatedAt = .now
    }
}

/// Host-only Antra client. The queue is persisted locally; credentials stay in the macOS Keychain.
@MainActor
@Observable
public final class AntraDownloadCoordinator {
    private static let baseURL = URL(string: "https://antra.hoshi.cfd")!
    private static let queueKey = "antra.downloadQueue.v1"
    private static let usernameKey = "antra.username"
    private static let enabledKey = "antra.autoDownloadEnabled"

    public private(set) var items: [AntraDownloadItem] = []
    public private(set) var passwordIsStored = false
    public var username: String {
        didSet { UserDefaults.standard.set(username, forKey: Self.usernameKey) }
    }
    public var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey); startWorkerIfReady() }
    }
    public private(set) var message: String?

    private let outputFolder: URL
    private let session: URLSession
    private var storedCookies: [HTTPCookie] = []
    private var worker: Task<Void, Never>?
    private var loggedIn = false
    var watchFolderProvider: (() -> URL?)?
    private var lastLoginResponseSummary = "login response not recorded"
    private var lastAuthMeCookieNamesSent: [String] = []
    var onDownloaded: ((URL) async -> Void)?

    public init(paths: SingPaths) {
        outputFolder = paths.root.appendingPathComponent("Antra Downloads", isDirectory: true)
        username = UserDefaults.standard.string(forKey: Self.usernameKey) ?? "yohann"
        enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration)
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let saved = try? JSONDecoder().decode([AntraDownloadItem].self, from: data) {
            items = saved
            for index in items.indices where items[index].state == .downloading {
                items[index].state = .waiting
                items[index].detail = items[index].jobID == nil ? "Waiting to resume" : "Resuming Antra job"
            }
        }
        Task { [weak self] in
            let hasPassword = await Task.detached(priority: .userInitiated) {
                AntraCredentialStore.passwordExists()
            }.value
            guard let self else { return }
            self.passwordIsStored = hasPassword
            if hasPassword { self.startWorkerIfReady() }
        }
    }

    public func saveCredentials(username: String, password: String) async throws {
        let cleaned = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !password.isEmpty else { throw AntraError(message: "Enter the Antra username and password.") }
        try await Task.detached(priority: .userInitiated) {
            try AntraCredentialStore.storePassword(password)
        }.value
        self.username = cleaned
        passwordIsStored = true
        message = "Antra credentials saved in the macOS Keychain."
        loggedIn = false
        startWorkerIfReady()
    }

    public func clearCredentials() async {
        await Task.detached(priority: .userInitiated) {
            AntraCredentialStore.deletePassword()
        }.value
        passwordIsStored = false
        message = "Antra password removed from the macOS Keychain."
        loggedIn = false
    }

    public func enqueue(_ track: CatalogTrack, retryImported: Bool = false) {
        guard enabled else { return }
        guard Self.providerURL(for: track) != nil else {
            message = "No Apple Music or Deezer link is available for \(track.title)."
            return
        }
        if let existing = items.firstIndex(where: { $0.id == track.id }) {
            guard items[existing].state == .failed || (retryImported && items[existing].state == .imported) else { return }
            items[existing].state = .waiting
            items[existing].detail = "Waiting to retry"
            items[existing].jobID = nil
            persist()
            startWorkerIfReady()
            return
        }
        items.append(AntraDownloadItem(track: track))
        trimHistory()
        persist()
        startWorkerIfReady()
    }

    public func retry(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].state == .failed else { return }
        items[index].state = .waiting
        items[index].detail = "Waiting to retry"
        items[index].jobID = nil
        persist()
        startWorkerIfReady()
    }

    public func start() {
        persist()
        startWorkerIfReady()
    }

    public func testConnection() async {
        message = "Checking the Antra session…"
        loggedIn = false
        do {
            try await ensureLogin()
            let count = matchingCookies(for: Self.baseURL.appending(path: "/api/auth/me")).count
            message = "Connected to Antra. The login session is valid (\(count) session cookie(s))."
        } catch {
            loggedIn = false
            message = "Antra login failed: \(error.localizedDescription)"
        }
    }

    private func startWorkerIfReady() {
        guard enabled, worker == nil, items.contains(where: { $0.state == .waiting }) else { return }
        guard passwordIsStored else {
            for index in items.indices where items[index].state == .waiting {
                items[index].detail = "Waiting for Antra password — add it in Settings"
            }
            persist()
            return
        }
        worker = Task { [weak self] in
            guard let self else { return }
            await self.runQueue()
        }
    }

    private func runQueue() async {
        while enabled, !Task.isCancelled,
              let index = items.firstIndex(where: { $0.state == .waiting }) {
            do {
                try await process(index: index)
            } catch {
                if items.indices.contains(index) {
                    items[index].state = .failed
                    items[index].detail = error.localizedDescription
                    items[index].updatedAt = .now
                    message = "\(items[index].track.title): \(error.localizedDescription)"
                    persist()
                }
            }
        }
        worker = nil
        if enabled, items.contains(where: { $0.state == .waiting }), passwordIsStored { startWorkerIfReady() }
    }

    private func process(index: Int) async throws {
        guard items.indices.contains(index), let sourceURL = Self.providerURL(for: items[index].track) else {
            throw AntraError(message: "This catalog result has no supported provider link.")
        }
        try await ensureLogin()

        var jobID = items[index].jobID
        var downloadIndex = items[index].trackIndex
        if jobID == nil {
            set(index, state: .downloading, detail: "Resolving with Antra…")
            let resolve = try await post("/api/resolve", json: ["url": sourceURL.absoluteString, "format": "lossless-16"])
            let tracks = (resolve["tracks"] as? [[String: Any]]) ?? []
            guard !tracks.isEmpty else { throw AntraError(message: "Antra could not resolve this song.") }
            downloadIndex = Self.bestTrackIndex(tracks, for: items[index].track)

            while !Task.isCancelled {
                set(index, state: .downloading, detail: "Waiting for Antra queue…")
                do {
                    let created = try await post("/api/jobs", json: [
                        "url": sourceURL.absoluteString,
                        "format": "lossless-16",
                        "start_index": downloadIndex,
                        "end_index": downloadIndex + 1,
                        "client_packaging": false
                    ])
                    guard let createdID = created["job_id"] as? String else { throw AntraError(message: "Antra did not return a job ID.") }
                    jobID = createdID
                    items[index].jobID = createdID
                    items[index].trackIndex = downloadIndex
                    persist()
                    break
                } catch let error as AntraError where error.isConcurrencyLimit {
                    let position = error.queuePosition.map { " (position \($0))" } ?? ""
                    set(index, state: .downloading, detail: "Waiting in Antra queue\(position)…")
                    try await Task.sleep(for: .seconds(error.retryAfter ?? 15))
                }
            }
        }
        guard let jobID else { return }

        while !Task.isCancelled {
            do {
                let status = try await get("/api/jobs/\(jobID)/status")
                let value = (status["status"] as? String ?? "").lowercased()
                if ["complete", "completed", "success", "succeeded", "done"].contains(value) { break }
                if ["failed", "error", "cancelled", "canceled"].contains(value) {
                    throw AntraError(message: (status["error"] as? String) ?? "Antra could not download this song.")
                }
                let progress = (status["progress"] as? Double) ?? (status["percent"] as? Double)
                let detail = progress.map { "Downloading from Antra… \(Int($0))%" } ?? "Downloading from Antra…"
                set(index, state: .downloading, detail: detail)
                try await Task.sleep(for: .seconds(3))
            } catch let error as AntraError where error.statusCode == 401 || error.statusCode == 403 {
                loggedIn = false
                try await ensureLogin()
            } catch let error as AntraError where error.statusCode != nil {
                throw error
            } catch {
                set(index, state: .downloading, detail: "Reconnecting to Antra…")
                try await Task.sleep(for: .seconds(5))
            }
        }

        while !Task.isCancelled {
            do {
                let url = try await download(jobID: jobID, index: downloadIndex, track: items[index].track)
                await onDownloaded?(url)
                set(index, state: .imported, detail: "Downloaded and added to the library")
                message = "Imported \(items[index].track.title) from Antra."
                return
            } catch let error as AntraError where error.statusCode == 401 || error.statusCode == 403 {
                loggedIn = false
                try await ensureLogin()
            } catch let error as AntraError {
                throw error
            } catch {
                set(index, state: .downloading, detail: "Retrying the FLAC download…")
                try await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func ensureLogin() async throws {
        if loggedIn { return }
        if let (_, response) = try? await perform(path: "/api/auth/me", method: "GET"), response.statusCode == 200 {
            loggedIn = true
            return
        }
        guard let password = await Task.detached(priority: .userInitiated, operation: {
            AntraCredentialStore.readPassword()
        }).value else { throw AntraError(message: "Add the Antra password in Sing! Settings.") }
        _ = try await post("/api/auth/login", json: ["username": username, "password": password])
        loggedIn = true
        do {
            let (_, response) = try await perform(path: "/api/auth/me", method: "GET", allowAuthRetry: false)
            guard response.statusCode == 200 else { throw AntraError(statusCode: response.statusCode, message: "Antra did not accept the login session.") }
        } catch {
            loggedIn = false
            let authURL = Self.baseURL.appending(path: "/api/auth/me")
            let cookieNames = matchingCookies(for: authURL).map(\.name).sorted()
            let stored = cookieNames.isEmpty ? "no cookies apply to /api/auth/me" : "cookies available for /api/auth/me: \(cookieNames.joined(separator: ", "))"
            let sent = lastAuthMeCookieNamesSent.isEmpty ? "no Cookie header was sent" : "Cookie header names sent: \(lastAuthMeCookieNamesSent.joined(separator: ", "))"
            throw AntraError(statusCode: 401, code: "SESSION_NOT_ESTABLISHED", message: "Antra accepted the login request, but /api/auth/me rejected the session (\(lastLoginResponseSummary); \(stored); \(sent)).")
        }
    }

    private func post(_ path: String, json: [String: Any]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: json)
        let (data, _) = try await perform(path: path, method: "POST", body: body)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AntraError(message: "Antra returned an unexpected response.")
        }
        return object
    }

    private func get(_ path: String) async throws -> [String: Any] {
        let (data, _) = try await perform(path: path, method: "GET")
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AntraError(message: "Antra returned an unexpected response.")
        }
        return object
    }

    private func perform(path: String, method: String, body: Data? = nil, timeoutInterval: TimeInterval = 60, allowAuthRetry: Bool = true, accept: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: Self.baseURL.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = timeoutInterval
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(Self.baseURL.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue(Self.baseURL.appending(path: "/").absoluteString, forHTTPHeaderField: "Referer")
        }
        request.setValue(accept, forHTTPHeaderField: "Accept")
        attachStoredCookies(to: &request)
        while !Task.isCancelled {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw AntraError(message: "Antra returned an invalid response.") }
                let responseURL = http.url ?? request.url ?? Self.baseURL
                storeResponseCookies(from: http, for: responseURL)
                if path == "/api/auth/login" {
                    let headers = responseHeaders(http)
                    let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: responseURL)
                    let cookieSummary = parsedCookies.isEmpty ? "no Set-Cookie session cookie in response" : "Set-Cookie scope: " + parsedCookies.map { "\($0.name) domain=\($0.domain) path=\($0.path)" }.sorted().joined(separator: ", ")
                    lastLoginResponseSummary = "HTTP \(http.statusCode) from \(responseURL.host ?? "unknown host")\(responseURL.path): \(cookieSummary)"
                }
                if path == "/api/auth/me" {
                    lastAuthMeCookieNamesSent = cookieNames(in: request.value(forHTTPHeaderField: "Cookie"))
                }
                if http.statusCode == 401, allowAuthRetry, !path.hasPrefix("/api/auth/") {
                    loggedIn = false
                    do {
                        try await ensureLogin()
                    } catch {
                        throw AntraError(statusCode: 401, code: "AUTH_REFRESH_FAILED", message: "Antra returned HTTP 401 for \(method) \(path), and re-login failed: \(error.localizedDescription)")
                    }
                    return try await perform(path: path, method: method, body: body, timeoutInterval: timeoutInterval, allowAuthRetry: false, accept: accept)
                }
                if http.statusCode >= 500 {
                    message = "Antra is temporarily unavailable; the queue will keep retrying."
                    try await Task.sleep(for: .seconds(10))
                    continue
                }
                guard (200..<300).contains(http.statusCode) else {
                    let bodyObject = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                    let code = http.value(forHTTPHeaderField: "X-Antra-Error-Code")
                    let detail = (bodyObject?["detail"] as? String) ?? (bodyObject?["message"] as? String) ?? (bodyObject?["error"] as? String)
                    let codeSuffix = code.map { " [\($0)]" } ?? ""
                    let message = detail.map { "\($0) (\(method) \(path), HTTP \(http.statusCode)\(codeSuffix))" } ?? "Antra returned HTTP \(http.statusCode) for \(method) \(path)\(codeSuffix)."
                    let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }.map { max(2, min(60, $0)) }
                    let position = http.value(forHTTPHeaderField: "X-Antra-Queue-Position").flatMap { Int($0) }
                    throw AntraError(statusCode: http.statusCode, code: code, message: message, retryAfter: retry, queuePosition: position)
                }
                return (data, http)
            } catch let error as AntraError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                message = "Reconnecting to Antra; the download queue is waiting."
                try await Task.sleep(for: .seconds(5))
            }
        }
        throw CancellationError()
    }

    private func attachStoredCookies(to request: inout URLRequest) {
        guard let url = request.url,
              let value = HTTPCookie.requestHeaderFields(with: matchingCookies(for: url))["Cookie"] else { return }
        request.setValue(value, forHTTPHeaderField: "Cookie")
    }

    private func storeResponseCookies(from response: HTTPURLResponse, for url: URL) {
        let headers = responseHeaders(response)
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url) {
            storedCookies.removeAll { $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path }
            if let expiry = cookie.expiresDate, expiry <= Date() { continue }
            storedCookies.append(cookie)
        }
    }

    private func matchingCookies(for url: URL) -> [HTTPCookie] {
        let host = (url.host ?? "").lowercased()
        let requestPath = url.path.isEmpty ? "/" : url.path
        storedCookies.removeAll { cookie in cookie.expiresDate.map { $0 <= Date() } ?? false }
        return storedCookies.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let domainMatches = host == domain || host.hasSuffix("." + domain)
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            let pathMatches = requestPath == cookiePath ||
                (requestPath.hasPrefix(cookiePath) && (cookiePath.hasSuffix("/") || requestPath.dropFirst(cookiePath.count).first == "/"))
            return domainMatches && pathMatches && (!cookie.isSecure || url.scheme?.lowercased() == "https")
        }
    }

    private func responseHeaders(_ response: HTTPURLResponse) -> [String: String] {
        response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            result[String(describing: pair.key)] = String(describing: pair.value)
        }
    }

    private func cookieNames(in header: String?) -> [String] {
        (header ?? "").split(separator: ";").compactMap { field in
            guard let separator = field.firstIndex(of: "=") else { return nil }
            let name = field[..<separator].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }.sorted()
    }

    private func download(jobID: String, index: Int, track: CatalogTrack) async throws -> URL {
        let path = "/api/jobs/\(jobID)/tracks/\(index)/download"
        let (data, http) = try await perform(path: path, method: "GET", timeoutInterval: 300, accept: "*/*")
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode >= 500 { throw URLError(.badServerResponse) }
            throw AntraError(statusCode: http.statusCode, code: http.value(forHTTPHeaderField: "X-Antra-Error-Code"), message: "Antra could not provide the FLAC file.")
        }
        guard data.count > 4, String(decoding: data.prefix(4), as: UTF8.self) == "fLaC" else {
            throw AntraError(message: "Antra's response was not a FLAC file.")
        }
        let watchFolder = watchFolderProvider?()
        let destinationFolder = watchFolder ?? outputFolder
        let idHash = SHA256.hash(data: Data(track.id.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        let name = Self.safeFilename("\(track.artist) - \(track.title)") + " (\(idHash)).flac"
        let destination = destinationFolder.appendingPathComponent(name)
        let temporary = destinationFolder.appendingPathComponent(".\(UUID().uuidString).download")
        do {
            try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            let folderName = watchFolder == nil ? "Antra Downloads" : "Watch folder"
            throw AntraError(message: "Could not save the FLAC in the \(folderName): \(error.localizedDescription)")
        }
        return destination
    }

    private func set(_ index: Int, state: AntraDownloadItem.State, detail: String) {
        guard items.indices.contains(index) else { return }
        items[index].state = state
        items[index].detail = detail
        items[index].updatedAt = .now
        persist()
    }

    private func trimHistory() {
        if items.count > 100 {
            items.removeAll { $0.state == .imported }
            if items.count > 100 { items = Array(items.suffix(100)) }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.queueKey) }
    }

    private static func providerURL(for track: CatalogTrack) -> URL? {
        if let value = track.downloadURL, let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return url }
        if track.id.hasPrefix("dz:"), let id = Int(track.id.dropFirst(3)) { return URL(string: "https://www.deezer.com/track/\(id)") }
        if track.id.hasPrefix("am:"), let id = Int(track.id.dropFirst(3)) { return URL(string: "https://music.apple.com/song/\(id)") }
        return nil
    }

    private static func bestTrackIndex(_ tracks: [[String: Any]], for track: CatalogTrack) -> Int {
        let title = normalizeForMatch(track.title)
        let artist = normalizeForMatch(track.artist)
        return tracks.firstIndex { row in
            let rowTitle = normalizeForMatch((row["title"] as? String) ?? (row["name"] as? String) ?? "")
            let rowArtist = normalizeForMatch((row["artist"] as? String) ?? "")
            return rowTitle == title && (rowArtist.isEmpty || rowArtist.contains(artist) || artist.contains(rowArtist))
        } ?? 0
    }

    private static func normalizeForMatch(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    private static func safeFilename(_ value: String) -> String {
        let cleaned = value.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(150)).isEmpty ? "Antra download" : String(cleaned.prefix(150))
    }
}

private enum AntraCredentialStore {
    private static let service = "Sing.Antra"
    private static let account = "website-password"

    static func passwordExists() -> Bool { readPassword() != nil }

    static func readPassword() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func storePassword(_ password: String) throws {
        let data = Data(password.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            attributes.forEach { insert[$0.key] = $0.value }
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw AntraError(message: "Could not save the Antra password to the macOS Keychain (\(addStatus)).") }
        } else if status != errSecSuccess {
            throw AntraError(message: "Could not update the Antra password in the macOS Keychain (\(status)).")
        }
    }

    static func deletePassword() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

private struct AntraError: LocalizedError {
    var statusCode: Int?
    var code: String?
    var message: String
    var retryAfter: Int?
    var queuePosition: Int?

    init(statusCode: Int? = nil, code: String? = nil, message: String, retryAfter: Int? = nil, queuePosition: Int? = nil) {
        self.statusCode = statusCode
        self.code = code
        self.message = message
        self.retryAfter = retryAfter
        self.queuePosition = queuePosition
    }

    var errorDescription: String? { message }
    var isConcurrencyLimit: Bool { statusCode == 429 && (code == "CONCURRENCY_LIMIT" || code == nil) }
}
#endif
