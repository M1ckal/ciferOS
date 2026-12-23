import CommonCrypto
import CryptoKit
import Foundation

/// Twelve ordinary words that are the key to everything sealed. Standard BIP-39, so they can be
/// checked, and turned back into the key, with tools that have nothing to do with ciferOS.
public struct Phrase: Equatable {
    public enum Mistake: LocalizedError, Equatable {
        case count(Int), unknown(String), checksum
        public var errorDescription: String? {
            switch self {
            case .count(let n): "There are twelve words. You wrote \(n)."
            case .unknown(let w): "“\(w)” is not one of the words."
            case .checksum: "These words do not belong together. Check their order and spelling."
            }
        }
    }
    public let words: [String]

    /// Every word starts with four letters no other word starts with.
    public static let list: [String] = bip39Words.split { $0 == " " || $0 == "\n" }.map(String.init)

    public init() { self.init(entropy: Age.random(16)) }

    init(entropy: Data) {
        precondition(entropy.count == 16 && Self.list.count == 2048)
        let bits = Array(entropy) + [SHA256.hash(data: entropy).first(where: { _ in true })!]
        words = (0..<12).map { i in
            let v = (0..<11).reduce(0) { a, b in let p = i * 11 + b; return a << 1 | Int(bits[p / 8] >> (7 - p % 8) & 1) }
            return Self.list[v]
        }
    }

    /// Accepts capitals, extra spaces, numbers in front, and the first four letters of a word.
    public init(typed: String) throws {
        let given = typed.lowercased().split { !$0.isLetter }.map(String.init)
        guard given.count == 12 else { throw Mistake.count(given.count) }
        var full: [String] = [], bits: [UInt8] = []
        for w in given {
            guard let i = Self.list.firstIndex(of: w) ?? (w.count >= 4 ? Self.list.firstIndex { $0.hasPrefix(w) } : nil) else { throw Mistake.unknown(w) }
            full.append(Self.list[i])
            bits += (0..<11).map { UInt8(i >> (10 - $0) & 1) }
        }
        let entropy = Data((0..<16).map { b in (0..<8).reduce(0) { $0 << 1 | bits[b * 8 + $1] } })
        let check = bits[128..<132].reduce(0) { $0 << 1 | $1 }
        guard SHA256.hash(data: entropy).first(where: { _ in true })! >> 4 == check else { throw Mistake.checksum }
        words = full
    }

    /// BIP-39's own seed. Its first half is the age key.
    public var seed: Data {
        let p = Array(words.joined(separator: " ").utf8), salt = Array("mnemonic".utf8)
        var out = [UInt8](repeating: 0, count: 64)
        let r = p.withUnsafeBufferPointer { b in
            b.withMemoryRebound(to: Int8.self) { CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), $0.baseAddress, $0.count, salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), 2048, &out, 64) }
        }
        precondition(r == kCCSuccess)
        return Data(out)
    }
    public var identity: Age.Identity { try! Age.Identity(seed: seed.prefix(32)) }
}
