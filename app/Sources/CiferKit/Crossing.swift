import Foundation

/// A file in the desktop that a person could save on the Mac. The desktop says what it is called and how big it is, so none of this is certain.
public struct Offer: Equatable, Identifiable {
    /// Where the desktop finds it again. It is sent back there and used for nothing else.
    public let id: String
    /// Safe to draw, and safe as the name of a file on this Mac.
    public let name: String
    public let folder: String, bytes: Int

    init?(_ raw: Any) {
        guard let f = raw as? [String: Any], let path = f["path"] as? String, path.utf8.count < 1 << 14, let bytes = f["bytes"] as? Int, bytes >= 0 else { return nil }
        id = path
        name = Clean.fileName(f["name"] as? String ?? "")
        let place = Clean.text(f["folder"] as? String ?? "", max: 80)
        folder = place == "." ? "Home" : place
        self.bytes = bytes
    }
}

/// One file from one side to the other, because a person moved it. The Mac opens a wire for it and closes it again:
/// there is no folder that both can see, and nothing here that the desktop could start.
extension Desktop {
    /// Every file a person can see in the desktop, the newest first.
    public func files() async throws -> [Offer] {
        var known = Set<String>()
        return (try await ask("files")["files"] as? [Any] ?? []).prefix(1000).compactMap(Offer.init).filter { known.insert($0.id).inserted }
    }

    /// Copies one file of the Mac into the Vault folder, and returns what it is called there. Its name and what is in it cross.
    /// Where it lies on the Mac, its dates and its tags do not.
    @discardableResult
    public func bring(_ file: URL, patience: Double = 60, progress: @escaping (Double) -> Void = { _ in }) async throws -> String {
        let file = (try? URL(resolvingAliasFileAt: file, options: [.withoutUI, .withoutMounting])) ?? file
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { throw DesktopError.refused("Only a file can come in. Zip the folder first.") }
        guard let from = try? FileHandle(forReadingFrom: file), let size = try? Int(from.seekToEnd()), (try? from.seek(toOffset: 0)) != nil else { throw DesktopError.refused("macOS did not let ciferOS read that file.") }
        return try await alone(["do": "take", "name": Clean.fileName(file.lastPathComponent), "bytes": size], patience) { w in
            _ = try Self.answer(w)          // there is room for it
            let steps = Steps(size, progress)
            while steps.left > 0 {
                guard let d = try from.read(upToCount: min(steps.left, 1 << 20)), !d.isEmpty else { throw DesktopError.refused("The file changed while it was read. Try again.") }
                try w.write(d)
                steps.add(d.count)
            }
            return Clean.fileName(try Self.answer(w)["name"] as? String ?? "")
        }
    }

    /// Copies one file of the desktop to this place on the Mac, whole or not at all.
    public func save(_ offer: Offer, to place: URL, patience: Double = 60, progress: @escaping (Double) -> Void = { _ in }) async throws {
        // On its own disk macOS can make room by itself, and only the first number knows. For other disks it is zero.
        let v = try? place.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        guard offer.bytes < max(Int(v?.volumeAvailableCapacityForImportantUsage ?? 0), v?.volumeAvailableCapacity ?? .max) else { throw DesktopError.refused("There is not enough room for it on that disk.") }
        try await alone(["do": "give", "path": offer.id], patience) { w in try Self.receive(offer, from: w, on: { try Landing(at: place) }, progress) }
    }

    /// What comes has to be as big as what the person was shown. A desktop that was taken over could otherwise go on until the disk is full.
    nonisolated static func receive(_ offer: Offer, from w: Wire, on ground: () throws -> Landing, _ progress: @escaping (Double) -> Void = { _ in }) throws {
        guard try answer(w)["bytes"] as? Int == offer.bytes else { throw DesktopError.refused("This file has changed since. Choose it again.") }
        let landing = try ground(), steps = Steps(offer.bytes, progress)
        do {
            while steps.left > 0 {
                let d = try w.readSome(min(steps.left, 1 << 20))
                if d.isEmpty { throw WireError.closed }
                try landing.add(d)
                steps.add(d.count)
            }
            try landing.finish()
        } catch { landing.abandon(); throw error }
    }

    /// One order on a wire of its own. Giving up closes the wire, and that ends it on both sides.
    private func alone<T>(_ order: [String: Any], _ patience: Double, _ work: @escaping (Wire) throws -> T) async throws -> T {
        let raw = try JSONSerialization.data(withJSONObject: order) + Data([10])
        guard let w = try? await machine.connect(Port.agent) else { throw DesktopError.silent }
        w.setTimeout(patience)
        do {
            return try await withTaskCancellationHandler {
                try await Task.detached { defer { w.close() }; try w.write(raw); return try work(w) }.value
            } onCancel: { w.hangUp() }
        } catch let e as WireError {
            if Task.isCancelled { throw CancellationError() }
            if case .system(EAGAIN) = e { throw DesktopError.silent }
            throw DesktopError.refused("It did not arrive whole, so nothing of it was kept.")
        }
    }

    private nonisolated static func answer(_ w: Wire) throws -> [String: Any] {
        guard let a = Outside.object(Data(try w.readLine(max: 2000).utf8)) else { throw DesktopError.silent }
        if let e = a["error"] as? String { throw DesktopError.refused(Clean.text(e, max: 160)) }
        return a
    }

    /// How much is left, and a word about it at every hundredth of the way.
    private final class Steps {
        private let all: Int, tell: (Double) -> Void
        private(set) var left: Int
        private var told = 0
        init(_ all: Int, _ tell: @escaping (Double) -> Void) { self.all = all; left = all; self.tell = tell }
        func add(_ n: Int) {
            left -= n
            let now = Int(Double(all - left) / Double(all) * 100)
            if now > told { told = now; tell(Double(now) / 100) }
        }
    }
}

/// A file on its way to its place on the Mac. It is written out of sight on the same disk, and appears there when it is whole.
final class Landing {
    /// What macOS puts on a download. Programs that carry it are checked, and ask, before they run. It is written here by hand: Apple's own
    /// call also notes the app and the time, in a list that stays on the Mac when the file is long gone.
    static let mark = "0081;00000000;;"

    let folder: URL
    private let place: URL, half: URL, out: FileHandle

    init(at place: URL) throws {
        self.place = place
        folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: place.deletingLastPathComponent(), create: true)
        half = folder.appendingPathComponent("file")
        do {
            try Data().write(to: half, options: .withoutOverwriting)
            out = try FileHandle(forWritingTo: half)
            // Before the first byte, so there is never a moment without it.
            guard fsetxattr(out.fileDescriptor, "com.apple.quarantine", Self.mark, Self.mark.utf8.count, 0, 0) == 0 else { throw DesktopError.refused("That disk cannot mark a file as a download. Choose another place.") }
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    func add(_ d: Data) throws { try out.write(contentsOf: d) }

    func finish() throws {
        try out.synchronize()
        try out.close()
        guard rename(half.path, place.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        try? FileManager.default.removeItem(at: folder)
    }

    func abandon() { try? out.close(); try? FileManager.default.removeItem(at: folder) }
}
