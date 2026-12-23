import CryptoKit
import Foundation

/// What a sealed session says about itself, once opened.
public struct Card: Codable, Equatable, Identifiable {
    /// Where the sealed file lies in CIFER Vault.
    public struct Place: Codable, Equatable {
        public var room: String, roomName: String, files: [String], names: [String]
        public init(room: String, roomName: String, files: [String], names: [String]) { self.room = room; self.roomName = roomName; self.files = files; self.names = names }
    }
    public let id: String
    public var name: String, sealed: Date, parts: [Part]
    public var files = 0, sites = 0, bytes = 0
    public var place: Place?

    public init(id: String = Card.newID(), name: String, sealed: Date = Date(), parts: [Part]) { self.id = id; self.name = name; self.sealed = sealed; self.parts = parts }

    /// Random, so a file name says nothing.
    public static func newID() -> String { Age.random(4).map { String(format: "%02X", $0) }.joined() }

    /// The name CIFER Vault and everyone in the room sees.
    public static func vaultName(_ id: String, part: Int = 1, of count: Int = 1) -> String {
        "ciferOS session \(id.prefix(4))-\(id.suffix(4))" + (count > 1 ? " part \(part) of \(count)" : "") + ".age"
    }
    public static let vaultSearch = "ciferOS session"
    /// The other way round: which session a file in CIFER Vault belongs to.
    public static func parse(vaultName n: String) -> (id: String, part: Int, of: Int)? {
        guard let m = n.wholeMatch(of: #/ciferOS session ([0-9A-F]{4})-([0-9A-F]{4})(?: part (\d{1,3}) of (\d{1,3}))?\.age/#) else { return nil }
        let part = m.3.flatMap { Int($0) } ?? 1, of = m.4.flatMap { Int($0) } ?? 1
        return part >= 1 && part <= of ? (String(m.1 + m.2), part, of) : nil
    }

    // Inside a sealed file the card is a zstd "skippable frame" in front of the session, so
    // `age -d | zstd -d | tar x` still works without knowing about it.
    static let magic = Data([0x51, 0x2A, 0x4D, 0x18]), room = 4096

    var frame: Data {
        var c = self
        c.place = nil
        if c.name.utf8.count > 400 { c.name = String(c.name.prefix(100)) }
        var body = try! JSONEncoder().encode(c)
        precondition(body.count <= Self.room)
        body.append(Data(repeating: 32, count: Self.room - body.count))
        return Self.magic + withUnsafeBytes(of: UInt32(body.count).littleEndian) { Data($0) } + body
    }
    /// A card may be made up: whoever has this Mac's public key can seal something to it. The id becomes a file name
    /// and the name is drawn on the screen, so neither is taken as it comes.
    static func read(_ d: Data) -> Card? {
        guard Outside.isShallow(d), var c = try? JSONDecoder().decode(Card.self, from: d), c.id.wholeMatch(of: #/[0-9A-F]{8}/#) != nil else { return nil }
        c.name = Clean.text(c.name, max: 100)
        c.sealed = min(max(c.sealed, Date(timeIntervalSince1970: 1_700_000_000)), Date())
        c.files = max(0, c.files); c.sites = max(0, c.sites); c.bytes = max(0, c.bytes)
        return c
    }
    static func split(_ first: Data) -> (Card?, Data) {
        guard first.count >= 8, first.prefix(4) == magic else { return (nil, first) }
        let n = first.dropFirst(4).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard n <= room, first.count >= 8 + n else { return (nil, first) }
        return (Card.read(Data(first.dropFirst(8).prefix(n))), Data(first.dropFirst(8 + n)))
    }
}

/// The folder on this Mac. Two kinds of file, both sealed: `<id>.age` is a session, `<id>.card` says
/// what it is and where it went. Without the key, all there is to see is how many there are.
public final class Shelf {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    private func file(_ id: String, _ kind: String) -> URL { folder.appendingPathComponent(id + "." + kind) }

    public var ids: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.compactMap { n in
            let u = n.split(separator: ".")
            return u.count == 2 && (u[1] == "age" || u[1] == "card") && u[0].wholeMatch(of: #/[0-9A-F]{8}/#) != nil ? String(u[0]) : nil
        } ?? [])
    }
    public func isHere(_ id: String) -> Bool { FileManager.default.fileExists(atPath: file(id, "age").path) }
    public func session(_ id: String) -> URL { file(id, "age") }

    public func cards(_ keys: [Age.Identity]) -> [Card] {
        ids.compactMap { id in
            if let d = try? Data(contentsOf: file(id, "card")), let c = (try? Age.open(d, with: keys)).flatMap(Card.read) { return c }
            return try? SessionReader(file(id, "age"), keys).card
        }.sorted { $0.sealed > $1.sealed }
    }

    /// Makes room for a new key without deleting what only the old one opens.
    public func setAside() {
        guard !ids.isEmpty else { return }
        for n in 1...99 {
            let there = folder.deletingLastPathComponent().appendingPathComponent("Sealed with an older key" + (n == 1 ? "" : " \(n)"))
            if (try? FileManager.default.moveItem(at: folder, to: there)) != nil { return }
        }
    }

    public func put(_ c: Card, to r: Age.Recipient) throws {
        var d = try JSONEncoder().encode(c)
        d.append(Data(repeating: 32, count: max(0, 4096 - d.count)))
        try write(Age.seal(d, to: r), file(c.id, "card"))
    }

    /// A sealed file that came back from CIFER Vault.
    public func store(_ sealed: Data, _ id: String) throws { try write(sealed, file(id, "age")) }

    public func remove(_ id: String) { for k in ["age", "card"] { try? FileManager.default.removeItem(at: file(id, k)) } }
    public func removeSession(_ id: String) { try? FileManager.default.removeItem(at: file(id, "age")) }

    /// What a new session may take, leaving two gigabytes for everything else on this Mac.
    public var room: Int {
        let v = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return max(0, Int(v ?? 0) - 2 << 30)
    }

    /// A crash while sealing leaves a half-written file. It is sealed too, but of no use to anyone.
    public func sweep() {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where n.hasSuffix(".half") { try? FileManager.default.removeItem(at: folder.appendingPathComponent(n)) }
    }

    func prepare() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    func write(_ d: Data, _ to: URL) throws {
        try prepare()
        try d.write(to: to, options: [.atomic, .completeFileProtection])
        Self.dateless(to)
    }
    /// The Finder should not tell when someone worked.
    static func dateless(_ u: URL) {
        let day = Date(timeIntervalSinceReferenceDate: 0)
        try? FileManager.default.setAttributes([.creationDate: day, .modificationDate: day, .posixPermissions: 0o600], ofItemAtPath: u.path)
    }
}

/// Seals a session while it streams out of the desktop. Plain bytes exist only in memory.
public final class SessionWriter {
    public private(set) var card: Card
    private let shelf: Shelf, half: URL, out: FileHandle
    private var sealer: Age.Sealer!
    private var streamed = 0

    public init(_ card: Card, to r: Age.Recipient, on shelf: Shelf) throws {
        self.card = card; self.shelf = shelf
        try shelf.prepare()
        half = shelf.folder.appendingPathComponent(card.id + ".half")
        guard FileManager.default.createFile(atPath: half.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        out = try FileHandle(forWritingTo: half)
        sealer = try Age.Sealer(to: [r]) { [out] in try out.write(contentsOf: $0) }
        try sealer.add(card.frame)
    }
    public func add(_ d: Data) throws { streamed += d.count; try sealer.add(d) }

    /// Pads, closes and gives the file its name. Returns how many bytes lie sealed.
    @discardableResult public func finish() throws -> Int {
        guard streamed > 0 else { abandon(); throw Age.Failure.damaged }
        try sealer.add(Padding.filler(after: sealer.taken))
        try sealer.finish()
        try out.synchronize()
        let size = Int(try out.offset())
        try out.close()
        let to = shelf.session(card.id)
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: half, to: to)
        Shelf.dateless(to)
        return size
    }
    public func abandon() { try? out.close(); try? FileManager.default.removeItem(at: half) }
}

/// Opens a sealed session, checked piece by piece.
public final class SessionReader {
    public let card: Card?
    private let opener: Age.Opener
    private var held: Data?

    public init(_ url: URL, _ keys: [Age.Identity]) throws {
        let f = try FileHandle(forReadingFrom: url)
        opener = try Age.Opener(keys) { try f.read(upToCount: $0) ?? Data() }
        guard let first = try opener.next() else { throw Age.Failure.damaged }
        (card, held) = Card.split(first)
    }
    /// The session itself, for the desktop to unpack. Nil at the end.
    public func next() throws -> Data? {
        if let h = held { held = nil; if !h.isEmpty { return h } }
        return try opener.next()
    }
    /// Reads everything once without using it, so a damaged file is noticed before anything is unpacked.
    public static func check(_ url: URL, _ keys: [Age.Identity]) throws { let r = try SessionReader(url, keys); while try r.next() != nil {} }
}
