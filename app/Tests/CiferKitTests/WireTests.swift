import XCTest
@testable import CiferKit

final class WireTests: XCTestCase {
    func pair() -> (Wire, Wire) {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        return (Wire(owning: fds[0]), Wire(owning: fds[1]))
    }
    func testLineLeavesTheRestUntouched() throws {
        let (a, b) = pair()
        try a.write("hello\r\nrest")
        XCTAssertEqual(try b.readLine(), "hello")
        XCTAssertEqual(try b.readExactly(4), Data("rest".utf8))
    }
    /// Bridge lines as they arrive in a mail, and what must not reach Tor's settings.
    func testReadsBridgeLines() {
        let f = "2B280B23E1107BB62ABFC40DDCC8824814F80A72"
        let good = """
          Bridge obfs4 192.95.36.142:443 \(f) cert=qUVQ0srL1JI/vO6V6m/24anYXiJD3QP2HgzUKQtQ7GRqqUvs7P+tG43RtAqdhLOALP7DJQ iat-mode=1

        # two more from a friend
        snowflake 192.0.2.3:80 \(f) fingerprint=\(f) url=https://broker.example/ fronts=a.example,b.example ice=stun:stun.example:3478,stun:stun2.example:3478 utls-imitate=hellorandomizedalpn
        webtunnel [2001:db8:1::2]:443 \(f) url=https://example.org/p~a/th?x=1&y=%20 ver=0.0.1
        bridge 85.31.186.98:443 \(f)
        vanilla 85.31.186.98:443
        """
        let r = Bridges.read(good)
        XCTAssertNil(r.strange); XCTAssertEqual(r.lines.count, 5)
        XCTAssertTrue(r.lines[0].hasPrefix("obfs4 192.")); XCTAssertEqual(r.lines[4], "85.31.186.98:443")
        for bad in ["hello", "obfs4 example.org:443", "http 1.2.3.4:80", "obfs4 1.2.3.4:443 \"x", "1.2.3.4:443 \\", "1.2.3.4:443 #x", "1.2.3.4:443 $(id)", "obfs5 1.2.3.4:443"] {
            XCTAssertNotNil(Bridges.read(bad).strange, bad)
        }
        XCTAssertTrue(Bridges.read("  \n\n").lines.isEmpty)
    }

    func testTellsWhenItIsTimeToUpdate() throws {
        let now = try Date("2026-12-24T09:00:00Z", strategy: .iso8601)
        for (day, said) in ["2026-12-24": nil, "2026-12-11": nil, "2026-12-10": "2 weeks", "2026-11-18": "5 weeks", "2026-10-23": "8 weeks", "2026-10-22": "2 months", "2025-12-24": "12 months",
                            "2027-03-01": nil, "": nil, "yesterday": nil, "2026-13-40": nil] as [String: String?] { XCTAssertEqual(Upkeep.due(since: day, now: now), said, day) }
        XCTAssertNil(Upkeep.due(since: nil, now: now))
    }

    func testClosedWireThrows() throws {
        let (a, b) = pair()
        a.close()
        XCTAssertThrowsError(try b.readExactly(1))
    }

    /// macOS stops a machine that holds about 250 wires, so the switchboard never carries more than its share.
    @MainActor
    func testCarriesNoMoreThanItsShareAndNothingWhileCut() async throws {
        func pair() -> (Wire, Wire) { var f: [Int32] = [0, 0]; socketpair(AF_UNIX, SOCK_STREAM, 0, &f); return (Wire(owning: f[0]), Wire(owning: f[1])) }
        let board = Switchboard()
        var far: [Wire] = [], peak = 0, now = 0
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<(Switchboard.most + 60) {
                let (a, b) = pair(); far.append(a)
                g.addTask { @MainActor in
                    await board.carry(b) { now += 1; peak = max(peak, now); try await Task.sleep(for: .milliseconds(3)); now -= 1; let (c, d) = pair(); far.append(c); return d }
                }
            }
        }
        XCTAssertEqual(board.traffic.open, Switchboard.most)
        XCTAssertLessThanOrEqual(peak, 16)
        board.cut = true
        XCTAssertEqual(board.traffic.open, 0)
        var asked = false
        await board.carry(pair().1) { asked = true; return pair().0 }
        XCTAssertFalse(asked, "a cut line must not even knock at the gateway")
        board.cut = false
        let (a, b) = pair(), (c, d) = pair()
        await board.carry(b) { d }
        try a.write(Data("hello".utf8)); XCTAssertEqual(try c.readExactly(5), Data("hello".utf8))
    }
}
