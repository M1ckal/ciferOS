import Foundation
import CiferKit

/// The way back to your things if ciferOS were gone. Recovery words are read from a file or typed,
/// never given on the command line, where other programs could see them.
///   ciferctl words                       twelve new words
///   ciferctl key                         words on standard input, prints the age key pair
///   ciferctl open session.age > out      words on standard input
///   ciferctl seal <recipient file> < in > out
///   ciferctl session <recipient file> <folder> < in.tar.zst    a whole session, the way the app writes it
enum Seal {
    static func words() throws -> Phrase {
        if isatty(STDIN_FILENO) == 1 { FileHandle.standardError.write(Data("Recovery words: ".utf8)) }
        return try Phrase(typed: readLine() ?? "")
    }
    static func run(_ verb: String, _ args: [String]) throws {
        switch verb {
        case "words": print(Phrase().words.joined(separator: " "))
        case "key":
            let i = try words().identity
            print("# public key: \(i.recipient.text)\n\(i.text)")
        case "open":
            let f = try FileHandle(forReadingFrom: URL(fileURLWithPath: args[0]))
            let o = try Age.Opener(try words().identity) { try f.read(upToCount: $0) ?? Data() }
            while let p = try o.next() { try FileHandle.standardOutput.write(contentsOf: p) }
        case "seal":
            let text = try String(contentsOfFile: args[0], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            let s = try Age.Sealer(to: [try .init(text: text)]) { try FileHandle.standardOutput.write(contentsOf: $0) }
            while let d = try FileHandle.standardInput.read(upToCount: 1 << 18), !d.isEmpty { try s.add(d) }
            try s.finish()
        case "session":
            let to = try Age.Recipient(text: String(contentsOfFile: args[0], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
            let card = Card(name: "From the command line", parts: [.files]), w = try SessionWriter(card, to: to, on: Shelf(folder: URL(fileURLWithPath: args[1])))
            while let d = try FileHandle.standardInput.read(upToCount: 1 << 18), !d.isEmpty { try w.add(d) }
            try w.finish()
            print(card.id)
        default: break
        }
    }
}
