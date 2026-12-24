import SwiftUI
import CiferKit

/// Command-K. One field for apps, searches, addresses and everything ciferOS can do.
struct Palette: View {
    @Environment(Computer.self) private var c
    @State private var text = ""
    @State private var at = 0
    @FocusState private var typing: Bool

    struct Row: Identifiable { let id: String, symbol: String, title: String, detail: String; let run: () -> Void }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.38).contentShape(Rectangle()).onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Ring(size: 20)
                    TextField("", text: $text, prompt: Text("Search the web, open an app, do something").foregroundStyle(Ink.muted))
                        .textFieldStyle(.plain).geist(20, 440, tracking: -0.02).focused($typing)
                        .onSubmit { choose(at) }
                        .onKeyPress(.downArrow) { at = min(rows.count - 1, at + 1); return .handled }
                        .onKeyPress(.upArrow) { at = max(0, at - 1); return .handled }
                }
                .padding(.horizontal, 22).frame(height: 64)
                Rectangle().fill(Ink.line(0.10)).frame(height: 1)
                VStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        Button { choose(i) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: r.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(i == at ? Ink.sealSoft : Ink.sub).frame(width: 22)
                                Text(r.title).geist(15, 520)
                                Spacer()
                                Text(r.detail).geist(13, 400).foregroundStyle(Ink.muted).lineLimit(1)
                            }
                            .padding(.horizontal, 14).frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(i == at ? 0.09 : 0)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).onHover { if $0 { at = i } }
                    }
                }
                .padding(8)
            }
            .frame(width: 620)
            .smoked(24, 0.70)
            .shadow(color: .black.opacity(0.6), radius: 50, y: 24)
            .padding(.top, 110)
        }
        .onAppear { typing = true }
        .onChange(of: text) { at = 0 }
    }

    private var rows: [Row] {
        let q = text.trimmingCharacters(in: .whitespaces)
        var out: [Row] = AppItem.all.map { a in Row(id: a.id, symbol: a.symbol, title: a.name, detail: a.what) { c.open(a.id) } }
        out.append(Row(id: "vault", symbol: "lock.square", title: "Vault", detail: "What to keep") { withAnimation(.cifer(0.45)) { c.panel = .vault } })
        out.append(Row(id: "proof", symbol: "checkmark.shield", title: "Proof", detail: "What this desktop can reach") { withAnimation(.cifer(0.45)) { c.panel = .proof } })
        if c.line == .connected { out.append(Row(id: "identity", symbol: "arrow.triangle.2.circlepath", title: "New identity", detail: "New routes, empty browser") { c.newIdentity() }) }
        if c.line != .offline { out.append(Row(id: "cut", symbol: "scissors", title: c.line == .cut ? "Restore the line" : "Cut the line", detail: "⇧⌘X") { c.toggleCut() }) }
        if c.line != .connected, c.line != .cut { out.append(Row(id: "online", symbol: "arrow.trianglehead.branch", title: c.line == .offline ? "Go online" : "Another way out", detail: "Tor, a bridge or offline") { withAnimation(.cifer()) { c.choosingWay = true } }) }
        out.append(Row(id: "paste", symbol: "doc.on.clipboard", title: "Paste from Mac", detail: "Once  ⇧⌘V") { c.pasteFromMac() })
        out.append(Row(id: "copy", symbol: "arrow.up.doc.on.clipboard", title: "Copy to Mac", detail: "⇧⌘C") { c.copyToMac() })
        out.append(Row(id: "save", symbol: "arrow.up.doc", title: "Save a file to your Mac", detail: "Out of this desktop") { c.askToSave() })
        out.append(Row(id: "leave", symbol: "rectangle.portrait.and.arrow.right", title: "Leave", detail: "Keep something, or nothing") { c.askToLeave() })
        guard !q.isEmpty else { return Array(out.prefix(9)) }
        out = out.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.id.hasPrefix(q.lowercased()) }
        if let url = Self.address(q) {
            out.insert(Row(id: "go", symbol: "globe", title: q, detail: "Open in the browser") { c.open("browser", url: url) }, at: 0)
        } else {
            out.append(Row(id: "search", symbol: "magnifyingglass", title: q, detail: "Search inside Tor") { c.open("browser", url: Self.search(q)) })
        }
        return Array(out.prefix(8))
    }

    static func search(_ q: String) -> String {
        var u = URLComponents(string: "https://duckduckgogg42xjoc72x3sjasowoarfbgcmvfimaftt6twagswzczad.onion/")!
        u.queryItems = [.init(name: "q", value: q)]
        return u.url!.absoluteString
    }
    static func address(_ q: String) -> String? {
        if q.hasPrefix("https://") || q.hasPrefix("http://") { return URL(string: q)?.absoluteString }
        guard q.range(of: #"^([a-z0-9-]+\.)+[a-z]{2,}(:\d+)?(/\S*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return (q.contains(".onion") ? "http://" : "https://") + q
    }

    private func choose(_ i: Int) {
        guard rows.indices.contains(i) else { return }
        let r = rows[i]
        close()
        r.run()
    }
    private func close() { withAnimation(.cifer(0.25)) { c.palette = false } }
}
