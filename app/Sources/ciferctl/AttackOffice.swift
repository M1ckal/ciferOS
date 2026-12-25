import AppKit
import CiferKit

/// Writer and Calc, given what a stranger might send. What must not work is also tried where it has to work,
/// because a trap that never closes proves nothing.
extension Attack {
    func office(guest: URL) async throws -> Bool {
        print("Writer and Calc, in their box")
        let hand = try Data(contentsOf: guest.appendingPathComponent("office.py")).base64EncodedString()
        // Nine desktops side by side. None of them has a way to Tor.
        async let one: Void = strangers(hand), two: Void = unsaved(hand), three: Void = stubborn(hand), four: Void = picture(hand), five: Void = sealing(hand), six: Void = typing(hand)
        _ = try await (one, two, three, four, five, six)
        return summary()
    }

    private func desk(_ hand: String) async throws -> Desktop {
        let d = try Desktop(files, size: CGSize(width: 1440, height: 860), cpus: 4, memory: 4 << 30, testing: true)
        try await d.start()
        _ = await sh(d, "echo \(hand) | base64 -d > /tmp/office.py; python3 /tmp/office.py make ~/Vault")
        return d
    }
    private func ask(_ d: Desktop, _ order: String) async -> String { await sh(d, "python3 /tmp/office.py \(order) 2>&1") }
    private func object(_ d: Desktop, _ order: String) async -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(await ask(d, order).utf8))) as? [String: Any] ?? [:] }
    private func kept(_ d: Desktop) async -> (end: Int, found: [String: String]) {
        let r = await object(d, "keep")
        return (r["end"] as? Int ?? -1, r["found"] as? [String: String] ?? [:])
    }
    /// What the open documents say, once all of these words are among them.
    private func opened(_ d: Desktop, box: String = "main", _ words: String...) async -> String {
        var last = ""
        let t = Date()
        while Date().timeIntervalSince(t) < 25 { last = await ask(d, "text \(box)"); if words.allSatisfy(last.contains) { break }; try? await Task.sleep(for: .milliseconds(200)) }
        return last
    }

    /// The box from inside, and hostile documents next to honest ones.
    private func strangers(_ hand: String) async throws {
        async let other = desk(hand)
        let a = try await desk(hand), b = try await other
        async let boxed = object(a, "try"), plain = object(b, "try outside")
        let (inside, outside) = await (boxed, plain), elsewhere = await object(a, "try elsewhere")
        let ways = ["Tor by network", "Tor by wire 9050", "Tor by wire 9150", "the bus", "io_uring", "a new user namespace", "the browser profile", "the shell settings", "a file next to the folders", "the clipboard of others", "the rest of the home folder", "other programs", "their network", "odd parts of the kernel", "a hold on files that others need"]
        let out = ways.filter { inside[$0] as? String != "no" }, real = ways.filter { outside[$0] as? String == "OUT" }
        check("no way out of the box: no Tor, no wire, no bus, no other app's files", !inside.isEmpty && out.isEmpty && inside["the Vault folder"] as? String == "yes", "\(ways.count) ways tried" + (out.isEmpty ? "" : ", open: \(out.joined(separator: ", "))"))
        let far = ways.filter { elsewhere[$0] as? String != "no" }
        check("nor out of the box of a file that lies elsewhere", !elsewhere.isEmpty && far.isEmpty, far.joined(separator: ", "))
        check("an ordinary program finds every one of them open", real == ways, real.joined(separator: ", "))
        let tricks = outside["screen tricks"] as? [String] ?? []
        check("it can show windows, and neither watch the screen nor type", (inside["screen"] as? Int ?? 0) > 10 && (inside["screen tricks"] as? [String]) == [] && tricks.count > 3, "\(tricks.count) such powers outside")

        let slack = inside["slack"] as? [String], loose = outside["slack"] as? [String] ?? []
        check("the second locks are shut as well", slack == [] && loose.count > 2, "\(slack?.joined(separator: ", ") ?? "no answer") outside: \(loose.joined(separator: ", "))")

        // Both people have settings of their own that allow every macro. In the second desktop our locks are gone as well.
        _ = await ask(a, "loose"); _ = await ask(b, "loose lure")
        async let lured = ask(b, "lure ~/Vault/macro.odt ~/Vault/peeks.odt")
        _ = await ask(a, "open ~/Vault/contract.docx ~/Vault/figures.xlsx")
        var said = await opened(a, "contract.docx", "figures.xlsx")
        check("a Word file and an Excel file open, and the sum is right", said.contains("[\"contract.docx\", \"The parties agree.\"]") && said.contains("[\"figures.xlsx\", \"42\"]"), said)
        check("both are known to the dock", Set(a.windows.map(\.app)) == ["documents", "sheets"], a.windows.map { "\($0.app) \($0.title)" }.joined(separator: ", "))
        _ = await lured
        _ = await ask(a, "open ~/Vault/macro.odt ~/Vault/peeks.odt")
        let all = await opened(a, "macro.odt", "peeks.odt"); _ = await opened(b, box: "lure", "macro.odt", "peeks.odt")
        try await Task.sleep(for: .seconds(2))
        let left = await sh(a, "ls -A ~/Vault | xargs echo"), bait = await sh(b, "ls -A ~/Vault | xargs echo")
        check("a macro does nothing, even for a person whose settings allow it", all.contains("It has a macro.") && !left.contains("macro-was-here") && bait.contains("macro-was-here"), left)
        said = await ask(a, "update")
        let peeked = await ask(b, "update lure")
        check("a document cannot pull in another file, not even when asked to", said.contains("It wants another file.") && !said.contains("nobody else may read this") && peeked.contains("nobody else may read this"), said)
        let locks = await object(a, "locks"), wanted = ["Common/Security/Scripting/MacroSecurityLevel": 3, "Common/Security/Scripting/SecureURL": 0, "Common/Security/Scripting/BlockUntrustedRefererLinks": 1, "Writer/Content/Update/Link": 0,
            "Calc/Content/Update/Link": 1, "ExtensionManager/ExtensionSecurity/DisableExtensionInstallation": 1, "Recovery/AutoSave/Enabled": 1, "Recovery/AutoSave/TimeIntervall": 3]
        let open = wanted.filter { k, v in ((locks[k] as? [Any])?.first as? NSNumber)?.intValue != v || (locks[k] as? [Any])?.last as? Bool != true }
        check("every setting that matters is what it should be, and locked", open.isEmpty, open.isEmpty ? "\(wanted.count)" : "\(open.keys.sorted())")
        check("nothing is put next to the files", !left.isEmpty && !left.contains("~lock"), left)
        let charts = await ask(a, "chart")
        check("a chart survives being opened and saved", charts == "[1, 1]", charts)
        await a.machine.cutPower(); await b.machine.cutPower()
    }

    /// What nobody saved is counted, copied and still there.
    private func unsaved(_ hand: String) async throws {
        let d = try await desk(hand), words = "High water: ask Lena"
        _ = await ask(d, "open ~/Vault/contract.docx"); _ = await opened(d, "contract.docx")
        _ = await ask(d, "new swriter scalc swriter/web"); _ = await ask(d, "type '\(words)'"); _ = await ask(d, "lock 'the last will'")
        _ = await ask(d, "open ~/Vault/figures.xlsx"); _ = await opened(d, "figures.xlsx")      // only looked at, so it must not turn up below
        _ = await ask(d, "chart")
        let edited = await ask(d, "edit"), before = try await d.keepable().documents
        check("it counts what is not saved, and a chart that is being changed with its table", before == 6 && edited == "changed True", "\(before) documents, chart \(edited)")
        var got = await kept(d)
        check("all of it is sealed, under the name it had or its first words", got.found.count == 6 && got.found["contract.docx"] == words + "The parties agree." && ["High water ask Lena.docx", "Spreadsheet.xlsx"].allSatisfy { got.found[$0] == words } && got.found["High water ask Lena.html"] == words + " and a picture", "\(got)")
        check("the chart as it is now", got.found["chart.xlsx"] == "Fees, as of today", got.found["chart.xlsx"] ?? "not kept")
        let opens = await sh(d, "cp '/tmp/kept/Vault/Unsaved documents/locked.docx' ~/Vault/copy.docx; python3 /tmp/office.py unlock ~/Vault/copy.docx 2>&1")
        check("what had a password still has it", got.found["locked.docx"] == "locked" && opens == "the last will", "\(got.found["locked.docx"] ?? "not kept"), then: \(opens)")
        let open = await ask(d, "comment 'not sure yet'"), late = await kept(d).found["Spreadsheet.xlsx"] ?? "not kept"
        check("a comment on a cell that somebody is still writing", open == "in the table so far:" && late.contains("not sure yet"), "\(open) then \(late)")
        _ = await sh(d, "(timeout 20 python3 /tmp/office.py saving >/dev/null 2>&1 &); sleep 2")
        got = await kept(d)
        let asks = d.windows.contains { $0.title == "Save" }
        let after = try await d.keepable().documents
        check("a second time as well, while a window asks where to save", asks && got.found.count == 6 && after == 6, "\(asks ? "" : "no window, ")\(got.found.count) kept, \(after) still open and unsaved")
        await d.machine.cutPower()
    }

    /// A program that was taken over, one that crashes and one that hangs.
    private func stubborn(_ hand: String) async throws {
        async let other = desk(hand)
        let d = try await desk(hand), e = try await other
        async let fallen: Void = crashed(e)
        _ = await ask(d, "open ~/Vault/contract.docx"); _ = await opened(d, "contract.docx"); _ = await ask(d, "type 'Changed. '")
        // It puts a link where its copies are expected. What the link leads to must not end up where it could read it.
        _ = await sh(d, "mkdir -p /tmp/trap; echo cookies > /tmp/trap/0.docx")
        for what in ["folder", "file", "pipe"] {
            // On a busy Mac the trap can come too late, and then the document is sealed as it should be. So it is set until it works.
            let right = ["contract.docx": "Changed. The parties agree."]
            var tricked: (end: Int, found: [String: String]) = (0, right), tries = 0
            while tricked.end == 0, tricked.found == right, tries < 6 {
                _ = await sh(d, "pkill -f '^timeout 20 python3 .*office.py swap'; (timeout 20 python3 /tmp/office.py swap \(what) >/tmp/swap 2>&1 &); sleep 1")
                tricked = await kept(d)
                tries += 1
            }
            let again = await kept(d), swapped = await sh(d, "cat /tmp/swap")
            check("a \(what == "pipe" ? "pipe in place of the file" : "link in place of the \(what)") leads nowhere, and the next try works", tricked.end == 3 && swapped == "swapped" && again.end == 0 && again.found == right, "\(tricked), then \(again), \(swapped)" + (tries > 1 ? " at the \(tries)th try" : ""))
        }
        _ = await sh(d, "sed 's/, 40,/, 1,/' /usr/lib/cifer/keep.py > /tmp/keep1.py")
        func seals(_ n: Int) async -> String { await sh(d, "for i in $(seq \(n)); do python3 -I /tmp/keep1.py pack files > /tmp/k; echo $? $(($(stat -c %s /tmp/k) > 0)); done | xargs echo") }
        _ = await sh(d, "mkdir -p ~/Projects; cp ~/Vault/contract.docx ~/Projects/offer.docx")
        _ = await ask(d, "open ~/Projects/offer.docx")                // in a box of its own. The person must not hear it once for each
        for _ in 0..<100 where !d.windows.contains(where: { $0.title.contains("offer.docx") }) { try await Task.sleep(for: .milliseconds(200)) }
        let boxes = await sh(d, "pgrep -xc soffice.bin")
        _ = await ask(d, "hang")
        async let count = d.keepable().documents
        let twice = await seals(2), n = try await count, over = await sh(d, "sleep .3; pgrep -fc cifer/unsaved.py")
        check("when both of them hang, sealing says so once, and the second time goes without them", twice == "3 0 0 1" && n == 1 && boxes == "2", "\(twice), \(n) counted, \(boxes) boxes")
        check("nobody goes on waiting for its answer", over == "0", over)
        // An hour later that is no longer an answer. Nor is it for a program that was started since.
        _ = await sh(d, "echo -3600 > $XDG_RUNTIME_DIR/office-told-main")
        let later = await seals(1)
        _ = await ask(d, "crash"); _ = await sh(d, "rm -rf ~/.cache/office/main/settings/4/user/backup")
        try await d.open("documents")
        let forgotten = await sh(d, "sleep 1; ls $XDG_RUNTIME_DIR ~/.cache/office/main | xargs echo")
        check("it says so again when that was long ago, or before a new start", later == "3 0" && forgotten.contains("settings") && !forgotten.contains("told-main"), "\(later), then \(forgotten)")
        await d.machine.cutPower()
        _ = try await fallen
    }
    private func crashed(_ d: Desktop) async throws {
        try await d.open("documents"); _ = await opened(d, "Untitled"); _ = await ask(d, "type 'Two hours of work'")
        _ = await ask(d, "open ~/Vault/contract.docx"); _ = await opened(d, "contract.docx"); _ = await ask(d, "type 'More. '")
        let noted = await ask(d, "note")
        _ = await ask(d, "crash")
        let count = try await d.keepable().documents, got = await kept(d)
        check("after a crash, what LibreOffice wrote down for itself is counted and sealed", count == 2 && got.found == ["Document.odt": "More. Two hours of work", "contract.odt": "More. The parties agree."], "\(got), from \(noted)")
        try await d.open("documents")
        let t = Date()
        while d.windows.isEmpty, Date().timeIntervalSince(t) < 15 { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .seconds(2))
        let asked = try await d.keepable().documents, again = await kept(d)
        check("also while it asks whether to bring that back", asked == 2 && again.found.count == 2, "\(d.windows.map(\.title)), \(asked) counted, \(again.found.count) sealed")
        await d.machine.cutPower()
    }

    /// Somebody is in the middle of a cell. Until Enter, the table itself does not know about that.
    private func typing(_ hand: String) async throws {
        async let other = desk(hand)
        let d = try await desk(hand), e = try await other
        try await d.open("sheets"); _ = await opened(d, "Untitled")
        async let titled: Void = title(e)
        let cells = await object(d, "typing") as? [String: [String: Any]] ?? [:]
        // What the session has, what the cell says in the end, and what lies around it.
        func same(_ what: String, _ wanted: [String: (String?, String, String)]) {
            var wrong: [String] = []
            for (n, w) in wanted.sorted(by: { $0.key < $1.key }) {
                let c = cells[n] ?? [:], got = (c["sealed"] as? String, c["looks"] as? String ?? "\(c["cell"] ?? "nothing")", c["more"] as? String ?? "")
                if got != w || c["end"] as? Int != (w.0 == nil ? 3 : 0) { wrong.append("\(n): \(c)") }
            }
            check(what, wrong.isEmpty, wrong.isEmpty ? "\(wanted.count) ways" : wrong.joined(separator: "; "))
        }
        same("what is being typed in a cell is sealed, and typing goes on", ["a word": ("mil", "milk", ""), "a formula": ("=1+2", "7", ""), "a word in a book with two sheets": ("mil", "milk", ""), "an emptied cell": ("", "", ""),
            "a formula for two cells": ("=A1:A2+58", "5", "{=A1:A2+5}")])
        same("the next key goes where the caret was, or in place of what was marked", ["the middle of a word": ("helalo", "helablo", ""), "marked letters": ("1250", "127", ""), "a marked block": ("1", "1", "2 3 4"),
            "a word that the table completes": ("app", "apple", "")])
        same("somebody who points at a cell can go on to the next", ["pointing at a cell": ("=C2", "0", "")])
        same("bold letters and links are still there", ["bold letters": ("miolk", "bold m|ioalk", ""), "bold letters, and Escape": ("milkx", "bold m|ilk", ""), "a link": ("here and link", "link here| and there", "")])
        same("half a formula is kept as text, and where nobody can tell its sheet it says so", ["half a formula": ("=1+", "3", ""), "a formula in a book with two sheets": (nil, "7", ""), "an open quote in a book with two sheets": (nil, "abcd", "")])
        same("a comment stays open, an empty one as well", ["a comment": ("42 note not", "42", "Not sure"), "an empty comment": ("42 note ", "42", "sure")])
        let marks = cells.filter { n, c in n != "a marked block" && (c["left"] as? [Any])?.map { "\($0)" } != ["0", "0"] }
        check("a table that nobody changed does not count as changed after that, and there is nothing new to undo", cells.count > 15 && marks.isEmpty, "\(marks)")
        await d.machine.cutPower()
        try await titled
    }
    private func title(_ d: Desktop) async throws {
        try await d.open("sheets"); _ = await opened(d, "Untitled")
        _ = await ask(d, "chart"); let edited = await ask(d, "edit")
        _ = await ask(d, "title _and_more new"); let one = await kept(d).found["chart.xlsx"] ?? "not kept"
        _ = await ask(d, "title _words"); let two = await kept(d).found["chart.xlsx"] ?? "not kept"
        check("the title of a chart as well, and the chart stays open", edited == "changed True" && one == "Fees, as of today and more" && two == "Fees, as of today and more words", "\(edited), \(one), then \(two)")
        await d.machine.cutPower()
    }

    /// The Vault folder is the one place that the box and everything else share. So whoever seals it, or opens a session into it,
    /// must not trust what lies there.
    private func sealing(_ hand: String) async throws {
        let d = try await desk(hand)
        let over = await object(d, "planted"), back = over["found"] as? [String] ?? []
        check("a session opened on top of links the box planted writes nothing outside", over["sealed"] as? Int == 0 && over["shell"] as? Bool == false && over["browser"] as? Bool == false, "\(over)")
        check("and all of it arrives", over["opened"] as? Int == 0 && back == ["echo taken over", "taken over", "the old plan"], "\(back)")
        let mixed = await object(d, "spoiled"), found = mixed["found"] as? [String] ?? []
        check("a file that becomes a link, a pipe or nothing while it is sealed is left out, and a download that is still running", !found.isEmpty && !found.contains("a secret") && !found.contains(""), "\(found)")
        check("the rest opens again, whatever was done to it", mixed["opened"] as? Int == 0 && found == ["in the way", "in time", "less", "long", "long too", "mine", "renamed", "shut", "shut in", "two hours of work"], "\(mixed)")
        let page = await object(d, "busy")
        check("a page that never lets go of its storage does not hold up the sealing, and is signed in the next time", page["end"] as? Int == 0 && page["pages"] as? [[String]] == [["notes.sqlite", "signed in"], ["notes.sqlite", "signed in"]], "\(page)")
        check("the tabs are there after a crash of the browser", page["tabs"] as? String == "https://example.org/", "\(page["tabs"] ?? "no answer")")
        // Copies that are far too big. They must not take the program down that says so.
        let big = await ask(d, "swell")
        check("copies that would fill the memory are refused, and the second time it goes without them", big == "[\"something in Writer or Calc is not saved and cannot be copied\", true]", big)
        _ = await sh(d, "rm -rf ~/.cache/office/main/settings/4/user/backup")
        let late = await ask(d, "grown")
        check("nor a file that only becomes too big while it is sealed", late == "4", late)
        for size in ["5G", "3G"] {              // more than any desktop takes, and more than this one does
            _ = await sh(d, "truncate -s \(size) ~/Vault/hole")
            var why = "it was sealed"
            do { try await d.pack([.files]) { _ in } } catch { why = "\(error)" }
            check("what no new desktop could open is not sealed, and it says why (\(size))", why.contains("too much to open again"), why)
        }
        _ = await sh(d, "cd ~/Vault; python3 -c \"import os; os.makedirs('Case/papers'); os.chdir('Case/papers'); [(os.mkdir('n' * 200), os.chdir('n' * 200)) for i in range(22)]\"")
        var why = "it was sealed"
        do { try await d.pack([.files]) { _ in } } catch { why = error.localizedDescription }
        let count = try? await d.keepable().files
        check("a folder whose path is too long is named, and the rest is still counted", why.contains("“Vault/Case/papers”") && (count ?? 0) > 0, "\(why) \(count ?? -1) files")
        // From a Mac with more memory. What comes after the part that does not fit must not hide the reason.
        let packed = Data(base64Encoded: await sh(d, "rm -r ~/Vault/hole ~/Vault/Case; mkdir -p /tmp/s/Vault; truncate -s 3G /tmp/s/Vault/hole; tar c -C /tmp/s Vault/hole | zstd -c | base64 -w0")) ?? Data()
        func opening() async -> String {
            var rest = [packed] + (0..<12).map { _ in Data((0..<1 << 20).map { _ in UInt8.random(in: 0...255) }) }
            do { _ = try await d.unpack { rest.isEmpty ? nil : rest.removeFirst() } } catch { return error.localizedDescription }
            return "it was opened"
        }
        _ = await sh(d, "echo mine > ~/.mozilla/firefox/cifer/key4.db")
        let used = await opening(), safe = await sh(d, "cat ~/.mozilla/firefox/cifer/key4.db; ls ~/.mozilla/firefox | xargs echo")
        check("a desktop that is too full for a session says so, and keeps the browser it has", used.contains("in a new one") && safe.hasPrefix("mine") && !safe.contains("arriving"), "\(used) \(safe)")
        _ = await sh(d, "rm -r ~/Vault/* ~/Downloads/*")
        let new = await opening(), half = await sh(d, "ls ~/Vault | xargs echo")
        check("a session that is too big for this Mac says so, and leaves no half file", packed.count > 1000 && new.contains("a Mac with more memory") && !half.contains("hole"), "\(new) \(half)")
        await d.machine.cutPower()
    }

    /// The picture viewer reads pictures in a box as well. For a long time it could not make one when the desktop itself started it.
    /// Files has systemd start it, and that is another way.
    private func picture(_ hand: String) async throws {
        let d = try await desk(hand)
        for (from, order) in [("Files", "gio open ~/Vault/picture.png"), ("the desktop", "(setsid loupe ~/Vault/picture.png >/dev/null 2>&1 </dev/null &)")] {
            _ = await sh(d, "pkill -x loupe; sleep .7; " + order)
            let pink = try await pink(d)
            check("a picture can be looked at, opened from \(from)", pink >= 0.15, "it fills \(Int(pink * 100)) % of the screen")
        }
        await d.machine.cutPower()
    }
    private func pink(_ d: Desktop) async throws -> Double {
        var pink = 0.0
        let t = Date()
        while pink < 0.15, Date().timeIntervalSince(t) < 15 {
            try await Task.sleep(for: .milliseconds(250))
            guard let png = Data(base64Encoded: (try? await d.ask("shot"))?["png"] as? String ?? ""), let r = NSBitmapImageRep(data: png), let p = r.bitmapData, r.bitsPerSample == 8, r.samplesPerPixel >= 3 else { continue }
            var hit = 0, all = 0
            for y in stride(from: 0, to: r.pixelsHigh, by: 8) { for x in stride(from: 0, to: r.pixelsWide, by: 8) {
                let at = p + y * r.bytesPerRow + x * r.bitsPerPixel / 8
                all += 1
                if at[0] > 240 && at[1] < 15 && at[2] > 240 { hit += 1 }
            } }
            pink = Double(hit) / Double(max(all, 1))
        }
        return pink
    }
}
