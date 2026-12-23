import CryptoKit
import Foundation

/// CIFER Vault, spoken to the way its own SDK does: a one-time code approved on the owner's phone,
/// a connection limited to the rooms they choose, and files that are already sealed when they leave.
public final class Vault: @unchecked Sendable {
    public static let production = "https://app.vault.cifer.network"
    static let version = "2026-07-28"
    /// CIFER Vault takes 50 MB per file from a connection. Larger sessions travel in parts.
    public static let partSize = 48 << 20
    static let inlineMax = 7 << 20

    public enum Failure: LocalizedError, Equatable {
        case reconnect, denied, expired, readOnly, full, unexpected, notStored, gone
        public var errorDescription: String? {
            switch self {
            case .reconnect: "The connection to CIFER Vault has ended. Connect again."
            case .denied: "The request was declined in CIFER Vault."
            case .expired: "The code ran out. Ask for a new one."
            case .readOnly: "This room is read-only. In CIFER Vault, turn on “Allow adding new files” for this connection."
            case .full: "CIFER Vault did not take the session. Check that the room has storage left."
            case .unexpected: "CIFER Vault answered in a way ciferOS does not know."
            case .notStored: "The receipt does not match what was sent."
            case .gone: "That session is not in CIFER Vault any more."
            }
        }
    }

    public struct Session: Codable, Equatable {
        public var client: String, access: String, refresh: String, until: Date
        public init(client: String, access: String, refresh: String, until: Date) { self.client = client; self.access = access; self.refresh = refresh; self.until = until }
    }
    public struct Code: Equatable {
        public let text: String, until: Date
        let device: String, client: String
        var interval: Double
    }
    public struct Room: Codable, Equatable, Identifiable { public let id: String, name: String, organisation: String, canAdd: Bool, canManage: Bool }
    public struct File: Equatable, Identifiable { public let id: String, name: String, added: String, size: String }
    public typealias Progress = @Sendable (Double) -> Void
    public typealias Transport = @Sendable (TorLine.Request, Progress?) async throws -> TorLine.Answer

    public let origin: String
    private let transport: Transport
    private var number = 0
    public var session: Session?
    /// Called when the server hands out new tokens, so they can be kept.
    public var onSession: ((Session?) -> Void)?

    public init(origin: String = Vault.production, session: Session? = nil, transport: @escaping Transport) {
        self.origin = origin; self.session = session; self.transport = transport
    }

    // MARK: - Connecting

    /// Asks for a code. The person types it into CIFER Vault, on a phone or anywhere they are signed in.
    public func ask() async throws -> Code {
        let meta = try await json(.init("GET", "/.well-known/oauth-authorization-server", limit: 1 << 18))
        guard meta["issuer"] as? String == origin, meta["token_endpoint"] as? String == origin + "/oauth/token",
              meta["device_authorization_endpoint"] as? String == origin + "/oauth/device/code",
              (meta["grant_types_supported"] as? [String])?.contains(Self.deviceGrant) == true else { throw Failure.unexpected }
        let registration: [String: Any] = ["client_name": "ciferOS", "redirect_uris": ["http://127.0.0.1/cifer-vault-device"], "token_endpoint_auth_method": "none",
                                           "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"]]
        let client = try Self.token(await json(.init("POST", "/oauth/register", headers: [("Content-Type", "application/json")],
                                                     body: try JSONSerialization.data(withJSONObject: registration)))["client_id"])
        let d = try await form("/oauth/device/code", ["client_id": client])
        guard let device = d["device_code"] as? String, Self.printable(device), let text = d["user_code"] as? String,
              text.range(of: "^[A-HJ-NP-Z2-9]{4}(-[A-HJ-NP-Z2-9]{4}){2}$", options: .regularExpression) != nil,
              d["verification_uri"] as? String == origin + "/oauth/device",
              let life = d["expires_in"] as? Int, (1...900).contains(life), let wait = d["interval"] as? Int, (1...60).contains(wait) else { throw Failure.unexpected }
        return Code(text: text, until: Date().addingTimeInterval(Double(life)), device: device, client: client, interval: Double(wait))
    }

    /// Waits until the code is approved, declined, or runs out.
    public func wait(for code: Code) async throws {
        var pause = code.interval
        while Date() < code.until {
            try await Task.sleep(for: .seconds(pause))
            let a = try await transport(formRequest("/oauth/token", ["grant_type": Self.deviceGrant, "device_code": code.device, "client_id": code.client, "resource": origin + "/mcp"]), nil)
            if a.status == 200 { return take(try tokens(a, client: code.client, refresh: nil)) }
            guard a.status == 400 else { if a.status >= 500 { continue }; throw Failure.unexpected }
            switch try Self.object(a.body)["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": pause += 5
            case "access_denied": throw Failure.denied
            default: throw Failure.expired
            }
        }
        throw Failure.expired
    }

    public func cancel(_ code: Code) async {
        var r = formRequest("/oauth/device/code", ["client_id": code.client, "device_code": code.device])
        r.method = "DELETE"
        _ = try? await transport(r, nil)
    }

    /// Ends the connection at the server too, not only here.
    public func disconnect() async {
        guard let s = session else { return }
        take(nil)
        let a = try? await transport(.init("DELETE", "/mcp/session", headers: [("Authorization", "Bearer " + s.access)]), nil)
        if a?.status != 204 { _ = try? await transport(formRequest("/oauth/token", ["client_id": s.client, "token": s.refresh, "token_type_hint": "refresh_token"]), nil) }
    }

    // MARK: - Rooms and files

    public func rooms() async throws -> [Room] {
        guard let list = try await call("list_rooms")["rooms"] as? [[String: Any]] else { throw Failure.unexpected }
        return list.compactMap { r in
            guard let id = r["id"] as? String, Self.isID(id), let name = r["name"] as? String, r["available"] as? Bool != false, r["archived"] as? Bool != true else { return nil }
            return Room(id: id, name: Clean.text(name, max: 80), organisation: Clean.text(r["organisation"] as? String ?? "", max: 80),
                        canAdd: r["can_add_files"] as? Bool == true, canManage: r["can_manage_files"] as? Bool == true)
        }
    }

    public func files(in room: String, named search: String) async throws -> [File] {
        var all: [File] = [], offset = 0
        while all.count < 2000 {
            let r = try await call("list_files", ["room_id": room, "search": search, "offset": offset])
            guard let page = r["files"] as? [[String: Any]] else { throw Failure.unexpected }
            all += page.compactMap { f in
                guard let id = f["id"] as? String, Self.isID(id), let name = f["name"] as? String else { return nil }
                return File(id: id, name: Clean.text(name, max: 180), added: Clean.text(f["added"] as? String ?? "", max: 40), size: Clean.text(f["size"] as? String ?? "", max: 20))
            }
            guard let next = r["next_offset"] as? Int, next > offset else { break }
            offset = next
        }
        return all
    }

    /// Stores sealed bytes and checks the server's receipt: same name, same size, same SHA-256.
    public func add(_ data: Data, named name: String, to room: Room, progress: Progress? = nil) async throws -> String {
        guard room.canAdd else { throw Failure.readOnly }
        let sum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let receipt: [String: Any]
        if data.count <= Self.inlineMax {
            receipt = try await call("add_file", ["room_id": room.id, "name": name, "encoding": "base64", "content": data.base64EncodedString(), "bytes": data.count, "sha256": sum],
                                     otherwise: .full, progress: progress)
        } else {
            let b = try await call("begin_upload", ["room_id": room.id, "name": name, "bytes": data.count, "sha256": sum], otherwise: .full)
            guard let id = b["transfer_id"] as? String, Self.isID(id), b["upload_url"] as? String == origin + "/ai-transfer/" + id else { throw Failure.unexpected }
            let a = try await transport(.init("PUT", "/ai-transfer/" + id, headers: [("Content-Type", "application/octet-stream")], body: data, patience: 180), progress)
            guard a.status == 204 else { throw Failure.notStored }
            receipt = try await call("finish_upload", ["transfer_id": id], otherwise: .notStored)
            guard receipt["id"] as? String == id else { throw Failure.notStored }
        }
        guard receipt["added"] as? Bool == true, let id = receipt["id"] as? String, Self.isID(id), receipt["name"] as? String == name,
              receipt["bytes"] as? Int == data.count, receipt["sha256"] as? String == sum else { throw Failure.notStored }
        return id
    }

    public func download(_ file: String, from room: String, progress: Progress? = nil) async throws -> Data {
        let d = try await call("download_file", ["room_id": room, "file_id": file], otherwise: .gone)
        let base = origin + "/ai-download/"
        guard let size = d["bytes"] as? Int, size > 0, size <= Self.partSize + 1 << 20, let url = d["download_url"] as? String, url.hasPrefix(base),
              url.dropFirst(base.count).range(of: "^[a-f0-9-]{36}/[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else { throw Failure.unexpected }
        let a = try await transport(.init("GET", String(url.dropFirst(origin.count)), limit: size, patience: 180), progress)
        guard a.status == 200, a.body.count == size else { throw Failure.gone }
        return a.body
    }

    /// Moves a file to the room's Trash, where it can still be brought back.
    public func trash(_ file: String, named name: String, in room: Room) async throws {
        guard room.canManage else { throw Failure.readOnly }
        let r = try await call("delete_file", ["room_id": room.id, "file_id": file, "expected_name": name], otherwise: .gone)
        guard r["trashed"] as? Bool == true else { throw Failure.unexpected }
    }

    // MARK: - Plumbing

    static let deviceGrant = "urn:ietf:params:oauth:grant-type:device_code"
    static func printable(_ s: String) -> Bool { !s.isEmpty && s.utf8.allSatisfy { (33...126).contains($0) } }
    static func isID(_ s: String) -> Bool { s.range(of: "^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$", options: .regularExpression) != nil }
    static func token(_ v: Any?) throws -> String { guard let s = v as? String, printable(s) else { throw Failure.unexpected }; return s }
    static func object(_ d: Data) throws -> [String: Any] {
        guard let o = Outside.object(d) else { throw Failure.unexpected }
        return o
    }

    private func take(_ s: Session?) { session = s; onSession?(s) }

    private func formRequest(_ path: String, _ fields: [String: String]) -> TorLine.Request {
        var free = CharacterSet.alphanumerics; free.insert(charactersIn: "-._~")
        let text = fields.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: free)! }.joined(separator: "&")
        return .init("POST", path, headers: [("Content-Type", "application/x-www-form-urlencoded")], body: Data(text.utf8), limit: 1 << 18, patience: 45)
    }
    private func json(_ r: TorLine.Request) async throws -> [String: Any] {
        let a = try await transport(r, nil)
        guard (200..<300).contains(a.status) else { throw Failure.unexpected }
        return try Self.object(a.body)
    }
    private func form(_ path: String, _ fields: [String: String]) async throws -> [String: Any] { try await json(formRequest(path, fields)) }

    private func tokens(_ a: TorLine.Answer, client: String, refresh: String?) throws -> Session {
        let d = try Self.object(a.body)
        guard let life = d["expires_in"] as? Int, life > 0, (d["token_type"] as? String ?? "bearer").lowercased() == "bearer" else { throw Failure.unexpected }
        return Session(client: client, access: try Self.token(d["access_token"]), refresh: try Self.token(d["refresh_token"] ?? refresh), until: Date().addingTimeInterval(Double(life)))
    }

    private func renew() async throws {
        guard let s = session else { throw Failure.reconnect }
        let a = try await transport(formRequest("/oauth/token", ["grant_type": "refresh_token", "refresh_token": s.refresh, "client_id": s.client, "resource": origin + "/mcp"]), nil)
        guard a.status == 200 else { if a.status == 400 || a.status == 401 { take(nil); throw Failure.reconnect }; throw Failure.unexpected }
        take(try tokens(a, client: s.client, refresh: s.refresh))
    }

    private func call(_ tool: String, _ args: [String: Any] = [:], otherwise: Failure = .unexpected, progress: Progress? = nil) async throws -> [String: Any] {
        guard let s = session else { throw Failure.reconnect }
        if s.until.timeIntervalSinceNow < 60 { try await renew() }
        number += 1
        let id = number
        let meta: [String: Any] = ["io.modelcontextprotocol/protocolVersion": Self.version, "io.modelcontextprotocol/clientInfo": ["name": "ciferOS", "version": "0.1.0"],
                                   "io.modelcontextprotocol/clientCapabilities": [String: Any]()]
        let body = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": tool, "arguments": args, "_meta": meta]], options: .withoutEscapingSlashes)
        let a = try await transport(.init("POST", "/mcp", headers: [
            ("Authorization", "Bearer " + session!.access), ("Content-Type", "application/json"), ("Accept", "application/json, text/event-stream"),
            ("MCP-Protocol-Version", Self.version), ("Mcp-Method", "tools/call"), ("Mcp-Name", tool)], body: body, patience: 120), progress)
        if a.status == 401 { take(nil); throw Failure.reconnect }
        guard a.status == 200, let m = try? Self.object(a.body), m["jsonrpc"] as? String == "2.0", m["id"] as? Int == id, let r = m["result"] as? [String: Any] else { throw otherwise }
        if (r["_meta"] as? [String: Any])?["mcp/www_authenticate"] != nil { take(nil); throw Failure.reconnect }
        guard r["isError"] as? Bool != true, let text = (r["content"] as? [[String: Any]])?.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let answer = try? Self.object(Data(text.utf8)) else { throw otherwise }
        return answer
    }
}
