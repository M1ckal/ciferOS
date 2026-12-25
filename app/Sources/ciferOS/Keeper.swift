import SwiftUI
import CiferKit

/// The only memory this app has. Everything it writes is sealed first, and only the owner's key opens it.
@MainActor @Observable
final class Keeper {
    static let folder = Dev.home ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ciferOS")

    enum Place: String, CaseIterable { case vault, both, mac }
    enum Work: Equatable { case sealing(Int), sending(Double), waiting, fetching(Double), opening, closing }
    enum Link: Equatable { case none, asking, code(Vault.Code), rooms([Vault.Room]), ready(Vault.Room) }
    enum Sheet: Equatable { case words, check([Int]), typeWords }
    /// A session that lies in CIFER Vault and that this Mac knows nothing else about.
    struct Remote: Identifiable, Equatable { let id: String, files: [Vault.File], whole: Bool }

    enum Trouble: LocalizedError {
        case noKey, notConnected, incomplete, keptHere(String), later, noLine, foreignKey, wrongWords, otherWords, sameWords
        var errorDescription: String? {
            switch self {
            case .noKey: "Nothing is sealed on this Mac yet."
            case .notConnected: "Connect CIFER Vault first."
            case .incomplete: "A part of that session is missing in CIFER Vault."
            case .keptHere(let why): "Your session is sealed and safe on this Mac, but not in CIFER Vault. " + why
            case .later: "Your session is still in CIFER Vault. Open it below when Tor is ready."
            case .noLine: "There is no line to Tor right now."
            case .foreignKey: "This Mac cannot open its key, so it could not open this session again. Enter your twelve words first."
            case .wrongWords: "These words open none of the sessions on this Mac."
            case .otherWords: "These are not the words of the key on this Mac."
            case .sameWords: "This Mac has these words already. That session was sealed with others."
            }
        }
    }

    // What the screens draw.
    private(set) var onShelf = 0
    private(set) var hasKey = false
    /// The key came along from another Mac, whose Secure Enclave did not. It still seals, but nothing here can open it.
    private(set) var foreign = false
    private(set) var wordsWritten = false
    private(set) var cards: [Card] = []
    private(set) var remote: [Remote] = []
    private(set) var current: Card?
    private(set) var lastSealed: Date?
    private(set) var keepable: Keepable?
    private(set) var work: Work?
    private(set) var link = Link.none
    /// The person has something to do in CIFER Vault, or a room to choose.
    var waitsForPerson: Bool { switch link { case .asking, .code, .rooms: true; case .none, .ready: false } }
    private(set) var savedLink = false
    /// The first one seals. All of them open: someone who sealed here before bringing the words of another Mac has two.
    private(set) var phrases: [Phrase] = []
    var phrase: Phrase? { phrases.first }
    /// Sessions on this Mac that none of its keys opens.
    var strangers: Int { unlocked ? max(0, onShelf - cards.count) : 0 }
    /// The session that waits for its words.
    var wanted: String?
    var problem: String?
    var sheet: Sheet?
    var parts = Set(Part.allCases)
    /// Files outside the Vault folder come along unless someone says no. Nothing is left behind without a word.
    var loose = true
    var place = Place.mac
    var name = ""
    var unlocked: Bool { !identities.isEmpty }
    var connected: Vault.Room? { if case .ready(let r) = link { return r }; return nil }

    /// How to reach CIFER Vault right now: through Tor, or not at all.
    var dial: (() async throws -> Wire)?

    private struct Key: Codable { var seal: Data, box: Data, written: Bool }
    private struct SavedLink: Codable { var session: Vault.Session, room: Vault.Room }
    private let shelf = Shelf(folder: Keeper.folder.appendingPathComponent("Sealed"))
    private var key: Key?
    private var identities: [Age.Identity] = []
    private var connecting: Task<Void, Never>?
    @ObservationIgnored private lazy var vault: Vault = {
        let host = String(Vault.production.dropFirst("https://".count))
        let v = Vault { [weak self] request, progress in
            guard let dial = await self?.dial else { throw Trouble.noLine }
            return try await TorLine.send(request, host: host, over: try await dial(), anchors: Dev.anchors) { a, b in progress?(Double(a) / Double(max(1, b))) }
        }
        v.onSession = { [weak self] s in Task { @MainActor in self?.tokensChanged(s) } }
        return v
    }()

    init() { shelf.sweep(); count() }

    private static var keyFile: URL { folder.appendingPathComponent("key") }
    private static var linkFile: URL { folder.appendingPathComponent("link.age") }
    private static var guardFile: URL { folder.appendingPathComponent("guards") }

    static func write(_ d: Data, _ to: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try d.write(to: to, options: .atomic)
        let day = Date(timeIntervalSinceReferenceDate: 0)       // dates on files tell when someone worked
        try? FileManager.default.setAttributes([.creationDate: day, .modificationDate: day, .posixPermissions: 0o600], ofItemAtPath: to.path)
    }

    // MARK: - The key

    func count() {
        onShelf = shelf.ids.count
        key = (try? Data(contentsOf: Self.keyFile)).flatMap { try? JSONDecoder().decode(Key.self, from: $0) }
        hasKey = key != nil
        foreign = key.map { !Strongbox.isOurs($0.box) } ?? false
        wordsWritten = key?.written ?? false
        savedLink = FileManager.default.fileExists(atPath: Self.linkFile.path)
    }

    private func recipient() throws -> Age.Recipient {
        if foreign { throw Trouble.foreignKey }         // a session nobody can open is worse than none
        if let key { return try Age.Recipient(raw: key.seal) }
        return try adopt([Phrase()], written: false)
    }

    /// Makes the first of these phrases the key of this Mac. The others are kept to open what they sealed.
    @discardableResult private func adopt(_ all: [Phrase], written: Bool) throws -> Age.Recipient {
        let ids = all.map(\.identity), to = ids[0].recipient
        let box = try Strongbox.close(Data(all.map { $0.words.joined(separator: " ") }.joined(separator: "\n").utf8), touch: !Dev.allowed)
        let k = Key(seal: to.raw, box: box, written: written)
        try Self.write(try JSONEncoder().encode(k), Self.keyFile)
        key = k; phrases = all; identities = ids
        hasKey = true; foreign = false; wordsWritten = written
        return to
    }

    /// Asks for Touch ID or the Mac's password, once per desktop.
    func unlock(to reason: String) async throws {
        guard identities.isEmpty else { return }
        guard let key else { throw Trouble.noKey }
        do {
            let words = String(decoding: try await Strongbox.open(key.box, reason: reason), as: UTF8.self)
            phrases = try words.split(separator: "\n").map { try Phrase(typed: String($0)) }
        } catch Strongbox.Failure.broken { withAnimation(.cifer(0.3)) { foreign = true }; throw Strongbox.Failure.broken }
        identities = phrases.map(\.identity)
        readShelf()
        readLink()
    }

    private func readLink() {
        guard connected == nil, let d = try? Data(contentsOf: Self.linkFile), let s = try? JSONDecoder().decode(SavedLink.self, from: Age.open(d, with: identities)) else { return }
        vault.session = s.session
        link = .ready(s.room)
        if current == nil { place = .vault }
    }

    /// Forgets the opened key and everything read with it.
    func lock() {
        connecting?.cancel(); connecting = nil
        identities = []; phrases = []; sheet = nil; wanted = nil; cards = []; remote = []; current = nil; keepable = nil; work = nil; problem = nil; dial = nil
        vault.session = nil; link = .none; name = ""; parts = Set(Part.allCases); loose = true; place = .mac
    }

    /// After the first sealing the words are still to be written down. They stay until the app closes, not longer.
    func remind(_ p: Phrase?) { phrases = p.map { [$0] } ?? [] }

    private func readShelf() {
        guard unlocked else { return }
        cards = shelf.cards(identities)
        onShelf = shelf.ids.count
    }

    func isHere(_ c: Card) -> Bool { shelf.isHere(c.id) }

    /// Words typed in from paper. This Mac seals with them from then on, so one paper is enough. What it sealed
    /// with words of its own before still opens here.
    func use(words typed: String) async throws {
        let p = try Phrase(typed: typed)
        if foreign {
            guard p.identity.recipient.raw == key?.seal else { throw Trouble.otherWords }
            try adopt([p], written: true)
        } else if hasKey {
            try await unlock(to: "add these words")
            guard phrase != p else { throw Trouble.sameWords }
            try adopt([p] + phrases.filter { $0 != p }, written: true)
        } else {
            guard shelf.ids.isEmpty || !shelf.cards([p.identity]).isEmpty else { throw Trouble.wrongWords }
            try adopt([p], written: true)
        }
        problem = nil
        readShelf()
        readLink()
    }

    /// The way on for someone who has neither the old Mac nor the words. Nothing is deleted.
    func startOver() {
        guard foreign else { return }
        shelf.setAside()
        for f in [Self.keyFile, Self.linkFile] { try? FileManager.default.removeItem(at: f) }
        withAnimation(.cifer()) { problem = nil; count() }
    }

    func askForWords(of id: String? = nil) { withAnimation(.cifer()) { problem = nil; wanted = id; sheet = .typeWords } }

    func showWords() async {
        do {
            if phrase == nil { try await unlock(to: "show your recovery words") }
            withAnimation(.cifer()) { sheet = .words }
        } catch { tell(error) }
    }
    func confirmWords() {
        guard var k = key else { return }
        k.written = true
        key = k; wordsWritten = true
        if let d = try? JSONEncoder().encode(k) { try? Self.write(d, Self.keyFile) }
    }

    private func tell(_ e: Error) {
        if e is CancellationError { return }
        if case Strongbox.Failure.cancelled = e { return }
        withAnimation(.cifer(0.3)) { problem = e.localizedDescription }
    }

    // MARK: - Sealing

    func look(at d: Desktop?) async {
        guard let k = try? await d?.keepable() else { return }
        if k != keepable { withAnimation(.cifer(0.3)) { keepable = k } }
    }

    /// Seals the desktop as it is now. The plain session never touches the Mac's disk.
    /// `then` runs when all went well, before the screen shows that the work is over.
    @discardableResult func seal(_ d: Desktop, then: () -> Void = {}) async -> Bool {
        guard work == nil else { return false }
        withAnimation(.cifer(0.3)) { work = .sealing(0); problem = nil }
        defer { withAnimation(.cifer(0.3)) { work = nil } }
        do {
            if place != .mac, connected == nil {
                guard savedLink else { throw Trouble.notConnected }
                try await unlock(to: "send this session to CIFER Vault")
                guard connected != nil else { throw Trouble.notConnected }
            }
            let to = try recipient()
            // The editor writes unsaved text down within three seconds of the last key.
            let rest = 3.3 - Date().timeIntervalSince(d.touched)
            if rest > 0, d.windows.contains(where: { $0.app == "notes" }) { try await Task.sleep(for: .seconds(rest)) }
            await look(at: d)
            var card = Card(name: name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? current?.name ?? Self.plainName, parts: Part.allCases.filter(parts.contains))
            if parts.contains(.files), let k = keepable {
                card.files = k.files + k.notes + k.documents + (loose ? k.loose : 0)
                card.bytes = k.bytes + (loose ? k.looseBytes : 0)
            }
            card.sites = parts.contains(.signins) ? keepable?.sites ?? 0 : 0
            let writer = try SessionWriter(card, to: to, on: shelf), meter = Meter()
            do {
                try await d.pack(parts, loose: loose, room: shelf.room) { [weak self] data in
                    try writer.add(data)
                    if let n = meter.add(data.count) { Task { @MainActor in if case .sealing = self?.work { self?.work = .sealing(n) } } }
                }
                try writer.finish()
            } catch { writer.abandon(); throw error }
            try shelf.put(card, to: to)
            if place != .mac {
                do {
                    card.place = try await send(card)
                    try shelf.put(card, to: to)
                    if place == .vault { shelf.removeSession(card.id) }
                } catch { settle(card); throw Trouble.keptHere(error.localizedDescription) }
            }
            if let old = current { await remove(old) }
            settle(card)
            then()
            return true
        } catch { tell(error); return false }
    }

    private func settle(_ c: Card) { current = c; lastSealed = c.sealed; name = c.name; onShelf = shelf.ids.count; readShelf() }

    static var plainName: String { "Session of " + Date().formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_GB"))) }

    /// Reports now and then instead of for every piece.
    private final class Meter: @unchecked Sendable {
        private var total = 0, told = 0
        func add(_ n: Int) -> Int? { total += n; guard total - told > 1 << 19 || told == 0 else { return nil }; told = total; return total }
    }

    // MARK: - CIFER Vault

    func connect() {
        connecting?.cancel()
        problem = nil
        withAnimation(.cifer()) { link = .asking }
        connecting = Task {
            do {
                let code = try await vault.ask()
                try Task.checkCancellation()
                withAnimation(.cifer()) { link = .code(code) }
                try await vault.wait(for: code)
                let rooms = try await vault.rooms()
                if rooms.count == 1 { await choose(rooms[0]) } else { withAnimation(.cifer()) { link = .rooms(rooms) } }
            } catch {
                guard !Task.isCancelled else { return }
                withAnimation(.cifer()) { link = .none }
                tell(error)
            }
        }
    }

    func cancelConnecting() {
        connecting?.cancel(); connecting = nil
        if case .code(let c) = link { Task { await vault.cancel(c) } }
        withAnimation(.cifer()) { link = .none }
    }

    func choose(_ room: Vault.Room) async {
        withAnimation(.cifer()) { link = .ready(room); place = room.canAdd ? .vault : .mac }
        saveLink()
        await lookInVault()
    }

    func disconnect() {
        withAnimation(.cifer()) { link = .none; remote = []; place = .mac }
        try? FileManager.default.removeItem(at: Self.linkFile)
        savedLink = false
        Task { await vault.disconnect() }
    }

    private func tokensChanged(_ s: Vault.Session?) {
        if s != nil { return saveLink() }
        guard connected != nil else { return }
        withAnimation(.cifer()) { link = .none; place = .mac }
        try? FileManager.default.removeItem(at: Self.linkFile)
        savedLink = false
    }

    /// The connection is kept like everything else: sealed, so it needs a touch to be used again.
    private func saveLink() {
        guard let room = connected, let s = vault.session, let to = try? recipient(), let d = try? JSONEncoder().encode(SavedLink(session: s, room: room)), let sealed = try? Age.seal(d, to: to) else { return }
        try? Self.write(sealed, Self.linkFile)
        savedLink = true
    }

    func lookInVault() async {
        guard let room = connected, dial != nil else { return }
        do {
            let found = try await vault.files(in: room.id, named: Card.vaultSearch)
            let known = shelf.ids
            var groups: [String: [(Int, Int, Vault.File)]] = [:]
            for f in found { if let p = Card.parse(vaultName: f.name), !known.contains(p.id) { groups[p.id, default: []].append((p.part, p.of, f)) } }
            let list = groups.map { id, all -> Remote in
                let s = all.sorted { $0.0 < $1.0 }
                return Remote(id: id, files: s.map(\.2), whole: s.map(\.0) == Array(1...s[0].1))
            }.sorted { $0.files[0].added > $1.files[0].added }
            withAnimation(.cifer()) { remote = list }
        } catch { tell(error) }
    }

    private func send(_ card: Card) async throws -> Card.Place {
        guard let room = connected else { throw Trouble.notConnected }
        let data = try Data(contentsOf: shelf.session(card.id), options: .mappedIfSafe)
        let count = max(1, (data.count + Vault.partSize - 1) / Vault.partSize)
        var there = Card.Place(room: room.id, roomName: room.name, files: [], names: [])
        work = .sending(0)
        do {
            for i in 0..<count {
                let piece = data.subdata(in: i * Vault.partSize..<min(data.count, (i + 1) * Vault.partSize)), name = Card.vaultName(card.id, part: i + 1, of: count)
                let id = try await vault.add(piece, named: name, to: room) { [weak self] p in
                    Task { @MainActor in if case .sending = self?.work { self?.work = .sending((Double(i) + p) / Double(count)) } }
                }
                there.files.append(id); there.names.append(name)
            }
        } catch {
            for (f, n) in zip(there.files, there.names) { try? await vault.trash(f, named: n, in: room) }
            throw error
        }
        return there
    }

    /// Brings the locked file back, still locked.
    private func fetch(_ id: String) async throws {
        let room: String, files: [String]
        if let p = cards.first(where: { $0.id == id })?.place { room = p.room; files = p.files } else if let r = remote.first(where: { $0.id == id }), let c = connected {
            guard r.whole else { throw Trouble.incomplete }
            room = c.id; files = r.files.map(\.id)
        } else { throw Vault.Failure.gone }
        guard connected != nil else { throw Trouble.notConnected }
        var all = Data()
        withAnimation(.cifer(0.3)) { work = .fetching(0) }
        for (i, f) in files.enumerated() {
            all += try await vault.download(f, from: room) { [weak self] p in
                Task { @MainActor in if case .fetching = self?.work { self?.work = .fetching((Double(i) + p) / Double(files.count)) } }
            }
        }
        try shelf.store(all, id)
    }

    // MARK: - Opening

    /// Unpacks a sealed session into a desktop. `online` waits until CIFER Vault can be reached, if it has to be.
    /// Returns whether browser tabs came back with it.
    @discardableResult func open(_ id: String, into d: Desktop, online: () async throws -> Void = {}) async throws -> Bool {
        problem = nil
        try await unlock(to: "open a sealed session")
        defer { withAnimation(.cifer(0.3)) { work = nil } }
        let visiting = !shelf.isHere(id)
        if visiting {
            withAnimation(.cifer(0.3)) { work = .waiting }
            try await online()
            try await fetch(id)
        }
        defer { if visiting { shelf.removeSession(id) } }
        withAnimation(.cifer(0.3)) { work = .opening }
        let keys = identities
        let url = shelf.session(id)
        // Read once from start to end first: a damaged session must not be half unpacked.
        let inside = try await Task.detached { try SessionReader.check(url, keys); return try SessionReader(url, keys).card }.value
        let r = try SessionReader(url, keys)
        let back = try await d.unpack { try r.next() }
        var card = cards.first { $0.id == id } ?? (inside?.id == id ? inside : nil) ?? Card(id: id, name: "Sealed session", parts: Part.allCases)
        if card.place == nil, let far = remote.first(where: { $0.id == id }), let room = connected {
            card.place = .init(room: room.id, roomName: room.name, files: far.files.map(\.id), names: far.files.map(\.name))
            try? shelf.put(card, to: keys[0].recipient)
            remote.removeAll { $0.id == id }
        }
        current = card; name = card.name; parts = Set(card.parts)
        place = card.place == nil ? .mac : visiting ? .vault : .both
        readShelf()
        await look(at: d)
        return back.tabs
    }

    func remove(_ c: Card) async {
        shelf.remove(c.id)
        if current?.id == c.id { current = nil }
        withAnimation(.cifer()) { cards.removeAll { $0.id == c.id }; onShelf = shelf.ids.count }
        guard let p = c.place, let room = connected, room.id == p.room, room.canManage else { return }
        for (f, n) in zip(p.files, p.names) { try? await vault.trash(f, named: n, in: room) }
    }

    // MARK: - The gateway's memory

    /// Tor's entry guards. Locked to this Mac by the Secure Enclave, without a touch, because every start needs them.
    func gatewayMemory() async -> Data? {
        guard let d = try? Data(contentsOf: Self.guardFile) else { return nil }
        return try? await Strongbox.open(d, reason: "")
    }
    func keepGatewayMemory(_ d: Data) {
        guard d.count > 1000, let box = try? Strongbox.close(d, touch: false) else { return }
        try? Self.write(box, Self.guardFile)
    }
}
