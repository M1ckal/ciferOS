import SwiftUI
import CiferKit

/// One file at a time crosses between the Mac and the desktop, and only because a person moved it. Going in, it is dropped on the
/// window. Going out, it is chosen from a list, then comes a warning, and only then the question where to.
@MainActor @Observable
final class Crossing {
    enum Sheet: Equatable { case choose, warn(Offer) }
    /// What hangs over the window while the mouse button is still down.
    enum Drag: Equatable { case file, folder, several }
    struct Moving: Equatable { let name: String, out: Bool; var part = 0.0, slow = false }

    private(set) var sheet: Sheet?
    private(set) var files: [Offer]?
    private(set) var moving: Moving?
    var drag: Drag?
    var problem: String?
    /// Something out of this desktop lies on the Mac now, and nobody locked it. The goodbye says so.
    var saved = false
    private var work: Task<Void, Never>?
    fileprivate(set) var panel: NSSavePanel?

    init() { if FileManager.default.fileExists(atPath: Self.preferences.path) { Self.forgetPlaces(after: 0) } }

    static func files(on board: NSPasteboard) -> [URL] { board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    static func look(at board: NSPasteboard) -> Drag? {
        let all = files(on: board)
        if all.count > 1 { return .several }
        return all.first.map { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? .folder : .file }
    }

    func choose() { problem = nil; sheet = .choose }
    func warn(of file: Offer) { problem = nil; sheet = .warn(file) }
    func show(_ all: [Offer]) { if all != files { files = all } }
    /// Nothing of a file stays where it was going.
    func cancel() { work?.cancel() }
    func close() { panel?.cancel(nil); if moving?.out == true { cancel() }; sheet = nil; files = nil; problem = nil }
    /// The desktop is about to go. Half a file gets a moment to be cleaned away, but nobody waits long for a slow disk.
    func end() async {
        close(); cancel(); drag = nil
        for _ in 0..<50 where moving != nil { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Moves one file and tells how far it is.
    fileprivate func move(_ name: String, out: Bool, _ how: @escaping (@escaping (Double) -> Void) async throws -> Void, then: @escaping (Error?) -> Void) {
        guard moving == nil else { return }
        problem = nil
        moving = Moving(name: name, out: out)
        work = Task {
            // Most files are there before anybody could read a word about it.
            let wait = Task { try await Task.sleep(for: .milliseconds(500)); withAnimation(.cifer(0.3)) { moving?.slow = true } }
            var trouble: Error?
            do { try await how { part in Task { @MainActor in self.moving?.part = part } } } catch { trouble = error }
            wait.cancel()
            withAnimation(.cifer(0.35)) { moving = nil; then(trouble) }
        }
    }

    /// macOS writes down the last folder of its save panel, in a file of preferences that ciferOS has no other use for. Where
    /// somebody saved something is nobody's business later on. The note comes a moment after the panel has closed. When it is
    /// taken away, macOS puts an empty file in its place, some seconds later.
    private static let preferences = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Preferences/\(Bundle.main.bundleIdentifier ?? "network.cifer.os").plist")
    private static var asked: Date?
    fileprivate static func forgetPlaces(after wait: Double = 1) {
        asked = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { forgetNow() }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 8) { try? FileManager.default.removeItem(at: preferences) }
    }
    static func forgetNow() {
        guard asked != nil, let id = Bundle.main.bundleIdentifier else { return }
        UserDefaults.standard.removePersistentDomain(forName: id)
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        try? FileManager.default.removeItem(at: preferences)
    }
    /// For the panic key: nobody is there a second later, so this waits for the note, but not for long.
    static func forgetBeforeTheEnd() async {
        while let asked, Date().timeIntervalSince(asked) < 0.5, CFPreferencesCopyAppValue("NSOSPLastRootDirectory" as CFString, kCFPreferencesCurrentApplication) == nil {
            try? await Task.sleep(for: .milliseconds(20))
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        }
        forgetNow()
    }
}

extension Computer {
    /// Something hangs over the window, or no longer does. This only looks at what kind of thing it is.
    func hover(_ board: NSPasteboard?) {
        let free = phase == .on && crossing.moving == nil && crossing.sheet == nil && keeper.sheet == nil && !choosingWay
        let drag = free ? board.flatMap(Crossing.look) : nil
        if drag != crossing.drag { withAnimation(.cifer(0.25)) { crossing.drag = drag } }
    }

    func bringIn(_ file: URL) {
        guard phase == .on, let desktop else { return }
        var name = Clean.fileName(file.lastPathComponent)
        crossing.move(name, out: false) { tell in name = try await desktop.bring(file, progress: tell) } then: { trouble in
            guard self.phase == .on else { return }
            if trouble is CancellationError { self.say("Not brought in.") } else if let trouble { self.say(Self.explain(trouble), "exclamationmark.circle") } else { self.say("\(Amount.short(name)) is in the Vault folder.", "checkmark") }
        }
    }

    func askToSave() {
        guard phase == .on, crossing.panel == nil, crossing.moving?.out != true else { return }       // one question at a time
        (NSApp.delegate as? AppDelegate)?.window.makeFirstResponder(nil)        // what is typed now is not for the desktop
        withAnimation(.cifer()) { crossing.choose() }
    }

    func lookForFiles() async { if let all = try? await desktop?.files(), crossing.sheet != nil { withAnimation(.cifer(0.3)) { crossing.show(all) } } }

    /// macOS itself asks where to. It also asks before a file is replaced.
    func askWhere() {
        guard case .warn(let file) = crossing.sheet, crossing.panel == nil, let window = (NSApp.delegate as? AppDelegate)?.window else { return }
        guard crossing.moving == nil else { return crossing.problem = "Another file is still on its way. Try again in a moment." }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.isExtensionHidden = false
        panel.showsTagField = false
        panel.sharingType = window.sharingType          // hidden from screenshots like the window, if that was chosen
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        crossing.panel = panel
        panel.beginSheetModal(for: window) { [weak self] answer in
            self?.crossing.panel = nil
            Crossing.forgetPlaces()
            if answer == .OK, let place = panel.url { self?.save(to: place) }
        }
    }

    /// Only a file whose warning is on the screen can be saved.
    func save(to place: URL) {
        guard phase == .on, let desktop, case .warn(let file) = crossing.sheet else { return }
        crossing.move(file.name, out: true) { tell in try await desktop.save(file, to: place, progress: tell) } then: { trouble in
            if trouble == nil { self.crossing.saved = true }
            guard self.phase == .on else { return }
            if trouble is CancellationError { self.say("Not saved.") } else if let trouble { self.crossing.problem = Self.explain(trouble) } else {
                self.crossing.close()
                self.say("\(Amount.short(place.lastPathComponent)) is on your Mac.", "checkmark")
            }
        }
    }
}

extension Amount {
    /// A long name without its middle, so that its ending stays in sight.
    static func short(_ name: String) -> String { name.count > 44 ? name.prefix(26) + "…" + name.suffix(15) : name }
}

// MARK: - In

/// The whole window takes a file: the bar and the panels too, not only the desktop's screen. The desktop hears of it when it is dropped, not before.
extension AppDelegate: NSDraggingDestination {
    func draggingEntered(_ d: NSDraggingInfo) -> NSDragOperation { computer.hover(d.draggingPasteboard); return draggingUpdated(d) }
    func draggingUpdated(_ d: NSDraggingInfo) -> NSDragOperation { computer.crossing.drag != .file ? [] : d.draggingSourceOperationMask.contains(.copy) ? .copy : .generic }
    func draggingExited(_ d: NSDraggingInfo?) { computer.hover(nil) }
    func draggingEnded(_ d: NSDraggingInfo) { computer.hover(nil) }
    func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        defer { computer.hover(nil) }
        guard computer.crossing.drag == .file, let file = Crossing.files(on: d.draggingPasteboard).first else { return false }
        computer.bringIn(file)
        return true
    }
}

/// Where the file would go, or why it cannot.
struct DropSign: View {
    let drag: Crossing.Drag
    var body: some View {
        let ok = drag == .file
        ZStack {
            Ink.night.opacity(0.88)
            RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(ok ? Ink.seal : Ink.line(0.3), style: .init(lineWidth: 2, lineCap: .round, dash: [1, 8])).padding(16)
            VStack(spacing: 0) {
                Image(systemName: ok ? "arrow.down.doc" : "nosign").font(.system(size: 36, weight: .light)).foregroundStyle(ok ? Ink.sealSoft : Ink.muted)
                Text(words.0).geist(42, 590, tracking: -0.058).padding(.top, 20)
                Text(words.1).geist(16.5, 400, tracking: -0.018).foregroundStyle(Ink.sub).padding(.top, 9)
            }
        }
        .allowsHitTesting(false)
    }
    private var words: (String, String) {
        switch drag {
        case .file: ("Drop it here.", "A copy goes into the Vault folder of this desktop.")
        case .folder: ("Not a whole folder.", "Zip it on your Mac first, then drop the zip file.")
        case .several: ("One file at a time.", "Or zip them on your Mac first, then drop the zip file.")
        }
    }
}

struct MovingNote: View {
    @Environment(Computer.self) private var c
    let moving: Crossing.Moving
    var body: some View {
        HStack(spacing: 11) {
            PartRing(part: moving.part, size: 17)
            Text("Bringing in \(Amount.short(moving.name))").geist(14, 520)
            Text("\(Int(moving.part * 100)) %").geist(14, 520).monospacedDigit().foregroundStyle(Ink.sub).contentTransition(.numericText())
            Button("Cancel") { c.crossing.cancel() }.buttonStyle(BarButton())
        }
        .padding(.leading, 17).padding(.trailing, 7).frame(height: 38)
        .smoked(19, 0.55)
    }
}

/// The logo, closing as the file arrives.
private struct PartRing: View {
    let part: Double, size: CGFloat
    var body: some View {
        let p = 0.04 + part * 0.96
        Ring(size: size, a: min(1, p * 3), b: min(1, max(0, p * 3 - 1)), c: min(1, max(0, p * 3 - 2)), track: 0.12).animation(.cifer(0.3), value: part)
    }
}

// MARK: - Out

struct SaveSheet: View {
    @Environment(Computer.self) private var c
    let sheet: Crossing.Sheet
    @State private var find = ""
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            Ink.night.opacity(0.74).contentShape(Rectangle()).onTapGesture { if c.crossing.moving == nil { close() } }
            Group {
                if let m = c.crossing.moving, m.out { way(m) } else {
                    switch sheet { case .choose: list; case .warn(let file): warning(file) }
                }
            }
            .padding(34).frame(width: 600, alignment: .leading)
            .modal()
        }
    }
    private func close() { withAnimation(.cifer(0.35)) { c.crossing.close() } }

    private var list: some View {
        let all = c.crossing.files ?? [], q = find.trimmingCharacters(in: .whitespaces), shown = q.isEmpty ? all : all.filter { $0.name.localizedStandardContains(q) }
        return VStack(alignment: .leading, spacing: 20) {
            SheetTitle("Out of this desktop", "Save a file to your Mac.", c.crossing.files == nil ? "Looking for files." : all.isEmpty ? "There is none here yet. What you put in the Vault folder or download shows up in this list." : "Which one? The newest come first.")
            if all.count > 6 {
                TextField("", text: $find, prompt: Text("Find by name").foregroundStyle(Ink.muted))
                    .textFieldStyle(.plain).geist(14.5, 480).padding(.horizontal, 14).frame(height: 40).card(14, fill: .white.opacity(0.04))
                    .focused($typing).onAppear { typing = true }
            }
            if !all.isEmpty {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) { ForEach(shown) { f in OfferRow(file: f) { withAnimation(.cifer()) { c.crossing.warn(of: f) } } } }.padding(1)
                }
                .frame(height: min(334, CGFloat(max(1, shown.count)) * 64 - 6))
                .overlay { if shown.isEmpty { Text("No file has that in its name.").geist(14, 400).foregroundStyle(Ink.muted) } }
            }
            Button("Cancel", action: close).buttonStyle(QuietButton())
        }
        .task { while !Task.isCancelled { await c.lookForFiles(); try? await Task.sleep(for: .seconds(3)) } }
    }

    private func warning(_ file: Offer) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            SheetTitle("Before you save it", "Out there, ciferOS cannot protect you.", "")
            OfferLabel(file: file).padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).card(15)
            VStack(alignment: .leading, spacing: 15) {
                point("network", "It can go online without Tor.", "Open it on your Mac, and it may show somebody who and where you are.")
                point("exclamationmark.triangle", "It can harm your Mac.", "A bad file is stuck in this desktop. On your Mac it is not.")
                point("lock.open", "It stays, and it is not locked.", "Only want to keep it? Seal it instead.")
            }
            .padding(.vertical, 2)
            if let p = c.crossing.problem { Problem(text: p) }
            HStack(spacing: 12) {
                Button("Save to Mac…") { c.askWhere() }.buttonStyle(SealButton())
                Button("Back") { withAnimation(.cifer()) { c.crossing.choose() } }.buttonStyle(QuietButton())
            }
        }
    }
    private func point(_ symbol: String, _ what: String, _ why: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.sealSoft).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(what).geist(15.5, 580, tracking: -0.02)
                Text(why).geist(14, 400).foregroundStyle(Ink.sub).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func way(_ m: Crossing.Moving) -> some View {
        VStack(spacing: 24) {
            PartRing(part: m.part, size: 96)
            VStack(spacing: 5) {
                Text("Saving \(Int(m.part * 100)) %").geist(21, 580, tracking: -0.03).monospacedDigit().contentTransition(.numericText())
                Text(Amount.short(m.name)).geist(13.5, 400).foregroundStyle(Ink.sub)
            }
            Button("Cancel", action: close).buttonStyle(QuietButton(size: 14, height: 38))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

private struct OfferLabel: View {
    let file: Offer
    var lit = false
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "doc").font(.system(size: 16, weight: .regular)).foregroundStyle(lit ? Ink.sealSoft : Ink.sub).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).geist(15, 560, tracking: -0.02).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 0) {            // however long the way to it is, its size stays in sight
                    Text(file.folder).geist(12.5, 400).lineLimit(1).truncationMode(.middle)
                    Text("  ·  \(Amount.bytes(file.bytes))").geist(12.5, 400).fixedSize()
                }
                .foregroundStyle(Ink.sub)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct OfferRow: View {
    let file: Offer
    var act: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 14) {
                OfferLabel(file: file, lit: over)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.muted)
            }
            .padding(.horizontal, 15).frame(height: 56).card(15, fill: .white.opacity(over ? 0.08 : 0.035)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}
