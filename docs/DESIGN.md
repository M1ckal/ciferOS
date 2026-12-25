# How ciferOS works

Two small Linux machines and one Mac app. Apple's own hypervisor runs the machines. One of them is there only for Tor. The other is the desktop you work in, and it has no network card. The app stands between them, and it is the only thing that touches your Mac's disk.

```
 ciferOS.app
┌─────────────────────────────────────────────────────────────────────┐
│  bar, dock, Proof, Vault, sealing                                   │
│                                                                     │
│  ┌────────────────┐     switchboard      ┌──────────────────┐       │
│  │ desktop        │  two doors, counted  │ gateway          │       │
│  │ Debian 13      ├─────────────────────►│ Alpine, Tor      ├───────┼──► Tor ──► the web
│  │ no card        │  but never read      │ one card, a wall │       │
│  │ no disk        │                      │ no disk          │       │
│  └───────┬────────┘                      └────────▲─────────┘       │
│          │ what you keep                          │ the Vault's own │
│          ▼                                        │ door            │
│     sealed in memory ─────────────────────────────┘                 │
│          │                                                          │
│          ▼                                                          │
│     locked files on this Mac                                        │
└─────────────────────────────────────────────────────────────────────┘
```

## The machines

| | Gateway | Desktop |
|---|---|---|
| System | Alpine 3.25, Tor 0.4.9, lyrebird | Debian 13, 679 packages, labwc, GTK apps, Writer and Calc |
| Memory | 256 MB | A quarter of the Mac's, between 3 and 8 GB |
| Network | One card, on Apple's NAT | None |
| Disks | None. The whole system is a file in memory | Two, read-only: Debian's own packages without the parts nobody needs, and 1.7 MB with everything ciferOS adds |
| What is written | Goes to memory | Goes to memory |
| Talks to | Tor relays | The app |

Both boot the same Alpine kernel. Both close the door behind them: once they are up, no kernel module can be loaded any more. In the desktop no program is setuid, so nothing there can become root by itself.

The app reads the Proof panel's numbers back from the configuration that the hypervisor really runs. They cannot drift from the truth, because nobody types them.

## Wires

There is no network between the machines, not even a private one. They speak over vsock, the hypervisor's own sockets, and a vsock wire can only reach the Mac.

An app in the desktop talks SOCKS to a local port. A small program there ([`wires`](../image/desktop/root/usr/lib/cifer/wires)) opens a wire to the Mac and passes the bytes on. In the app, the [switchboard](../app/Sources/CiferKit/Switchboard.swift) joins that wire to one that leads into the gateway, straight to one of Tor's sockets. It counts bytes and reads none. **Cut the line** closes every pair and refuses new ones. It works even if both machines have been taken over, because it happens in neither.

| Port in the gateway | Leads to | Who can use it |
|---|---|---|
| 9150 | Tor, for the browser | The desktop, through the switchboard |
| 9050 | Tor, for everything else | The desktop, through the switchboard |
| 9250 | Tor, for CIFER Vault | The Mac only |
| 9051 | Tor's control port | The Mac only |
| 9000, 9001, 9002 | Orders, and Tor's memory in and out | The Mac only |

The desktop has two ports that the app calls. On 7001 it is told the time. On 7000, an [agent](../image/desktop/root/usr/lib/cifer/agent) opens windows, lists them, packs what you keep, and takes or hands over one file. The app treats every answer as something a stranger wrote.

## The box around Writer and Calc

LibreOffice is the largest program in the desktop after the browser, and its work is to read files that strangers made. So [`office.py`](../image/desktop/root/usr/lib/cifer/office.py) starts it in a box, with bubblewrap:

- **Files.** It sees the Vault folder, Downloads and the system. A file that lies elsewhere gets a box of its own, which also sees its folder, or only that file. The rest of the home folder is not there, and nothing can be saved next to those folders, because it would be lost without a word.
- **No way online.** The box has no network. That is not enough, because the wires to the Mac are not a network and the kernel lets every program use them. So a filter refuses every kind of socket but the local one, and io_uring, which opens sockets by another way.
- **The screen.** An ordinary window here may take pictures of the others and type into them. The box gets a door of its own to the screen (`wp_security_context_v1`), and behind that door those powers do not exist.
- **Nothing else.** No talk with other apps, no new boxes inside the box, no rights to gain.

[`cifer.xcd`](../image/desktop/root/usr/lib/libreoffice/share/registry/cifer.xcd) locks LibreOffice's own settings: no macros, no links that fetch something, no extensions. Someone who changes the settings in the program cannot change these. LibreOffice can also refuse everything that is embedded in a document. That stays off, because with it a table that is opened and saved loses its charts.

When you seal, [`unsaved.py`](../image/desktop/root/usr/lib/cifer/unsaved.py) asks Writer and Calc for a copy of everything that is not saved, also of a cell, a comment or the title of a chart that you are still typing in. It stays open as it was, and you can go on. For the moment this takes, the app holds your keys back and passes them on afterwards, because a letter that came in the middle would replace what is there. Half a formula is kept as text. In a table with several sheets a formula cannot be copied before you press Enter, because LibreOffice does not say which sheet it belongs to. Then the app tells you to finish it. The program that asks runs inside the box too. What comes out is treated like a stranger's file. A document with a password keeps it.

If Writer or Calc does not answer, the app says so and seals nothing. If you seal again within ten minutes, it goes without those documents. If LibreOffice crashes, the copies it makes for itself every three minutes are sealed instead, until you have said what to do with them.

## Opening and leaving

1. The gateway starts and loads its [firewall](../image/gateway/root/etc/cifer/wall.nft). If the firewall does not load, the machine powers off. The network card stays off.
2. You choose a way out. Only then does the app say `go`: the card comes on, and Tor starts.
3. Apart from the request for an address, only the user that runs Tor may send anything, only by TCP, and never to an address in your local network. With Snowflake, WebTunnel or meek bridges it may also use UDP and look up names, because they need that.
4. The desktop starts at the same time. It is usable before Tor is ready, and offline until then.
5. If Tor ever stops, the card goes off and stays off. A crash is either a fault or a failed attack, and both deserve a new machine.
6. When you leave, the app takes what you chose to keep, then pulls the plug on both machines. **Vanish** skips the first part.

After the Mac has slept, both machines get the right time again, and the gateway renews its address.

## Paths through Tor

Every site in the address bar gets a path of its own. Everything a page loads travels with that page. The browser does this with an add-on that gives each site a random label, new at every start of the browser, and Tor builds a separate circuit for each label. The labels are random because Tor repeats them in its list of circuits, which the app reads to draw the route. So that list does not tell the app which sites you visit. The app passes the names of the sites on to Tor without reading them. What it does see is the titles of open windows, because the dock shows them.

This is stricter than Tor Browser: `a.example.com` and `b.example.com` get different paths. It costs a few more circuits.

Other apps get a separate path for each address and port. CIFER Vault has a door of its own and never shares a path with the desktop.

Tor keeps its entry guards from one start to the next. Drawing new ones each time would sooner or later pick a bad one. The Secure Enclave locks them on the Mac.

## The browser

Firefox ESR from Debian, with [locked settings](../image/desktop/root/usr/lib/firefox-esr/cifer.cfg) and uBlock Origin. No WebRTC, no WebGL, no WebGPU, HTTPS only, resistance to fingerprinting on, UTC, English. It can add no other add-on. Search goes to DuckDuckGo's onion address.

Films play, H.264 included, with FFmpeg's decoders in a sandbox of their own. Sound goes to the Mac through PulseAudio, which starts with the first sound. It has one way out and no microphone.

Left alone, it talks to nobody. The add-on refuses any request that no page and no person asked for, and a check watches an idle browser at the far end of the line to be sure.

It is not Tor Browser. The [threat model](THREAT_MODEL.md#a-website) says what that means.

## Files in and out

There is no folder that both sides can see. A file crosses on a wire of its own to the agent, which the app opens when you move a file and closes after it. The desktop can only answer.

- **In.** You drop a file on the window. Its name and what is in it cross. Where it lies on your Mac, its dates and its tags do not. The agent puts it into the Vault folder when it is whole, and never over another file.
- **Out.** The app asks for a list of the files you can see in the desktop, and shows it. You choose one and get a warning, then macOS asks where to put it. What comes has to be exactly as big as the list said. It is written out of sight on the same disk, and appears in its place when it is whole.
- **The name** is only a name on this side: no path, no dot in front, nothing invisible, and nothing that turns the direction of reading, so that a program cannot look like a picture.
- **The mark.** Before its first byte the file gets the mark that macOS puts on downloads, so macOS checks a program before it runs. ciferOS writes that mark itself. Apple's own call would also note the app and the time in a list, and that list stays when the file is long gone.

One file at a time keeps it a decision. Several files, or a folder, can be zipped first.

## Sealing

A session is what you ticked: files, sign-ins, bookmarks, open tabs. The desktop packs it, the app seals it while it streams, and only sealed bytes ever reach the Mac's disk.

```
age v1 file, for one key of the kind mlkem768x25519
└─ zstd stream
   ├─ skippable frame: a card with name, date and counts, padded to 4 KB
   ├─ the session, a tar archive: about.json, Vault/…, browser/…
   └─ skippable frame: padding
```

- **The key** comes from twelve BIP 39 words: the standard seed, and of that the first 32 bytes. It is an age key of the new hybrid kind, so a quantum computer alone does not open what is recorded today.
- **The size** is rounded up to one of eight steps per doubling, at least 256 KB. That adds 12.5 % at most.
- **The file name** is random. Dates on the Mac are set to 1 January 2001.
- **Sealing needs no secret.** The app only needs the public half of the key, so Touch ID is asked for opening, not for sealing.
- **The Vault folder is not to be trusted.** Writer and Calc can write into it, so a program that broke into them can as well. Sealing opens folders that were shut, leaves out what has turned into a link or a pipe since it was listed, and opening a session never writes through a link. What has no place, or too long a name, gets a new name in the Vault folder.
- **Nothing is sealed that could not be opened.** A session can hold 4 GB, or a little less than fits into the desktop's memory if that is smaller. If it is more, the app says so and seals nothing. A Mac with more memory gives its desktop more, so a large session from there may not open on a smaller Mac. Then the app says that too, and the session stays as it was.
- **Opening is suspicious.** A session comes back into a new desktop, and only as files in the Vault folder and a short list of the browser's own files. Links, odd names, settings, certificates, site permissions and anything else are left out, so nothing can wait in there for the next start.

Standard tools open it: `age -d | zstd -dc | tar x`. Zstd skips the card and the padding by itself.

What is kept beyond the Vault folder: text in the editor that was never saved, as `Unsaved notes`, documents that were not saved, as `Unsaved documents`, and files elsewhere in the home folder, unless you say no. They come back inside the Vault folder. Hidden files and half-finished downloads are not kept. A file whose path is longer than Linux can open stops the sealing, and the app names its folder.

Of the browser, its history is never kept, and neither are the tabs, groups and windows you closed. A tab that is open keeps its own way back.

## CIFER Vault

The app speaks to CIFER Vault itself. The desktop never does and never sees the connection's key.

1. Bytes go from the app through a socket file, over a wire to the gateway's port 9250, and through Tor to `app.vault.cifer.network`. The Mac never looks that name up and has no other way there.
2. TLS 1.3 runs from the app to the server. The gateway and Tor's relays see noise.
3. You approve the connection inside CIFER Vault, for one room, for 8 or 24 hours. The token is sealed with your own key.
4. Files up to 48 MB go in one piece, larger ones in several. CIFER Vault accepts 50 MB per file.

CIFER Vault encrypts such uploads [on its server](https://ai-vault.cifer.network/privacy.html). That is good, but it means the server sees the bytes first. This is why ciferOS seals before anything leaves.

If sending fails, the sealed file stays on the Mac, and the app says so.

## What stays on the Mac

All in `~/Library/Application Support/ciferOS`, in a folder only you can open:

| File | What | Locked by |
|---|---|---|
| `Sealed/<id>.age` | A session. While it is being sealed it is called `<id>.half`, and a crash can leave that until the next start | Your twelve words |
| `Sealed/<id>.card` | Its label: name, date, how much is in it, and its place in the Vault | Your twelve words |
| `Sealed with an older key` | The same, set aside when you started with a new key | The older twelve words |
| `key` | The twelve words | The Secure Enclave, and your finger or password. Beside them in plain text: the public half of the key, and whether you wrote the words down |
| `link.age` | The connection to CIFER Vault | Your twelve words |
| `guards` | Tor's entry guards | The Secure Enclave |
| `route.json` | Tor, bridge or offline, your bridge lines, and whether the window hides from screenshots | Nothing. It is plain text |

For each connection to CIFER Vault the app also makes a socket file in the Mac's temporary folder. It is gone as soon as the connection stands.

A file you save to the Mac lies where you put it, and is not locked. If the app crashes halfway, half of it can stay in the folder that macOS keeps for unfinished files. The panel that asks where to put it notes the last folder in the app's preferences. The app deletes that note a second later, also when you vanish, and after a crash at its next start. macOS also has one list of recent folders for the panels of all apps. That one is not ours to change.

## A limit that shaped it

Apple runs each machine in a process that may hold 256 open files, and the process ends when it needs one more. Every wire costs one, and two while it opens. A web page could open enough connections to end your desktop. So there are never more than 104 wires, never more than 16 opening at once, and the browser holds at most 64 connections. Whoever comes later waits a moment.

## Building

`./build.sh` needs Apple's compiler and nothing else. It boots a small Linux in memory, and that machine builds the other two.

- **Alpine's base system** is pinned by hash. It holds Alpine's keys, and they vouch for the kernel and every package.
- **The kernel** is the newest one that Alpine has signed. Alpine deletes old ones, so a pinned one would soon stop the build. [`build/pins`](../build/pins) names the oldest one it accepts.
- **Debian's packages** are checked with Debian's keys. No package comes from anywhere else. The build stops if it is left with one for which Debian has something newer.
- **An update starts with ciferOS itself.** `./build.sh update` pulls this repository, and the new script does the rest. If git cannot bring the newest, it stops there and says why.
- **The app knows its age.** The day of the last fetch is written into it, and the first screen goes by that.
- **The system files repeat.** Building the same packages twice gives the same kernel, gateway and desktop, byte for byte.
- **A new build does not end an open evening.** It is made beside the old app and swapped in at the end.
- **What ciferOS adds** lies in a disk of its own, so it can be read in one go: see [`image/desktop/root`](../image/desktop/root).

## Testing

`./build.sh test` never touches the real Tor network. It starts a third machine with a Tor network of its own, a name server and a few web sites, and plugs the gateway into that. A tap in the cable sees every packet the gateway sends.

CIFER Vault is played by a [stand-in](../tests/mock-vault.mjs) that answers the way the real one does and is strict about every request. Version 0.1 was tested with CIFER Vault's own server code as well, which is not public. The tests need [Node](https://nodejs.org).

| Suite | What it does |
|---|---|
| `units` | Age files, words, padding, the Vault's answers, and a whole conversation with it. Files that cross: their names, sizes and mark |
| `plain` | The app you use takes no orders from the tests. The build that does answers the same questions the other way round. The machines are the same in both: they know a few test orders, and refuse them unless the tests started them |
| `signed` | Twelve ways to pass off another kernel package as the right one. All are refused. Then which kernel the build takes: the newest, and never one that is older than yours |
| `update` | Runs `./build.sh` with small stand-ins for GitHub, the compiler and the build machine. An update has to bring the newest ciferOS and renew every part that is made from something newer. If git refuses, nothing may change |
| `age` | Seals here, opens with the official age tool, and the other way round |
| `sdk` | Checks the stand-in against CIFER's own SDK, if you have it |
| `gateway` | Tries to get out of the gateway as everybody but Tor, then ends Tor. Watches the cable |
| `bridge` | Connects through an obfs4 bridge. The cable must see that one address and nothing else, also when the bridge is dead |
| `memory` | Tor's guards come back after a restart, and a memory that is broken does no harm |
| `desktop` | Tries to get out of the desktop, watches an idle browser, plays two films, seals and opens |
| `life` | Sleeping, a crash of its helper, many connections at once, the line cut |
| `hostile` | A desktop that lies to the Mac: floods, forged answers, nested JSON, files that are not what they were said to be |
| `office` | Tries to get out of the box around Writer and Calc, and does the same without the box to see that the ways are real. Opens a macro and a link to a file next door, and does the same without our locks. Counts and seals what nobody saved, also when the program hangs, crashes or cheats. Swaps files for links while they are sealed and opened. Types in cells, comments and the title of a chart while they are sealed, and goes on after that |
| `app` | Eight evenings with the real app, and whether the screen says what is true |
| `nat` | The real network card instead of the cable. Only when you ask for it (`tests/run.sh build/work nat`), because it makes one connection to 1.1.1.1 |

## Where things are

| | |
|---|---|
| [`app/Sources/CiferKit`](../app/Sources/CiferKit) | Machines, wires, Tor, sealing, CIFER Vault |
| [`app/Sources/ciferOS`](../app/Sources/ciferOS) | What you see |
| [`app/Sources/ciferctl`](../app/Sources/ciferctl) | The build's tool, and the attacks |
| [`image/gateway`](../image/gateway) | The gateway |
| [`image/desktop`](../image/desktop) | The desktop |
| [`image/testnet`](../image/testnet) | The private Tor network |
| [`tests`](../tests) | What `./build.sh test` runs |
| [`tools`](../tools) | The key without ciferOS, and what drew the icon, the pictures and the map |
