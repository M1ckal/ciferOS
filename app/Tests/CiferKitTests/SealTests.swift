import XCTest
import CryptoKit
@testable import CiferKit

final class SealTests: XCTestCase {
    private func spec() throws -> [String] {
        try String(contentsOf: Bundle.module.url(forResource: "Vectors/age-spec", withExtension: "txt")!, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    /// The key pair printed in the age specification must come out the same here.
    func testMatchesTheKeysInTheSpecification() throws {
        let v = try spec(), i = try Age.Identity(text: v[0])
        XCTAssertEqual(i.recipient.text, v[1])
        XCTAssertEqual(i.text, v[0])
    }

    /// The specification's sample stanza must open with the specification's key.
    func testOpensTheStanzaInTheSpecification() throws {
        let v = try spec()
        let key = try Age.unwrap(.init(args: ["mlkem768x25519", v[2]], body: Age.unb64(v[3])!), with: Age.Identity(text: v[0]))
        XCTAssertEqual(key?.count, 16)
    }

    func testRoundTripAtEveryAwkwardSize() throws {
        let i = Phrase().identity
        for n in [0, 1, 15, 65535, 65536, 65537, 131072, 131073, 900_001] {
            let plain = Age.random(max(1, n)).prefix(n)
            XCTAssertEqual(try Age.open(Age.seal(Data(plain), to: i.recipient), with: i), Data(plain), "\(n) bytes")
        }
    }

    func testRefusesEveryKindOfChange() throws {
        let i = Phrase().identity, plain = Age.random(200_000)
        let sealed = try Age.seal(plain, to: i.recipient)
        let body = sealed.count - (200_000 + 4 * 16)
        for at in [30, 200, 1700, body - 3, body + 5, body + 65_560, sealed.count - 1] {
            var bad = sealed; bad[at] ^= 1
            XCTAssertThrowsError(try Age.open(bad, with: i), "byte \(at)")
        }
        XCTAssertThrowsError(try Age.open(sealed.dropLast(1), with: i))                       // one byte short
        XCTAssertThrowsError(try Age.open(sealed.prefix(body + 65_552), with: i))             // cut exactly between two pieces
        XCTAssertThrowsError(try Age.open(sealed + Data([0]), with: i))                       // something added
        var swapped = sealed.prefix(body); let p = 65_552
        swapped += sealed[(body + p)..<(body + 2 * p)] + sealed[body..<(body + p)] + sealed[(body + 2 * p)...]
        XCTAssertThrowsError(try Age.open(swapped, with: i))                                  // two pieces swapped
        XCTAssertThrowsError(try Age.open(sealed, with: Phrase().identity)) { XCTAssertEqual($0 as? Age.Failure, .wrongKey) }
    }

    func testTheSameSessionNeverLooksTheSame() throws {
        let i = Phrase().identity, d = Data("hello".utf8)
        XCTAssertNotEqual(try Age.seal(d, to: i.recipient), try Age.seal(d, to: i.recipient))
    }

    func testTheWordListIsTheOfficialOne() {
        let sum = SHA256.hash(data: Data((Phrase.list.joined(separator: "\n") + "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(sum, "2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda")
        XCTAssertEqual(Set(Phrase.list.map { $0.prefix(4) }).count, 2048)      // four letters are enough to tell them apart
    }

    /// Official BIP-39 vectors.
    func testPhraseVectors() throws {
        XCTAssertEqual(Phrase(entropy: Data(count: 16)).words.joined(separator: " "), "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about")
        XCTAssertEqual(Phrase(entropy: Data(repeating: 0x7f, count: 16)).words.joined(separator: " "), "legal winner thank year wave sausage worth useful legal winner thank yellow")
        XCTAssertEqual(Phrase(entropy: Data(repeating: 0xff, count: 16)).words.joined(separator: " "), "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong")
        // From the BIP's reference: the zero phrase without a passphrase.
        XCTAssertEqual(Phrase(entropy: Data(count: 16)).seed.map { String(format: "%02x", $0) }.joined(),
                       "5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc19a5ac40b389cd370d086206dec8aa6c43daea6690f20ad3d8d48b2d2ce9e38e4")
    }

    func testPhraseForgivesTypingButNotMistakes() throws {
        for _ in 0..<200 { let p = Phrase(); XCTAssertEqual(try Phrase(typed: p.words.joined(separator: " ")), p) }
        let p = try Phrase(typed: "1. Legal 2. WINNER thank  year\nwave saus wort usef legal winner thank yell")
        XCTAssertEqual(p.words.last, "yellow")
        XCTAssertThrowsError(try Phrase(typed: "legal winner thank year wave sausage worth useful legal winner thank legal")) { XCTAssertEqual($0 as? Phrase.Mistake, .checksum) }
        XCTAssertThrowsError(try Phrase(typed: "legal winner")) { XCTAssertEqual($0 as? Phrase.Mistake, .count(2)) }
        XCTAssertThrowsError(try Phrase(typed: "legal winner thank year wave sausage worth useful legal winner thank qwerty")) { XCTAssertEqual($0 as? Phrase.Mistake, .unknown("qwerty")) }
    }

    func testPaddingLeavesFewSizes() {
        var sizes = Set<Int>()
        for n in stride(from: 1, to: 60_000_000, by: 48_611) {
            let f = Padding.filler(after: n), total = n + f.count
            XCTAssertEqual(total, Padding.target(total)); XCTAssertTrue(f.isEmpty || f.count >= 8)
            if n > Padding.least { XCTAssertLessThan(Double(total) / Double(n), 1.13) }
            sizes.insert(total)
        }
        XCTAssertLessThanOrEqual(sizes.count, 8 * 8 + 1)   // eight doublings between 256 KB and 64 MB
    }

    /// A desktop that has been taken over once crashed the Mac's side with nothing but brackets.
    func testDeepOrOddlyWrittenJsonIsRefused() {
        XCTAssertEqual(Outside.object(Data(#"{"a":[{"b":"[[[[ \" {{{{"}]}"#.utf8))?.count, 1)
        for bad in [String(repeating: "[", count: 400_000), String(repeating: #"{"a":"#, count: 300), #"{"a":""# + String(repeating: "[", count: 30), ""] {
            XCTAssertNil(Outside.object(Data(bad.utf8)))
        }
        XCTAssertNil(Outside.object(#"{"a":1}"#.data(using: .utf16LittleEndian)!))
        XCTAssertFalse(Outside.isShallow((String(repeating: "\u{2200}[", count: 300)).data(using: .utf16LittleEndian)!))
    }

    /// Whoever has this Mac's public key can seal a card to it, so nothing on it is taken as it comes.
    func testAForgedCardCanNotNameAFileOrFoolTheEye() throws {
        var c = Card(name: "Trip", parts: [.files]); XCTAssertNotNil(Card.read(Data(c.frame.dropFirst(8))))
        for id in ["../../../x", "7F3A9C2", "7F3A9C2EE", "7f3a9c2e", ""] { XCTAssertNil(Card.read(Data(Card(id: id, name: "x", parts: []).frame.dropFirst(8))), id) }
        c.name = "Bank\u{202E}gnp.\u{0007}\nOK"; c.files = -4; c.sealed = .distantFuture
        let r = try XCTUnwrap(Card.read(Data(c.frame.dropFirst(8))))
        XCTAssertEqual(r.name, "Bank gnp. OK"); XCTAssertEqual(r.files, 0); XCTAssertLessThanOrEqual(r.sealed, Date())
    }

    func testCleanTextHasNoTricks() {
        XCTAssertEqual(Clean.text("a\u{202E}gpj.exe\u{0007}\nnext", max: 50), "a gpj.exe next")
        XCTAssertEqual(Clean.text(String(repeating: "x", count: 99), max: 10).count, 10)
    }
}
