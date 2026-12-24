import XCTest
@testable import CiferKit

/// One file crosses from the desktop to the Mac, and the desktop lies.
final class CrossingTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ciferos-crossing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func offer(_ bytes: Any, _ name: String = "scan.pdf") -> Offer? { Offer(["path": "x", "name": name, "folder": "Vault", "bytes": bytes]) }
    /// Everything the Mac was left with: in the folder, and in the ones where files waited until they were whole.
    private func left() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() + landings.filter { FileManager.default.fileExists(atPath: $0.folder.path) }.map { "half in " + $0.folder.path }
    }
    private var landings: [Landing] = []
    /// The desktop says `first`, sends `bytes` and hangs up.
    private func land(_ o: Offer, _ first: String, _ bytes: Data, at name: String = "scan.pdf", hangUp: Bool = true) throws {
        var f: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &f), 0)
        let mac = Wire(owning: f[0]), desktop = Wire(owning: f[1])
        mac.setTimeout(1)
        Thread.detachNewThread { try? desktop.write(first + "\n"); try? desktop.write(bytes); if hangUp { desktop.close() } else { Thread.sleep(forTimeInterval: 3) } }
        defer { mac.close() }
        try Desktop.receive(o, from: mac, on: { try ground(name) })
    }
    private func ground(_ name: String) throws -> Landing { landings.append(try Landing(at: folder.appendingPathComponent(name))); return landings.last! }

    func testNamesFromTheOtherSideAreOnlyNames() {
        for (said, name) in [
            "scan.pdf": "scan.pdf", "Plan für Léna.odt": "Plan für Léna.odt", "../../.ssh/authorized_keys": "authorized_keys", "/etc/passwd": "passwd", ".zshrc": "zshrc", "...": "File", "": "File", "/": "File", "..": "File",
            "a:b.txt": "a-b.txt", "holiday\u{202E}gpj.app": "holiday gpj.app", "two\nlines\u{0}.txt": "two lines .txt", "invoice.pdf\(String(repeating: " ", count: 90)).command": "invoice.pdf .command", "\u{200B}.hidden": "hidden",
            "archive.tar.gz": "archive.tar.gz", "no ending": "no ending", "e\u{301}.txt": "\u{E9}.txt",
        ] { XCTAssertEqual(Clean.fileName(said), name, said.debugDescription) }
        let long = Clean.fileName(String(repeating: "語", count: 80) + ".pdf")
        XCTAssertTrue(long.hasSuffix("語.pdf") && long.utf8.count <= 200, long)
        XCTAssertLessThanOrEqual(Clean.fileName("a." + String(repeating: "b", count: 250)).utf8.count, 200)
        XCTAssertLessThanOrEqual(Clean.fileName(String(repeating: "👩‍👩‍👧‍👦", count: 200)).utf8.count, 200)
    }

    func testOnlyBelievesWhatCanBeTrue() {
        XCTAssertEqual(offer(5)?.bytes, 5); XCTAssertEqual(offer(0)?.bytes, 0)
        for bad in [-1, 1.5, "5", NSNull(), 1e30] as [Any] { XCTAssertNil(offer(bad), "\(bad)") }
        XCTAssertNil(Offer(["name": "a", "bytes": 1])); XCTAssertNil(Offer(5)); XCTAssertNil(Offer(["path": String(repeating: "x", count: 20000), "bytes": 1]))
        XCTAssertEqual(Offer(["path": "x", "bytes": 1, "folder": "."])?.folder, "Home")
        // A name as long as a book costs no more than a name.
        let book = String(repeating: "W", count: 12_000_000), t = Date()
        XCTAssertLessThanOrEqual(offer(1, book)?.name.count ?? 0, 200); XCTAssertLessThan(Date().timeIntervalSince(t), 0.1)
    }

    func testAFileArrivesWholeAndMarked() throws {
        let bytes = Data((0..<3_000_001).map { UInt8(truncatingIfNeeded: $0 &* 31) }), place = folder.appendingPathComponent("scan.pdf")
        var parts: [Double] = []
        try "older".write(to: place, atomically: true, encoding: .utf8)
        try land(XCTUnwrap(offer(bytes.count)), "{\"ok\":true,\"bytes\":\(bytes.count)}", bytes)
        XCTAssertEqual(try Data(contentsOf: place), bytes)
        var mark = [CChar](repeating: 0, count: 200)
        XCTAssertGreaterThan(getxattr(place.path, "com.apple.quarantine", &mark, 199, 0, 0), 0)
        XCTAssertEqual(String(cString: mark), "0081;00000000;;", "no app and no time in it")
        XCTAssertNotNil(try (place as NSURL).resourceValues(forKeys: [.quarantinePropertiesKey])[.quarantinePropertiesKey], "macOS has to see a download")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: place.path)[.posixPermissions] as? Int, 0o644, "never a program")
        // Whatever follows is not part of it.
        try land(XCTUnwrap(offer(4)), #"{"ok":true,"bytes":4}"#, Data(repeating: 65, count: 5_000_000), at: "more", hangUp: false)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("more")), Data("AAAA".utf8))
        try land(XCTUnwrap(offer(0)), #"{"ok":true,"bytes":0}"#, Data(), at: "empty")
        XCTAssertEqual(try left(), ["empty", "more", "scan.pdf"])
        var f: [Int32] = [0, 0]; socketpair(AF_UNIX, SOCK_STREAM, 0, &f)
        let mac = Wire(owning: f[0]), desktop = Wire(owning: f[1])
        Thread.detachNewThread { try? desktop.write("{\"ok\":true,\"bytes\":\(bytes.count)}\n"); try? desktop.write(bytes) }
        try Desktop.receive(XCTUnwrap(offer(bytes.count)), from: mac, on: { try ground("scan.pdf") }) { parts.append($0) }
        XCTAssertEqual(parts, parts.sorted()); XCTAssertEqual(parts.last, 1); XCTAssertLessThanOrEqual(parts.count, 100)
    }

    /// Too little, another size, no size, an endless answer, or silence: the Mac keeps what it had and nothing else.
    func testALyingDesktopLeavesNothing() throws {
        let place = folder.appendingPathComponent("scan.pdf")
        try "older".write(to: place, atomically: true, encoding: .utf8)
        let ten = try XCTUnwrap(offer(10)), five = Data(repeating: 1, count: 5), plenty = Data(repeating: 1, count: 50)
        for (first, bytes, hangUp) in [(#"{"ok":true,"bytes":10}"#, five, true), (#"{"ok":true,"bytes":10}"#, five, false), (#"{"ok":true,"bytes":11}"#, plenty, true), (#"{"ok":true,"bytes":-10}"#, plenty, true),
                                       (#"{"ok":true}"#, plenty, true), (#"{"error":"no\u202e"}"#, plenty, true), ("[10]", plenty, true), (String(repeating: "x", count: 5000), plenty, true), ("", plenty, true)] {
            XCTAssertThrowsError(try land(ten, first, bytes, hangUp: hangUp), first)
            XCTAssertEqual(try left(), ["scan.pdf"], first)
            XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "older", first)
        }
        // A place where nothing can be put.
        XCTAssertThrowsError(try land(XCTUnwrap(offer(5)), #"{"ok":true,"bytes":5}"#, five, at: "no/such/folder"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("taken"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try land(XCTUnwrap(offer(5)), #"{"ok":true,"bytes":5}"#, five, at: "taken"))
        XCTAssertEqual(try left(), ["scan.pdf", "taken"])
        XCTAssertEqual(landings.count, 3, "for the two that began well, and the last one")
    }
}
