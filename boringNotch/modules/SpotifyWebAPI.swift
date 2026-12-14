//
//  SpotifyWebAPI.swift
//  boringNotch
//
//  Spotify's scripting only knows repeat on/off, so single-track repeat goes through the Web API (PUT /me/player/repeat,
//  which needs Premium). Authorization is the PKCE flow: no client secret exists in the app. The refresh token lives in a
//  0600 file in Cove's Application Support folder, not the keychain: the keychain ties access to one exact build of a
//  self-signed app and asks for the login password again after every rebuild and every update. The token can only read and
//  control playback and can be revoked at spotify.com/account/apps. The access token stays in memory.
//  Without a connection the Spotify repeat button keeps switching on/off.
//

import AppKit
import CryptoKit
import Foundation
import Network

@MainActor
final class SpotifyWebAPI: ObservableObject {
    static let shared = SpotifyWebAPI()

    /// A public identifier (PKCE needs no secret); the redirect must match the one registered for the app.
    private static let clientID = "14336fa4a26f4e0883b2b3652ee37af0"
    private static let redirectPort: UInt16 = 17655
    private static let redirectURI = "http://127.0.0.1:17655/callback"
    private static let scopes = "user-read-playback-state user-modify-playback-state"
    private static let tokenFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Cove/spotify-refresh-token")

    private static func readRefreshToken() -> String? {
        (try? String(contentsOf: tokenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private static func writeRefreshToken(_ token: String?) {
        guard let token else { try? FileManager.default.removeItem(at: tokenFile); return }
        try? FileManager.default.createDirectory(at: tokenFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: tokenFile.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
    }

    @Published private(set) var isConnected: Bool
    @Published private(set) var isConnecting = false

    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var refreshToken: String?

    private init() {
        refreshToken = Self.readRefreshToken()
        isConnected = refreshToken != nil
    }

    // MARK: - Repeat

    /// Spotify's own names: "off", "context" (all) and "track" (one).
    func repeatState() async -> String? {
        guard let (status, data) = await request("GET", "/me/player"), status == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["repeat_state"] as? String
    }

    @discardableResult
    func setRepeat(_ state: String) async -> Bool {
        guard let (status, _) = await request("PUT", "/me/player/repeat?state=\(state)") else { return false }
        if !(200..<300).contains(status) { Log.notice("spotify web api: set repeat \(state) answered \(status)") }
        return (200..<300).contains(status)
    }

    // MARK: - Connect

    func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }

        let verifier = Self.randomString(bytes: 48)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomString(bytes: 12)
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
        ]
        guard let url = components.url else { return }

        async let code = Self.waitForCode(state: state)
        try? await Task.sleep(for: .milliseconds(200))   // the listener is up before the browser can come back
        NSWorkspace.shared.open(url)
        guard let code = await code else { return }

        guard let token = await tokenRequest([
            "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI,
            "client_id": Self.clientID, "code_verifier": verifier,
        ]) else { return }
        store(token)
    }

    func disconnect() {
        Self.writeRefreshToken(nil)
        refreshToken = nil
        accessToken = nil
        accessExpiry = .distantPast
        isConnected = false
    }

    // MARK: - Tokens and requests

    private struct Token { let access: String; let refresh: String?; let lifetime: Double }

    private func store(_ token: Token) {
        accessToken = token.access
        accessExpiry = Date().addingTimeInterval(token.lifetime - 60)
        if let refresh = token.refresh {
            refreshToken = refresh
            Self.writeRefreshToken(refresh)
        }
        isConnected = refreshToken != nil
    }

    private func tokenRequest(_ form: [String: String]) async -> Token? {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.map { "\($0.key)=\(Self.formEncode($0.value))" }.joined(separator: "&").data(using: .utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        guard http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String else {
            Log.notice("spotify web api: token request answered \(http.statusCode)")
            // A refused refresh token (revoked access) means the connection is gone.
            if form["grant_type"] == "refresh_token", http.statusCode == 400 || http.statusCode == 401 { disconnect() }
            return nil
        }
        return Token(access: access, refresh: json["refresh_token"] as? String, lifetime: json["expires_in"] as? Double ?? 3600)
    }

    private func validAccessToken() async -> String? {
        if let accessToken, Date() < accessExpiry { return accessToken }
        guard let refreshToken,
              let token = await tokenRequest(["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": Self.clientID])
        else { return nil }
        store(token)
        return token.access
    }

    private func request(_ method: String, _ path: String) async -> (Int, Data)? {
        guard isConnected, let token = await validAccessToken(), let url = URL(string: "https://api.spotify.com/v1" + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 8
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if method == "PUT" { request.setValue("0", forHTTPHeaderField: "Content-Length") }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 401 { accessToken = nil }   // expired early: the next call refreshes
        return (http.statusCode, data)
    }

    // MARK: - Loopback callback

    /// Listens on 127.0.0.1 for the one redirect of this sign-in and returns its code, or `nil` on refusal, mismatch or timeout.
    nonisolated private static func waitForCode(state: String) async -> String? {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "app.cove.spotify.callback")
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: redirectPort)!)
            guard let listener = try? NWListener(using: params) else { continuation.resume(returning: nil); return }

            var finished = false
            func finish(_ code: String?) {
                guard !finished else { return }
                finished = true
                listener.cancel()
                continuation.resume(returning: code)
            }

            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    let line = data.flatMap { String(data: $0, encoding: .utf8) }?.components(separatedBy: "\r\n").first ?? ""
                    let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let items = URLComponents(string: "http://127.0.0.1" + target)?.queryItems ?? []
                    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
                    let ok = target.hasPrefix("/callback") && value("state") == state && value("code") != nil
                    let page = ok ? String(localized: "Cove is connected to Spotify. You can close this tab.")
                                  : String(localized: "Cove could not connect to Spotify. You can close this tab and try again.")
                    let body = "<!doctype html><meta charset=utf-8><title>Cove</title><body style=\"font:16px -apple-system;padding:3em\">\(page)</body>"
                    let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(content: reply.data(using: .utf8), completion: .contentProcessed { _ in connection.cancel() })
                    // A stray request (favicon, another program) neither completes nor ends the sign-in.
                    if target.hasPrefix("/callback") { finish(ok ? value("code") : nil) }
                }
            }
            listener.stateUpdateHandler = { if case .failed = $0 { finish(nil) } }
            listener.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 180) { finish(nil) }
        }
    }

    // MARK: - Helpers

    nonisolated private static func randomString(bytes count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return base64URL(Data(bytes))
    }

    nonisolated private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    nonisolated private static func formEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? value
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
