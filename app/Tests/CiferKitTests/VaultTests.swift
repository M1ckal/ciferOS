import XCTest
import CryptoKit
@testable import CiferKit

/// The Vault client against tests/mock-vault.mjs, over real sockets and, where it matters, real TLS.
final class VaultTests: XCTestCase {
    static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../tests").standardizedFileURL
    static var certs: URL!
    private var running: [Process] = []

    override class func setUp() {
        certs = FileManager.default.temporaryDirectory.appendingPathComponent("cifer-certs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: certs, withIntermediateDirectories: true)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = [tests.appendingPathComponent("certs.sh").path, certs.path]
        try? p.run(); p.waitUntilExit()
    }
    override class func tearDown() { try? FileManager.default.removeItem(at: certs) }
    override func tearDown() { running.forEach { $0.terminate() }; running = [] }

    /// Starts a server that says on its first line where it listens.
    private func serve(_ command: [String]) throws -> [String: Any]? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = command
        p.standardOutput = out
        try p.run(); running.append(p)
        return try? JSONSerialization.jsonObject(with: out.fileHandleForReading.availableData) as? [String: Any]
    }
    private func mock(_ args: String...) throws -> UInt16 {
        guard let port = try serve(["node", Self.tests.appendingPathComponent("mock-vault.mjs").path] + args)?["port"] as? Int else { throw XCTSkip("node is needed for this test") }
        return UInt16(port)
    }
    /// The stand-in and the person with the phone. CIFER_VAULT_SERVER can name another program that takes their place,
    /// such as CIFER Vault's own server. The same conversation has to work with it.
    private func vault() throws -> (server: UInt16, person: UInt16) {
        let other = ProcessInfo.processInfo.environment["CIFER_VAULT_SERVER"]
        let ports = try serve(other.map { ["sh", "-c", "exec " + $0] } ?? ["node", Self.tests.appendingPathComponent("mock-vault.mjs").path, "--approve", "0"])
        if let server = ports?["port"] as? Int, let person = ports?["person"] as? Int { return (UInt16(server), UInt16(person)) }
        if other != nil { throw NSError(domain: "the program in CIFER_VAULT_SERVER did not start", code: 1) }
        throw XCTSkip("node is needed for this test")
    }
    /// What the person does in CIFER Vault with the code that ciferOS shows. Returns what the page showed them.
    private static func person(_ port: UInt16, _ does: String, _ code: String = "") async throws -> (status: Int, saw: String) {
        let a = try await TorLine.send(.init("POST", does, body: Data(code.utf8)), host: "127.0.0.1", over: try .loopback(port), tls: false)
        return (a.status, String(decoding: a.body, as: UTF8.self))
    }
    private final class Steps: @unchecked Sendable {
        private let lock = NSLock(); private(set) var all: [Double] = []
        func add(_ p: Double) { lock.lock(); all.append(p); lock.unlock() }
    }
    private func client(_ port: UInt16, session: Vault.Session? = nil) -> Vault {
        Vault(origin: "http://127.0.0.1:\(port)", session: session) { r, p in
            try await TorLine.send(r, host: "127.0.0.1:\(port)", over: try .loopback(port), tls: false) { a, b in p?(Double(a) / Double(max(1, b))) }
        }
    }
    private func connected(_ args: String...) async throws -> (Vault, UInt16) {
        let port = try mock(args.first ?? "--approve", args.count > 1 ? args[1] : "1"), v = client(port)
        try await v.wait(for: v.ask())
        return (v, port)
    }
    private func fails(_ with: Vault.Failure, _ work: () async throws -> Void, line: UInt = #line) async {
        do { try await work(); XCTFail("should have failed", line: line) } catch { XCTAssertEqual(error as? Vault.Failure, with, "\(error)", line: line) }
    }

    func testFromCodeToFilesAndBack() async throws {
        let port = try mock(), v = client(port), code = try await v.ask()
        try await v.wait(for: code)
        let rooms = try await v.rooms()
        XCTAssertEqual(rooms.map(\.canAdd), [true, false])
        try await thereAndBack([5, 300_000, 9 << 20], v, rooms[0])
        await fails(.readOnly) { _ = try await v.add(Data([1]), named: "x.age", to: rooms[1]) }
        await v.disconnect()
        await fails(.reconnect) { _ = try await v.rooms() }
    }

    /// Small files travel inside the call, large ones to a one-use address.
    private func thereAndBack(_ sizes: [Int], _ v: Vault, _ room: Vault.Room) async throws {
        for size in sizes {
            let moved = Steps()
            let data = Age.random(size), name = Card.vaultName(Card.newID())
            let id = try await v.add(data, named: name, to: room) { moved.add($0) }
            let list = try await v.files(in: room.id, named: Card.vaultSearch)
            XCTAssertTrue(list.contains { $0.id == id && $0.name == name })
            let back = try await v.download(id, from: room.id)
            XCTAssertEqual(back, data)
            XCTAssertEqual(moved.all.last, 1)
            if size > 1 << 20 { XCTAssertGreaterThan(moved.all.count, 20) }
            try await v.trash(id, named: name, in: room)
        }
        let left = try await v.files(in: room.id, named: Card.vaultSearch)
        XCTAssertTrue(left.isEmpty)
    }

    func testAWholeConversation() async throws {
        let (port, person) = try vault()
        // The person takes a moment. Until then the server says "not yet".
        let v = client(port); var code = try await v.ask(); code.interval = 1
        let shown = code.text
        async let typed = Self.person(person, "/type?write=1&manage=1&after=2500", shown)
        try await v.wait(for: code)
        let page = try await typed
        XCTAssertEqual(page.status, 200, page.saw)
        XCTAssertTrue(page.saw.contains(shown), page.saw)        // CIFER Vault shows the code again, to compare
        // Only the room they chose, and everything ciferOS does there, up to the largest part it ever sends.
        let rooms = try await v.rooms()
        XCTAssertEqual(rooms.map(\.name), ["Private"]); XCTAssertTrue(rooms[0].canAdd && rooms[0].canManage)
        try await thereAndBack([5, 300_000, 9 << 20, Vault.partSize], v, rooms[0])
        // A connection about to end is renewed.
        let before = v.session!; v.session!.until = Date()
        _ = try await v.rooms()
        XCTAssertNotEqual(v.session!.access, before.access); XCTAssertGreaterThan(v.session!.until, Date())
        // Ended from here, it is over at the server too.
        let after = v.session!
        await v.disconnect()
        await fails(.reconnect) { _ = try await self.client(port, session: after).rooms() }

        // Read-only, and then ended by the person in CIFER Vault.
        let r = client(port); code = try await r.ask(); code.interval = 0.1
        let read = try await Self.person(person, "/type", code.text); XCTAssertEqual(read.status, 200, read.saw)
        try await r.wait(for: code)
        let room = try await r.rooms()[0]; XCTAssertFalse(room.canAdd || room.canManage)
        await fails(.readOnly) { _ = try await r.add(Data([1]), named: "x.age", to: room) }
        let end = try await Self.person(person, "/end"); XCTAssertEqual(end.saw, #"{"ended":1}"#)
        await fails(.reconnect) { _ = try await r.rooms() }

        // Declined, and given up here before it was typed in.
        code = try await r.ask(); code.interval = 0.1
        let no = try await Self.person(person, "/decline", code.text); XCTAssertEqual(no.status, 200, no.saw)
        await fails(.denied) { try await r.wait(for: code) }
        code = try await r.ask(); await r.cancel(code)
        let late = try await Self.person(person, "/type", code.text); XCTAssertEqual(late.status, 410, late.saw)
    }

    func testRenewsAConnectionBeforeItEnds() async throws {
        let (v, _) = try await connected("--life", "30")       // always "about to end", so every call renews first
        let before = v.session
        _ = try await v.rooms()
        XCTAssertNotEqual(v.session, before)
        _ = try await v.rooms()
    }

    func testSaysWhenTheConnectionWasEndedElsewhere() async throws {
        let (v, port) = try await connected()
        _ = try await TorLine.send(.init("POST", "/__expire"), host: "127.0.0.1", over: try .loopback(port), tls: false)
        await fails(.reconnect) { _ = try await v.rooms() }
        XCTAssertNil(v.session)
    }

    func testDeclined() async throws {
        let v = client(try mock("--deny")), code = try await v.ask()
        await fails(.denied) { try await v.wait(for: code) }
    }

    /// A server, or someone in its place, that sends people or data elsewhere is not followed.
    func testNeverFollowsALieElsewhere() async throws {
        let v = client(try mock("--lie", "verify"))
        await fails(.unexpected) { _ = try await v.ask() }
        for (lie, size, expected) in [("upload", 9 << 20, Vault.Failure.unexpected), ("receipt", 10, .notStored)] {
            let (v, _) = try await connected("--lie", lie), room = try await v.rooms()[0]
            await fails(expected) { _ = try await v.add(Age.random(size), named: "x.age", to: room) }
        }
        let (d, _) = try await connected("--lie", "download"), room = try await d.rooms()[0], id = try await d.add(Data([1]), named: "x.age", to: room)
        await fails(.unexpected) { _ = try await d.download(id, from: room.id) }
    }

    func testTrustsOnlyTheRealCertificate() async throws {
        let ca = SecCertificateCreateWithData(nil, try Data(contentsOf: Self.certs.appendingPathComponent("ca.der")) as CFData)!
        func get(_ cert: String, anchors: [SecCertificate]) async throws -> Int {
            let c = Self.certs.appendingPathComponent(cert).path
            let port = try mock("--cert", c + ".pem", "--key", c + ".key", "--origin", Vault.production)
            return try await TorLine.send(.init("GET", "/.well-known/oauth-authorization-server"), host: "app.vault.cifer.network", over: try .loopback(port), anchors: anchors).status
        }
        do { let good = try await get("server", anchors: [ca]); XCTAssertEqual(good, 200) } catch { XCTFail("the right certificate: \(error)") }
        for (cert, anchors) in [("wrong", [ca]), ("self", [ca]), ("server", []), ("self", [])] {
            do { _ = try await get(cert, anchors: anchors); XCTFail("\(cert) was trusted") } catch {
                guard case TorLine.Failure.untrusted = error else { XCTFail("\(cert): \(error)"); continue }
            }
        }
    }

    func testAnswersThatNeverEndAreCutOff() async throws {
        let port = try mock()
        // An answer larger than what was asked for must stop early instead of filling memory.
        do {
            _ = try await TorLine.send(.init("GET", "/.well-known/oauth-authorization-server", limit: 40), host: "127.0.0.1", over: try .loopback(port), tls: false)
            XCTFail("no limit")
        } catch { guard case TorLine.Failure.tooLarge = error else { return XCTFail("\(error)") } }
    }

    // MARK: - The shelf

    func testASessionOnTheShelfAndBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = Shelf(folder: folder), key = Phrase().identity, session = Age.random(700_000)
        var card = Card(name: "Research, Tuesday", parts: [.files, .tabs]); card.files = 12
        let w = try SessionWriter(card, to: key.recipient, on: shelf)
        for i in stride(from: 0, to: session.count, by: 33_333) { try w.add(session[i..<min(session.count, i + 33_333)]) }
        let size = try w.finish()
        XCTAssertEqual(shelf.ids, [card.id])
        // Its size is one of a few, its date is not the real one, and nothing readable is in it.
        let raw = try Data(contentsOf: shelf.session(card.id))
        XCTAssertEqual(raw.count, size)
        XCTAssertNil(raw.range(of: Data("Research".utf8)))
        let day = try FileManager.default.attributesOfItem(atPath: shelf.session(card.id).path)[.modificationDate] as! Date
        XCTAssertEqual(day.timeIntervalSinceReferenceDate, 0, accuracy: 1)

        let r = try SessionReader(shelf.session(card.id), [key])
        XCTAssertEqual(r.card?.name, "Research, Tuesday"); XCTAssertEqual(r.card?.files, 12)
        var back = Data(); while let d = try r.next() { back.append(d) }
        XCTAssertEqual(back.prefix(session.count), session)
        XCTAssertEqual(back.dropFirst(session.count).prefix(4), Data([0x50, 0x2A, 0x4D, 0x18]))
        XCTAssertEqual(shelf.cards([key]).map(\.name), ["Research, Tuesday"])       // found without a separate card
        XCTAssertTrue(shelf.cards([Phrase().identity]).isEmpty)                       // and invisible to another key

        card.place = .init(room: "r", roomName: "Private", files: ["f"], names: ["n"])
        try shelf.put(card, to: key.recipient)
        shelf.removeSession(card.id)
        XCTAssertEqual(shelf.cards([key]).first?.place?.roomName, "Private")
        shelf.remove(card.id)
        XCTAssertTrue(shelf.ids.isEmpty)
    }

    func testAnyKeyOnTheRingOpens() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ring-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let shelf = Shelf(folder: home.appendingPathComponent("Sealed")), old = Phrase().identity, new = Phrase().identity
        for (name, key) in [("before", old), ("after", new)] {
            let w = try SessionWriter(Card(name: name, parts: [.files]), to: key.recipient, on: shelf)
            try w.add(Age.random(1000)); try w.finish()
        }
        XCTAssertEqual(Set(shelf.cards([new, old]).map(\.name)), ["before", "after"])
        XCTAssertEqual(shelf.cards([new]).map(\.name), ["after"])
        XCTAssertEqual(try Age.open(Age.seal(Data("x".utf8), to: old.recipient), with: [new, old]), Data("x".utf8))
        XCTAssertThrowsError(try Age.open(Age.seal(Data("x".utf8), to: old.recipient), with: [new, new]))
        XCTAssertThrowsError(try Age.open(Age.seal(Data("x".utf8), to: old.recipient), with: []))

        // Making room for a new key loses nothing, however often it happens.
        shelf.setAside()
        XCTAssertTrue(shelf.ids.isEmpty)
        XCTAssertEqual(Shelf(folder: home.appendingPathComponent("Sealed with an older key")).cards([new, old]).count, 2)
        shelf.setAside()                                                                                    // nothing there, nothing moves
        let w = try SessionWriter(Card(name: "again", parts: [.files]), to: new.recipient, on: shelf)
        try w.add(Data([1])); try w.finish(); shelf.setAside()
        XCTAssertEqual(Shelf(folder: home.appendingPathComponent("Sealed with an older key 2")).cards([new]).map(\.name), ["again"])
    }

    func testTheEnclaveKnowsItsOwnKeysWithoutAskingAnyone() throws {
        for touch in [false, true] {
            let box = try Strongbox.close(Age.random(40), touch: touch)
            XCTAssertTrue(Strongbox.isOurs(box))
            // A key from another Mac looks exactly like a damaged one: this Enclave cannot read it.
            var parts = try JSONSerialization.jsonObject(with: box) as! [String: String], key = Data(base64Encoded: parts["key"]!)!
            key[key.count / 2] ^= 1
            parts["key"] = key.base64EncodedString()
            XCTAssertFalse(Strongbox.isOurs(try JSONSerialization.data(withJSONObject: parts)))
        }
        XCTAssertFalse(Strongbox.isOurs(Data()))
    }

    func testVaultNames() {
        XCTAssertEqual(Card.vaultName("7F3A9C2E"), "ciferOS session 7F3A-9C2E.age")
        XCTAssertEqual(Card.parse(vaultName: "ciferOS session 7F3A-9C2E.age")?.id, "7F3A9C2E")
        let p = Card.parse(vaultName: Card.vaultName("7F3A9C2E", part: 2, of: 3))!
        XCTAssertEqual([p.part, p.of], [2, 3])
        for bad in ["ciferOS session 7f3a-9c2e.age", "ciferOS session 7F3A-9C2E part 4 of 3.age", "x ciferOS session 7F3A-9C2E.age", "ciferOS session 7F3A-9C2E.age.exe"] { XCTAssertNil(Card.parse(vaultName: bad), bad) }
    }

    func testStrongbox() async throws {
        let secret = Age.random(80), box = try Strongbox.close(secret, touch: false)
        XCTAssertNil(box.range(of: secret))
        let back = try await Strongbox.open(box, reason: "test")
        XCTAssertEqual(back, secret)
        do { _ = try await Strongbox.open(Data("{}".utf8), reason: "test"); XCTFail("opened") } catch {}
    }
}
