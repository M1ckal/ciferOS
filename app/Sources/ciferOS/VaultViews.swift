import SwiftUI
import CiferKit

// MARK: - Shared pieces

extension Part {
    var title: String { switch self { case .files: "Files"; case .signins: "Sign-ins"; case .bookmarks: "Bookmarks"; case .tabs: "Open tabs" } }
    var symbol: String { switch self { case .files: "folder"; case .signins: "person.badge.key"; case .bookmarks: "bookmark"; case .tabs: "square.on.square" } }
    func detail(_ k: Keepable?) -> String {
        switch self {
        case .files:
            guard let k else { return "The Vault folder" }
            let files = "\(k.files) \(k.files == 1 ? "file" : "files")", unsaved = k.notes + k.documents, one = unsaved == 1
            let kind = k.documents == 0 ? (one ? "note" : "notes") : k.notes == 0 ? (one ? "document" : "documents") : "texts"
            if unsaved > 0 { return (k.files > 0 ? files + ", " : "") + "\(unsaved) unsaved \(kind)" }
            return k.files > 0 ? files + ", " + Amount.bytes(k.bytes) : "The Vault folder is empty"
        case .signins: guard let k else { return "Sites and passwords" }; return k.sites == 0 ? "No site knows you" : "\(k.sites) \(k.sites == 1 ? "site knows" : "sites know") you"
        case .bookmarks: return "Without your history"
        case .tabs: return "Back where you were"
        }
    }
}

extension Keeper.Place {
    var title: String { switch self { case .vault: "CIFER Vault"; case .both: "Both"; case .mac: "This Mac" } }
    var promise: String {
        switch self {
        case .vault: "Locked here, then sent through Tor. Only its label stays on this Mac, locked too."
        case .both: "Locked here, a copy on this Mac and one in your Vault."
        case .mac: "Locked here. The file stays on this Mac and goes nowhere."
        }
    }
}

/// Four tiles. What is lit is kept.
struct PartPicker: View {
    @Environment(Computer.self) private var c
    var body: some View {
        @Bindable var k = c.keeper
        VStack(spacing: 8) {
            LazyVGrid(columns: [.init(.flexible(), spacing: 8), .init(.flexible())], spacing: 8) {
                ForEach(Part.allCases, id: \.self) { p in
                    let on = k.parts.contains(p)
                    Button { withAnimation(.cifer(0.25)) { if on { k.parts.remove(p) } else { k.parts.insert(p) } } } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: p.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(on ? Ink.sealSoft : Ink.muted).frame(height: 18)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 15, weight: .medium)).foregroundStyle(on ? Ink.seal : Ink.line(0.3))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).geist(14.5, 580, tracking: -0.02).foregroundStyle(on ? Ink.paper : Ink.sub)
                                Text(p.detail(k.keepable)).geist(12.5, 400).foregroundStyle(Ink.muted).lineLimit(1).contentTransition(.numericText())
                            }
                        }
                        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                        .card(15, fill: .white.opacity(on ? 0.07 : 0.025))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if let l = k.keepable, l.loose > 0, k.parts.contains(.files) { others(l).transition(.opacity) }
        }
    }

    /// What lies outside the Vault folder would be gone without a word. So here is the word.
    private func others(_ l: Keepable) -> some View {
        let k = c.keeper, on = k.loose
        return Button { withAnimation(.cifer(0.25)) { k.loose.toggle() } } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 15, weight: .medium)).foregroundStyle(on ? Ink.sealSoft : Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(l.loose) \(l.loose == 1 ? "file" : "files") outside the Vault folder").geist(14.5, 580, tracking: -0.02).foregroundStyle(on ? Ink.paper : Ink.sub)
                    Text(on ? "Downloads and others. Kept too, \(Amount.bytes(l.looseBytes))" : "Downloads and others. Gone when you leave").geist(12.5, 400).foregroundStyle(Ink.muted).lineLimit(1)
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 15, weight: .medium)).foregroundStyle(on ? Ink.seal : Ink.line(0.3))
            }
            .padding(13).card(15, fill: .white.opacity(on ? 0.07 : 0.025)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PlacePicker: View {
    @Environment(Computer.self) private var c
    var body: some View {
        @Bindable var k = c.keeper
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                ForEach(Keeper.Place.allCases, id: \.self) { p in
                    Button { withAnimation(.cifer(0.28)) { k.place = p } } label: {
                        Text(p.title).geist(13.5, 560).foregroundStyle(k.place == p ? Ink.paper : Ink.muted)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(k.place == p ? 0.13 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(k.place == p ? .isSelected : [])
                }
            }
            .padding(4).card(14, fill: .white.opacity(0.04))
            Text(k.place.promise).geist(12.5, 400).foregroundStyle(Ink.muted).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }
}

struct NameField: View {
    @Environment(Computer.self) private var c
    var body: some View {
        @Bindable var k = c.keeper
        TextField("", text: $k.name, prompt: Text(k.current?.name ?? Keeper.plainName).foregroundStyle(Ink.muted))
            .textFieldStyle(.plain).geist(14.5, 480).padding(.horizontal, 14).frame(height: 40).card(14, fill: .white.opacity(0.04))
            .accessibilityLabel("Name of the session")
    }
}

struct Problem: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.sealSoft)
            Text(text).geist(13.5, 440).foregroundStyle(Ink.lead).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading).card(14, fill: Ink.seal.opacity(0.09))
        .transition(.opacity)
    }
}

/// The heading of a question that lies over the whole window.
struct SheetTitle: View {
    let kicker: String, title: String, detail: String
    init(_ kicker: String, _ title: String, _ detail: String) { self.kicker = kicker; self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(kicker).kicker(Ink.sealSoft)
            Text(title).geist(38, 590, tracking: -0.056).fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty { Text(detail).geist(15.5, 400, tracking: -0.015).lineSpacing(3).foregroundStyle(Ink.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 3) }
        }
    }
}

/// What the keeper is doing, as a ring that closes.
struct WorkRing: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let work: Keeper.Work
    var size: CGFloat = 96
    var body: some View {
        VStack(spacing: size * 0.24) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { t in
                let p = fraction
                Ring(size: size, a: min(1, p * 3), b: min(1, max(0, p * 3 - 1)), c: min(1, max(0, p * 3 - 2)), track: 0.1)
                    .rotationEffect(.degrees(still ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) * 60))
            }
            VStack(spacing: 5) {
                Text(title).geist(size * 0.2 + 2, 580, tracking: -0.03).contentTransition(.numericText())
                Text(detail).geist(13.5, 400).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
            }
        }
    }
    private var fraction: Double { switch work { case .sending(let p), .fetching(let p): 0.04 + p * 0.96; case .sealing, .waiting, .opening: 0.34; case .closing: 0 } }
    private var title: String {
        switch work {
        case .sealing(let n): n == 0 ? "Sealing" : "Sealing \(Amount.bytes(n))"
        case .sending(let p): "Sending \(Int(p * 100)) %"
        case .fetching(let p): "Fetching \(Int(p * 100)) %"
        case .waiting: "Waiting for Tor"
        case .opening: "Opening"
        case .closing: "Switching off"
        }
    }
    private var detail: String {
        switch work {
        case .sealing: "Locked on this Mac, with a key only you have."
        case .sending: "Already locked. CIFER Vault never sees what is inside."
        case .fetching: "Still locked until it is here."
        case .waiting: "CIFER Vault is only ever reached through Tor."
        case .opening: "Checked first, then unpacked."
        case .closing: "The desktop goes, and everything left in it."
        }
    }
}

// MARK: - Connecting

/// CIFER Vault, from "not connected" to "connected", in one card.
struct ConnectCard: View {
    @Environment(Computer.self) private var c
    @State private var copied = ""
    var body: some View {
        let k = c.keeper
        VStack(alignment: .leading, spacing: 13) {
            switch k.link {
            case .none:
                head("CIFER Vault", k.savedLink && !k.unlocked ? "Connected before. Unlock it to use it again." : "Your sessions, on any Mac you trust.")
                if k.savedLink && !k.unlocked {
                    Button("Unlock") { unlock() }.buttonStyle(QuietButton(size: 14, height: 38))
                } else {
                    if c.line == .offline {
                        Button("Go online") { withAnimation(.cifer()) { c.choosingWay = true } }.buttonStyle(QuietButton(size: 14, height: 38))
                    } else {
                        Button("Connect") { k.connect() }.buttonStyle(QuietButton(size: 14, height: 38)).disabled(k.dial == nil)
                    }
                }
                if k.dial == nil {
                    Text(c.line == .offline ? "This desktop is offline. CIFER Vault is only ever reached through Tor." : "Ready as soon as Tor is.").geist(12.5, 400).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
            case .asking:
                HStack(spacing: 13) { ProgressView().controlSize(.small); Text("Asking CIFER Vault for a code").geist(14, 480).foregroundStyle(Ink.sub) }.frame(height: 40)
            case .code(let code):
                // No QR code: CIFER Vault takes these codes only when a person types them, and its scanner is for signing in.
                head("Type this code in CIFER Vault", "On a phone, open More, then Enter agent code. On a computer, open Connect an AI, then Enter agent code.")
                HStack(spacing: 8) {
                    Text(code.text).speechSpellsOutCharacters().mono(19, 600, tracking: 0.02).textSelection(.enabled).foregroundStyle(Ink.paper).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    // Not held back on this Mac like a copy out of the desktop: it is often pasted on the person's phone, and alone it opens nothing.
                    Button(copied == code.text ? "Copied" : "Copy") {
                        Dev.clipboard.clearContents()
                        Dev.clipboard.setString(code.text, forType: .string)
                        copied = code.text
                    }.buttonStyle(QuietButton(size: 12.5, height: 30)).fixedSize()
                }
                .padding(.leading, 14).padding(.trailing, 9).frame(height: 52).card(13)
                Text("It asks “Connect your AI agent?”. That is ciferOS. Choose one room and turn on “Allow adding new files”. The room will hold locked files with random names, and the key stays with you.")
                    .geist(12.5, 400).foregroundStyle(Ink.sub).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { k.cancelConnecting() }.buttonStyle(QuietButton(size: 14, height: 34))
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { t in
                        Text("Runs out in " + Self.left(code.until.timeIntervalSince(t.date))).geist(12.5, 400).monospacedDigit().foregroundStyle(Ink.muted)
                    }
                }
            case .rooms(let rooms):
                head(rooms.isEmpty ? "No room was shared" : "Which room?", rooms.isEmpty ? "Connect again and choose one room." : "Everyone in that room sees locked files, nothing more.")
                ForEach(rooms) { r in
                    Button { Task { await k.choose(r) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) { Text(r.name).geist(14.5, 560); Text(r.canAdd ? r.organisation : "Read-only").geist(12, 400).foregroundStyle(Ink.muted) }
                            Spacer(); Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.muted)
                        }.padding(.horizontal, 13).frame(height: 48).card(13).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if rooms.isEmpty { Button("Connect again") { k.connect() }.buttonStyle(QuietButton(size: 14, height: 38)) }
            case .ready(let r):
                HStack(spacing: 12) {
                    Ring(size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connected to CIFER Vault").geist(14.5, 580, tracking: -0.02)
                        Text(r.canAdd ? "Room “\(r.name)”" : "Room “\(r.name)”, read-only").geist(12.5, 400).foregroundStyle(Ink.sub)
                    }
                    Spacer()
                    Button("Disconnect") { k.disconnect() }.buttonStyle(QuietButton(size: 12.5, height: 30))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
    }
    private func head(_ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t).geist(16, 580, tracking: -0.025)
            Text(d).geist(13.5, 400).foregroundStyle(Ink.sub).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func unlock() { Task { do { try await c.keeper.unlock(to: "use your connection to CIFER Vault"); await c.keeper.lookInVault() } catch {} } }
    private static func left(_ s: Double) -> String { let n = max(0, Int(s)); return String(format: "%d:%02d", n / 60, n % 60) }
}

// MARK: - Sessions

struct SessionRow: View {
    @Environment(Computer.self) private var c
    let card: Card
    var open: () -> Void
    @State private var over = false
    @State private var asking = false
    var body: some View {
        HStack(spacing: 14) {
            Button(action: open) {
                HStack(spacing: 14) {
                    Ring(size: 30, color: over ? Ink.seal : Ink.sealSoft.opacity(0.75)).rotationEffect(.degrees(over ? 120 : 0)).animation(.cifer(0.64), value: over)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.name).geist(15.5, 580, tracking: -0.02).lineLimit(1)
                        Text(detail).geist(12.5, 400).foregroundStyle(Ink.sub).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if asking {
                Button("Delete") { Task { await c.keeper.remove(card) } }.buttonStyle(QuietButton(size: 12.5, height: 28, tint: Ink.sealSoft))
                Button("Keep") { withAnimation(.cifer(0.25)) { asking = false } }.buttonStyle(QuietButton(size: 12.5, height: 28))
            } else if c.keeper.current?.id == card.id {
                Text("Open").kicker(Ink.sealSoft)
            } else {
                Button { withAnimation(.cifer(0.25)) { asking = true } } label: { Image(systemName: "trash").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).opacity(over ? 1 : 0).accessibilityLabel("Delete \(card.name)")
            }
        }
        .padding(.horizontal, 15).frame(height: 62).card(17, fill: .white.opacity(over ? 0.08 : 0.035))
        .onHover { h in withAnimation(.cifer(0.2)) { over = h; if !h { asking = false } } }
    }
    private var detail: String {
        var d = [card.sealed.formatted(.relative(presentation: .named).locale(Locale(identifier: "en_GB"))).capitalizedFirst]
        if card.files > 0 { d.append("\(card.files) \(card.files == 1 ? "file" : "files")") }
        if card.sites > 0 { d.append("\(card.sites) \(card.sites == 1 ? "site" : "sites")") }
        d.append(card.place == nil ? "this Mac" : c.keeper.isHere(card) ? "this Mac and CIFER Vault" : "CIFER Vault")
        return d.joined(separator: "  ·  ")
    }
}

struct RemoteRow: View {
    let r: Keeper.Remote
    var open: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Ring(size: 30, color: Ink.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Session \(r.id.prefix(4))-\(r.id.suffix(4))").geist(15, 560, tracking: -0.02)
                    Text(r.whole ? "Sealed \(r.files[0].added)  ·  \(r.files.count == 1 ? r.files[0].size : "\(r.files.count) parts")" : "A part is missing").geist(12.5, 400).foregroundStyle(Ink.sub).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 15).frame(height: 62).card(17, fill: .white.opacity(over ? 0.08 : 0.035)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!r.whole).onHover { over = $0 }
    }
}

/// On the launch screen: what can be opened again.
struct SessionsView: View {
    @Environment(Computer.self) private var c
    var back: () -> Void
    var body: some View {
        let k = c.keeper
        VStack(alignment: .leading, spacing: 0) {
            Text(k.cards.isEmpty ? "Sealed sessions" : "Only you can see this list").kicker(Ink.sealSoft)
            if k.foreign {
                Heading(["Sealed on", "another Mac."], 58).padding(.top, 16)
                ForeignCard().frame(width: 520).padding(.top, 26)
            } else if k.cards.isEmpty, k.strangers == 0 {
                Heading(["Nothing sealed", "here yet."], 58).padding(.top, 16)
                Text(k.hasKey ? "Your key is on this Mac. To see sessions kept in CIFER Vault, start fresh and open Vault once Tor is ready."
                              : "Start fresh, and seal what matters when you leave. Coming from another Mac? Bring your twelve words.")
                    .geist(17, 400, tracking: -0.018).lineSpacing(5).foregroundStyle(Ink.sub).frame(width: 500, alignment: .leading).padding(.top, 20)
            } else {
                Heading(["Welcome back."], 58).padding(.top, 16)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 9) { ForEach(k.cards) { card in SessionRow(card: card) { c.start(restore: card.id) } } }.padding(1)
                }
                .frame(width: 520).frame(maxHeight: 348).fixedSize(horizontal: false, vertical: true).padding(.top, 26)
            }
            if k.strangers > 0 { StrangersCard().frame(width: 520).padding(.top, 12) }
            if let p = k.problem { Problem(text: p).frame(width: 520).padding(.top, 14) }
            HStack(spacing: 12) {
                if k.cards.isEmpty, !k.foreign { Button("Start fresh") { c.startAsking() }.buttonStyle(SealButton()).keyboardShortcut(.defaultAction) }
                if !k.hasKey { Button("I have my twelve words") { k.askForWords() }.buttonStyle(QuietButton()) }
                Button("Back", action: back).buttonStyle(QuietButton())
            }
            .padding(.top, 28)
        }
    }
}

struct SealedButton: View {
    @Environment(Computer.self) private var c
    var show: () -> Void
    var body: some View {
        Button {
            guard c.keeper.hasKey, !c.keeper.foreign else { return show() }
            Task {
                do { try await c.keeper.unlock(to: "open your sealed sessions") } catch Strongbox.Failure.cancelled { return } catch {}
                show()          // if the key does not open, the list says why and what to do
            }
        } label: {
            HStack(spacing: 11) {
                Text("Open a sealed session")
                if c.keeper.onShelf > 0 { Text("\(c.keeper.onShelf)").mono(12.5, 600).foregroundStyle(Ink.onSeal).padding(.horizontal, 7).frame(minWidth: 22).frame(height: 21).background(Capsule().fill(Ink.sealSoft)) }
            }
        }
        .buttonStyle(QuietButton())
        .accessibilityLabel(c.keeper.onShelf > 0 ? "Open a sealed session, \(c.keeper.onShelf) on this Mac" : "Open a sealed session")
    }
}

// MARK: - The panel

struct VaultPanel: View {
    @Environment(Computer.self) private var c
    @State private var pending: String?
    var body: some View {
        let k = c.keeper
        ScrollViewReader { view in
        PanelFrame(kicker: "The only thing that is kept", title: "Vault") {
            if k.foreign { ForeignCard() }
            if let w = k.work {
                WorkRing(work: w).frame(maxWidth: .infinity).padding(.vertical, 40).card()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    PartPicker()
                    NameField()
                    PlacePicker()
                    Button { c.sealNow() } label: { Text("Seal now").frame(maxWidth: .infinity) }.buttonStyle(SealButton(size: 15, height: 44)).disabled(k.parts.isEmpty || k.foreign || (k.place != .mac && k.connected == nil && !k.savedLink))
                }
                .padding(14).card()
            }
            if let p = k.problem { Problem(text: p) }
            ConnectCard().id("connect")
            sessions
            files
            words
        }
        // The code, and the choice of a room after it, have to be in sight, in a low window too.
        .onChange(of: k.link, initial: true) { if k.waitsForPerson { withAnimation(.cifer()) { view.scrollTo("connect", anchor: .bottom) } } }
        }
        .task { while !Task.isCancelled { await k.look(at: c.desktop); try? await Task.sleep(for: .seconds(4)) } }
        .task(id: k.connected) { await k.lookInVault() }
    }

    @ViewBuilder private var sessions: some View {
        let k = c.keeper
        if k.hasKey, !k.foreign, !k.unlocked, k.onShelf > 0 {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(k.onShelf) sealed \(k.onShelf == 1 ? "session" : "sessions")").geist(15.5, 580, tracking: -0.025)
                    Text("Names and dates are locked too.").geist(13, 400).foregroundStyle(Ink.sub)
                }
                Spacer()
                Button("Unlock") { Task { try? await k.unlock(to: "open your sealed sessions"); await k.lookInVault() } }.buttonStyle(QuietButton(size: 14, height: 34))
            }
            .padding(16).card()
        } else if !k.cards.isEmpty || !k.remote.isEmpty || k.strangers > 0 {
            VStack(alignment: .leading, spacing: 9) {
                Text("Sealed").kicker().padding(.leading, 4).padding(.top, 6)
                ForEach(k.cards) { card in SessionRow(card: card) { if k.current?.id != card.id { ask(card.id) } }; confirm(card.id) }
                ForEach(k.remote) { r in RemoteRow(r: r) { ask(r.id) }; confirm(r.id) }
                if k.strangers > 0 { StrangersCard() }
            }
        }
    }
    private func ask(_ id: String) { withAnimation(.cifer(0.3)) { pending = pending == id ? nil : id } }
    @ViewBuilder private func confirm(_ id: String) -> some View {
        if pending == id {
            VStack(alignment: .leading, spacing: 11) {
                Text("Open it on top of this desktop? The browser starts again with that session. Files with the same name are replaced.").geist(13, 400).foregroundStyle(Ink.sub).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Open") { pending = nil; if c.keeper.hasKey, !c.keeper.foreign { c.openHere(id) } else { c.keeper.askForWords(of: id) } }.buttonStyle(SealButton(size: 13.5, height: 34))
                    Button("Not now") { withAnimation(.cifer(0.3)) { pending = nil } }.buttonStyle(QuietButton(size: 13.5, height: 34))
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).card(15).transition(.opacity)
        }
    }

    /// Between this desktop and the Mac around it, both ways in one place.
    private var files: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Files to and from your Mac").geist(15.5, 580, tracking: -0.025)
                Text("Drop one on the window to bring it in.").geist(13, 400).foregroundStyle(Ink.sub)
            }
            Spacer()
            Button("Save to Mac") { c.askToSave() }.buttonStyle(QuietButton(size: 14, height: 34)).fixedSize()
        }
        .padding(16).card()
    }

    @ViewBuilder private var words: some View {
        let k = c.keeper
        if !k.hasKey {
            WordsCard(title: "Sealed on another Mac before?", detail: "Bring your twelve words first.") { k.askForWords() }
        } else if !k.foreign {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(k.wordsWritten ? "Twelve words, written down" : "Write down your twelve words").geist(15.5, 580, tracking: -0.025)
                    Text(k.wordsWritten ? "They open your sessions on any Mac." : "Without them, a lost Mac is a lost Vault.").geist(13, 400).foregroundStyle(k.wordsWritten ? Ink.sub : Ink.sealSoft)
                }
                Spacer()
                Button("Show") { Task { await k.showWords() } }.buttonStyle(QuietButton(size: 14, height: 34))
            }
            .padding(16).card()
        }
    }
}

/// A quiet offer to type twelve words.
private struct WordsCard: View {
    let title: String, detail: String, act: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).geist(15.5, 580, tracking: -0.025)
                Text(detail).geist(13, 400).foregroundStyle(Ink.sub)
            }
            Spacer()
            Button("Enter them", action: act).buttonStyle(QuietButton(size: 14, height: 34))
        }
        .padding(16).card()
    }
}

/// Sessions on this Mac that were sealed with words it does not have.
private struct StrangersCard: View {
    @Environment(Computer.self) private var c
    var body: some View {
        let n = c.keeper.strangers
        WordsCard(title: "\(n) more, sealed with other words", detail: "They open \(n == 1 ? "it" : "them") here too.") { c.keeper.askForWords() }
    }
}

/// After a move to a new Mac: the files came along, the key in the old Mac's Secure Enclave did not.
struct ForeignCard: View {
    @Environment(Computer.self) private var c
    @State private var sure = false
    var body: some View {
        let k = c.keeper
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(sure ? "Start with a new key?" : "This Mac cannot open its key").geist(15.5, 580, tracking: -0.025)
                Text(sure ? "What was sealed before opens only with its own twelve words. The files stay, in a folder of their own."
                          : "It was made on another Mac and never left it. Your twelve words open everything here again.")
                    .geist(13.5, 400).foregroundStyle(Ink.sub).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if sure {
                    Button("Make a new key") { k.startOver() }.buttonStyle(SealButton(size: 13.5, height: 36))
                    Button("Not now") { withAnimation(.cifer(0.3)) { sure = false } }.buttonStyle(QuietButton(size: 13.5, height: 36))
                } else {
                    Button("Enter my words") { k.askForWords() }.buttonStyle(SealButton(size: 13.5, height: 36))
                    Button("I do not have them") { withAnimation(.cifer(0.3)) { sure = true } }.buttonStyle(QuietButton(size: 13.5, height: 36))
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

// MARK: - Leaving

struct LeaveView: View {
    @Environment(Computer.self) private var c
    private var empty: Bool { guard let k = c.keeper.keepable else { return false }; return k.files + k.notes + k.documents + k.loose == 0 && k.sites == 0 && c.keeper.current == nil && !c.windows.contains { ["notes", "documents", "sheets"].contains($0.app) } }
    var body: some View {
        let k = c.keeper
        ZStack {
            // Frosted here rather than blurred there: a blur on the desk would be drawn above this screen.
            Rectangle().fill(.ultraThinMaterial).overlay(Ink.night.opacity(0.66)).contentShape(Rectangle()).onTapGesture { if k.work == nil { c.stay() } }
            Group {
                if let w = k.work ?? (c.closing ? .closing : nil) { WorkRing(work: w, size: 132).padding(.vertical, 90).frame(width: 580) } else { choices }
            }
            .modal().padding(.vertical, 14)
        }
    }
    private var choices: some View {
        let k = c.keeper
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Before it is gone").kicker(Ink.sealSoft)
                    Text(k.current == nil ? "Keep anything?" : "Keep the changes?").geist(42, 590, tracking: -0.058)
                }
                Spacer()
                Button("Stay") { c.stay() }.buttonStyle(QuietButton(size: 14, height: 36)).keyboardShortcut(.cancelAction)
            }
            // In a low window the middle scrolls, starting at its end, where the code for CIFER Vault is. The title and the buttons are always there.
            ViewThatFits(in: .vertical) {
                parts
                ScrollView { parts }.defaultScrollAnchor(.bottom).scrollBounceBehavior(.basedOnSize).padding(.top, 14)
            }
            HStack(spacing: 12) {
                if empty {
                    Button("Forget everything") { c.forget() }.buttonStyle(SealButton()).keyboardShortcut(.defaultAction)
                    Button("Seal anyway") { c.sealAndLeave() }.buttonStyle(QuietButton()).disabled(!ready)
                } else {
                    Button("Seal and leave") { c.sealAndLeave() }.buttonStyle(SealButton()).keyboardShortcut(.defaultAction).disabled(!ready).fixedSize()
                    Button("Forget everything") { c.forget() }.buttonStyle(QuietButton()).fixedSize()
                }
                Spacer(minLength: 0)
                if !k.hasKey { Button("I have twelve words") { k.askForWords() }.buttonStyle(.plain).geist(13.5, 480).foregroundStyle(Ink.sub).help("Sealed on another Mac before? Bring its words, and one paper opens everything.") }
            }
            .padding(.top, 26)
        }
        .padding(34).frame(width: 580)
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); await c.keeper.look(at: c.desktop) } }
    }
    private var parts: some View {
        let k = c.keeper
        return VStack(alignment: .leading, spacing: 0) {
            PartPicker().padding(.top, 24)
            HStack(alignment: .top, spacing: 8) { NameField() }.padding(.top, 8)
            PlacePicker().padding(.top, 8)
            if k.place != .mac, k.connected == nil, !(k.savedLink && !k.unlocked) { ConnectCard().padding(.top, 12).transition(.opacity) }
            if k.foreign { ForeignCard().padding(.top, 12) } else if let p = k.problem { Problem(text: p).padding(.top, 12) }
        }
    }
    private var ready: Bool { let k = c.keeper; return !k.parts.isEmpty && !k.foreign && (k.place == .mac || k.connected != nil || k.savedLink) }
}

// MARK: - The twelve words

struct WordsSheet: View {
    @Environment(Computer.self) private var c
    let sheet: Keeper.Sheet
    @State private var typed = ""
    @State private var older = 0
    @State private var wrong: String?
    @State private var options: [String] = []
    @FocusState private var writing: Bool
    var body: some View {
        ZStack {
            Ink.night.opacity(0.74).contentShape(Rectangle())
            VStack(alignment: .leading, spacing: 0) {
                switch sheet {
                case .words: list
                case .check(let left): if let n = left.first { check(n, Array(left.dropFirst())) }
                case .typeWords: type
                }
            }
            .padding(34).frame(width: 600)
            .modal()
        }
    }
    private func close() { withAnimation(.cifer(0.35)) { c.keeper.sheet = nil; c.keeper.wanted = nil } }
    private func title(_ k: String, _ h: String, _ d: String) -> some View { SheetTitle(k, h, d) }

    private var shown: [String] { let all = c.keeper.phrases; return all.isEmpty ? [] : all[min(older, all.count - 1)].words }
    private var list: some View {
        VStack(alignment: .leading, spacing: 24) {
            if older > 0 { title("Older words", "What came before.", "This Mac sealed with these words before. Sessions from that time open with them.") } else {
            title("The only spare key", "Your twelve words.", "Write them on paper, in this order. They open your sessions on any Mac, with or without ciferOS. Nobody can replace them, not even CIFER.")
            }
            LazyVGrid(columns: Array(repeating: .init(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, w in
                    HStack(spacing: 11) {
                        Text("\(i + 1)").mono(12, 500).foregroundStyle(Ink.muted).frame(width: 18, alignment: .trailing)
                        Text(w).geist(17, 560, tracking: -0.015)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).frame(height: 44).card(13)
                }
            }
            HStack(spacing: 12) {
                if c.keeper.wordsWritten { Button("Done", action: close).buttonStyle(SealButton()).keyboardShortcut(.defaultAction) } else {
                    Button("I wrote them down") { withAnimation(.cifer()) { c.keeper.sheet = .check(Array((1...12).shuffled().prefix(2))) } }.buttonStyle(SealButton()).keyboardShortcut(.defaultAction)
                    Button("Later", action: close).buttonStyle(QuietButton())
                }
                if c.keeper.phrases.count > 1 {
                    Spacer()
                    Button(older + 1 < c.keeper.phrases.count ? "Older words" : "Today's words") { withAnimation(.cifer()) { older = (older + 1) % c.keeper.phrases.count } }.buttonStyle(QuietButton(size: 14, height: 38))
                }
            }
        }
    }

    private func check(_ n: Int, _ rest: [Int]) -> some View {
        let words = c.keeper.phrase?.words ?? []
        return VStack(alignment: .leading, spacing: 24) {
            title("A quick check", "Which is word \(n)?", wrong ?? "Look at your paper, not at the screen.")
            LazyVGrid(columns: [.init(.flexible(), spacing: 8), .init(.flexible())], spacing: 8) {
                ForEach(options, id: \.self) { o in
                    Button {
                        if o == words[n - 1] {
                            wrong = nil
                            withAnimation(.cifer()) { if rest.isEmpty { c.keeper.confirmWords(); c.keeper.sheet = nil } else { c.keeper.sheet = .check(rest) } }
                        } else { withAnimation(.cifer()) { wrong = "That is another one. Check your paper." } }
                    } label: { Text(o).frame(maxWidth: .infinity) }.buttonStyle(QuietButton(size: 17, height: 54))
                }
            }
            Button("Show the words again") { withAnimation(.cifer()) { c.keeper.sheet = .words } }.buttonStyle(QuietButton(size: 14, height: 38))
        }
        .onAppear { shuffle(n, words) }.onChange(of: n) { shuffle(n, words) }
    }
    private func shuffle(_ n: Int, _ words: [String]) {
        guard words.count == 12 else { return }
        options = ([words[n - 1]] + Phrase.list.shuffled().filter { !words.contains($0) }.prefix(3)).shuffled()
    }

    private func use() {
        Task {
            do {
                try await c.keeper.use(words: typed)
                let id = c.keeper.wanted
                close()
                if let id { c.openHere(id) }
            } catch Strongbox.Failure.cancelled {} catch { withAnimation(.cifer(0.3)) { wrong = error.localizedDescription } }
        }
    }

    private var type: some View {
        VStack(alignment: .leading, spacing: 20) {
            title(c.keeper.wanted != nil && c.keeper.hasKey ? "Sealed with other words" : "Coming from another Mac", "Bring your words.",
                  "Type the twelve words in order. The first four letters of each are enough."
                  + (c.keeper.hasKey && !c.keeper.foreign ? " This Mac seals with them from then on, so one paper is enough." : ""))
            TextEditor(text: $typed).font(Type.font("Geist", 18, 480)).scrollContentBackground(.hidden).focused($writing)
                .padding(12).frame(height: 96).card(16).onAppear { writing = true }
            if let wrong { Problem(text: wrong) }
            HStack(spacing: 12) {
                Button("Use these words", action: use)
                    .buttonStyle(SealButton()).keyboardShortcut(.defaultAction).disabled(typed.split { !$0.isLetter }.count < 12)
                Button("Cancel", action: close).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
            }
        }
    }
}

extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
