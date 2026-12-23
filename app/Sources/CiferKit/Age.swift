import CryptoKit
import Foundation

/// Sealing, in the open `age` format (age-encryption.org/v1).
///
/// Nothing here is home-made cryptography: the key exchange is X-Wing (ML-KEM-768 with X25519),
/// which stays safe if either half is broken, by a quantum computer for instance. The content is
/// ChaCha20-Poly1305 in 64 KB pieces, so a cut, swapped or changed file does not open.
/// Any `age` tool from version 1.3 can open these files with the owner's key, without ciferOS.
public enum Age {
    public enum Failure: LocalizedError {
        case notAge, wrongKey, damaged
        public var errorDescription: String? {
            switch self {
            case .notAge: "This is not a sealed session."
            case .wrongKey: "This session was sealed with another key."
            case .damaged: "This sealed session is damaged or was changed. It was not opened."
            }
        }
    }

    static let suite = HPKE.Ciphersuite(kem: .XWingMLKEM768X25519, kdf: .HKDF_SHA256, aead: .chaChaPoly)
    static let info = Data("age-encryption.org/mlkem768x25519".utf8)
    static let chunk = 64 * 1024

    /// The public half. Whoever has it can seal, and nothing else.
    public struct Recipient: Equatable {
        let key: XWingMLKEM768X25519.PublicKey
        public init(raw: Data) throws { key = try .init(rawRepresentation: raw) }
        public init(text: String) throws {
            let (hrp, data) = try Bech32.decode(text)
            guard hrp == "age1pq" else { throw Failure.wrongKey }
            try self.init(raw: data)
        }
        init(_ k: XWingMLKEM768X25519.PublicKey) { key = k }
        public var raw: Data { key.rawRepresentation }
        public var text: String { Bech32.encode("age1pq", raw) }
        public static func == (a: Recipient, b: Recipient) -> Bool { a.raw == b.raw }
    }

    /// The secret half, 32 bytes. Made from the recovery words and nothing else.
    public struct Identity {
        public let seed: Data
        let key: XWingMLKEM768X25519.PrivateKey
        public init(seed: Data) throws { self.seed = seed; key = try .init(seedRepresentation: seed, publicKey: nil) }
        public init(text: String) throws {
            let (hrp, data) = try Bech32.decode(text.lowercased())
            guard hrp == "age-secret-key-pq-", data.count == 32 else { throw Failure.wrongKey }
            try self.init(seed: data)
        }
        public var recipient: Recipient { Recipient(key.publicKey) }
        public var text: String { Bech32.encode("age-secret-key-pq-", seed).uppercased() }
    }

    // MARK: - Header

    struct Stanza { let args: [String]; let body: Data }

    static func wrap(_ fileKey: Data, to r: Recipient) throws -> Stanza {
        var s = try HPKE.Sender(recipientKey: r.key, ciphersuite: suite, info: info)
        return Stanza(args: ["mlkem768x25519", b64(s.encapsulatedKey)], body: try s.seal(fileKey))
    }

    static func unwrap(_ s: Stanza, with i: Identity) throws -> Data? {
        guard s.args.first == "mlkem768x25519" else { return nil }
        guard s.args.count == 2, let enc = unb64(s.args[1]), enc.count == 1120, s.body.count == 32 else { throw Failure.damaged }
        guard var r = try? HPKE.Recipient(privateKey: i.key, ciphersuite: suite, info: info, encapsulatedKey: enc) else { return nil }
        return try? r.open(s.body)
    }

    static func header(_ stanzas: [Stanza], fileKey: Data) -> Data {
        var h = "age-encryption.org/v1\n"
        for s in stanzas {
            h += "-> " + s.args.joined(separator: " ") + "\n"
            var body = Substring(b64(s.body))
            while body.count >= 64 { h += body.prefix(64) + "\n"; body = body.dropFirst(64) }
            h += body + "\n"
        }
        h += "---"
        return Data((h + " " + b64(mac(Data(h.utf8), fileKey)) + "\n").utf8)
    }

    static func mac(_ header: Data, _ fileKey: Data) -> Data {
        let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: fileKey), salt: Data(), info: Data("header".utf8), outputByteCount: 32)
        return Data(HMAC<SHA256>.authenticationCode(for: header, using: k))
    }

    static func payloadKey(_ fileKey: Data, _ nonce: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: fileKey), salt: nonce, info: Data("payload".utf8), outputByteCount: 32)
    }

    static func nonce(_ counter: UInt64, last: Bool) -> ChaChaPoly.Nonce {
        var n = Data(count: 12)
        for i in 0..<8 { n[10 - i] = UInt8(truncatingIfNeeded: counter >> (8 * UInt64(i))) }
        n[11] = last ? 1 : 0
        return try! ChaChaPoly.Nonce(data: n)
    }

    static func random(_ n: Int) -> Data {
        var d = Data(count: n)
        precondition(d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) } == errSecSuccess)
        return d
    }

    static func b64(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "=", with: "") }
    static func unb64(_ s: String) -> Data? {
        guard !s.contains("="), let d = Data(base64Encoded: s + String(repeating: "=", count: (4 - s.count % 4) % 4)), b64(d) == s else { return nil }
        return d
    }

    // MARK: - Sealing and opening, piece by piece

    /// Takes plain bytes, gives sealed ones. Nothing plain is ever written anywhere.
    public final class Sealer {
        private let key: SymmetricKey, sink: (Data) throws -> Void
        private var pending = Data(), counter: UInt64 = 0, done = false
        public private(set) var taken = 0

        public init(to recipients: [Recipient], sink: @escaping (Data) throws -> Void) throws {
            let fileKey = Age.random(16), nonce = Age.random(16)
            key = Age.payloadKey(fileKey, nonce)
            self.sink = sink
            try sink(Age.header(try recipients.map { try Age.wrap(fileKey, to: $0) }, fileKey: fileKey) + nonce)
        }

        public func add(_ d: Data) throws {
            precondition(!done)
            pending.append(d)
            taken += d.count
            // The last piece is marked, so one full piece is always held back until more arrives.
            while pending.count > Age.chunk { try emit(pending.prefix(Age.chunk), last: false); pending = Data(pending.dropFirst(Age.chunk)) }
        }
        public func finish() throws { try emit(pending, last: true); pending = Data(); done = true }

        private func emit(_ d: Data, last: Bool) throws {
            let box = try ChaChaPoly.seal(d, using: key, nonce: Age.nonce(counter, last: last))
            counter += 1
            try sink(box.ciphertext + box.tag)
        }
    }

    /// Gives back plain bytes, one checked piece at a time. `next()` returns nil after the marked last piece.
    public final class Opener {
        private let source: (Int) throws -> Data, key: SymmetricKey
        private var held = Data(), counter: UInt64 = 0, ended = false

        /// `source(n)` returns up to n bytes, and nothing at the end.
        public convenience init(_ identity: Identity, source: @escaping (Int) throws -> Data) throws { try self.init([identity], source: source) }
        /// Any of these keys will do.
        public init(_ identities: [Identity], source: @escaping (Int) throws -> Data) throws {
            self.source = source
            var raw = Data()
            func line() throws -> String {
                while true {
                    if let cut = raw.firstIndex(of: 10) {
                        let l = String(decoding: raw[raw.startIndex..<cut], as: UTF8.self)
                        head.append(raw[raw.startIndex...cut]); raw = Data(raw[raw.index(after: cut)...])
                        return l
                    }
                    let more = try source(4096)
                    guard !more.isEmpty, raw.count + head.count < 1 << 17 else { throw Failure.notAge }
                    raw.append(more)
                }
            }
            var head = Data()
            guard try line() == "age-encryption.org/v1" else { throw Failure.notAge }
            var stanzas: [Stanza] = [], fileKey: Data?
            while true {
                let before = head.count, l = try line()
                if l.hasPrefix("-> ") {
                    var body = ""
                    while true { let b = try line(); body += b; if b.count < 64 { break }; if b.count > 64 { throw Failure.damaged } }
                    guard let d = Age.unb64(body) else { throw Failure.damaged }
                    stanzas.append(Stanza(args: l.dropFirst(3).split(separator: " ", omittingEmptySubsequences: false).map(String.init), body: d))
                } else if l.hasPrefix("--- ") {
                    for s in stanzas { for i in identities where fileKey == nil { fileKey = try Age.unwrap(s, with: i) } }
                    guard let fileKey, fileKey.count == 16 else { throw Failure.wrongKey }
                    guard let given = Age.unb64(String(l.dropFirst(4))),
                          HMAC<SHA256>.isValidAuthenticationCode(given, authenticating: head.prefix(before) + Data("---".utf8),
                              using: HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: fileKey), salt: Data(), info: Data("header".utf8), outputByteCount: 32))
                    else { throw Failure.damaged }
                    break
                } else { throw Failure.notAge }
            }
            held = raw
            while held.count < 16 { let m = try source(4096); if m.isEmpty { throw Failure.damaged }; held.append(m) }
            key = Age.payloadKey(fileKey!, Data(held.prefix(16)))
            held = Data(held.dropFirst(16))
        }

        public func next() throws -> Data? {
            if ended { return nil }
            let full = Age.chunk + 16
            while held.count <= full { let m = try source(1 << 18); if m.isEmpty { break }; held.append(m) }
            let last = held.count <= full
            let piece = Data(held.prefix(full))
            held = Data(held.dropFirst(piece.count))
            guard piece.count >= 16, let box = try? ChaChaPoly.SealedBox(nonce: Age.nonce(counter, last: last), ciphertext: piece.dropLast(16), tag: piece.suffix(16)),
                  let plain = try? ChaChaPoly.open(box, using: key) else { throw Failure.damaged }
            if last && plain.isEmpty && counter > 0 { throw Failure.damaged }
            counter += 1
            ended = last
            return plain
        }
    }

    public static func seal(_ d: Data, to r: Recipient) throws -> Data {
        var out = Data()
        let s = try Sealer(to: [r]) { out.append($0) }
        try s.add(d); try s.finish()
        return out
    }
    public static func open(_ d: Data, with i: Identity) throws -> Data { try open(d, with: [i]) }
    public static func open(_ d: Data, with i: [Identity]) throws -> Data {
        var at = d.startIndex, out = Data()
        let o = try Opener(i) { n in let end = min(d.endIndex, at + n); defer { at = end }; return Data(d[at..<end]) }
        while let p = try o.next() { out.append(p) }
        return out
    }
}

/// Hides the exact size of a session. There are only eight sizes between one doubling and the next,
/// and none below 256 KB, which costs at most 12.5 %. The filler is a zstd "skippable frame", so
/// ordinary tools step over it.
public enum Padding {
    static let least = 256 * 1024
    static func target(_ n: Int) -> Int {
        guard n > least else { return least }
        let e = Int.bitWidth - 1 - n.leadingZeroBitCount
        let mask = (1 << (e - 3)) - 1
        return (n + mask) & ~mask
    }
    /// What to append to `n` bytes of zstd so that the total is one of the few allowed sizes.
    static func filler(after n: Int) -> Data {
        var t = target(n)
        while t - n < 8 { if t == n { return Data() }; t = target(t + 1) }
        let body = t - n - 8
        var d = Data([0x50, 0x2A, 0x4D, 0x18])
        withUnsafeBytes(of: UInt32(body).littleEndian) { d.append(contentsOf: $0) }
        return d + Data(count: body)
    }
}

enum Bech32 {
    private static let letters = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
    private static func polymod(_ v: [UInt8]) -> UInt32 {
        let g: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        var c: UInt32 = 1
        for x in v { let t = c >> 25; c = (c & 0x1ffffff) << 5 ^ UInt32(x); for i in 0..<5 where (t >> i) & 1 == 1 { c ^= g[i] } }
        return c
    }
    private static func expand(_ h: String) -> [UInt8] { h.utf8.map { $0 >> 5 } + [0] + h.utf8.map { $0 & 31 } }
    private static func regroup(_ d: [UInt8], _ from: Int, _ to: Int, pad: Bool) -> [UInt8]? {
        var acc = 0, bits = 0, out: [UInt8] = []
        for b in d { acc = (acc << from | Int(b)) & 0xffffff; bits += from; while bits >= to { bits -= to; out.append(UInt8(acc >> bits & ((1 << to) - 1))) } }
        if pad { if bits > 0 { out.append(UInt8(acc << (to - bits) & ((1 << to) - 1))) } } else if bits >= from || acc << (to - bits) & ((1 << to) - 1) != 0 { return nil }
        return out
    }
    static func encode(_ hrp: String, _ data: Data) -> String {
        let v = regroup(Array(data), 8, 5, pad: true)!
        let m = polymod(expand(hrp) + v + [0, 0, 0, 0, 0, 0]) ^ 1
        return hrp + "1" + String((v + (0..<6).map { UInt8(m >> (5 * (5 - UInt32($0))) & 31) }).map { letters[Int($0)] })
    }
    static func decode(_ s: String) throws -> (String, Data) {
        guard let cut = s.lastIndex(of: "1"), s == s.lowercased() else { throw Age.Failure.wrongKey }
        let hrp = String(s[..<cut]), v = try s[s.index(after: cut)...].map { c -> UInt8 in
            guard let i = letters.firstIndex(of: c) else { throw Age.Failure.wrongKey }
            return UInt8(i)
        }
        guard v.count >= 6, polymod(expand(hrp) + v) == 1, let d = regroup(Array(v.dropLast(6)), 5, 8, pad: false) else { throw Age.Failure.wrongKey }
        return (hrp, Data(d))
    }
}
