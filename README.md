<p align="center"><img src="docs/images/desktop.jpg" alt="The ciferOS desktop, connected through Tor" width="100%"></p>

<h1 align="center">ciferOS</h1>

<p align="center"><b>Your Mac forgets. Your Vault remembers.</b></p>

<p align="center">
  <a href="#open-it">Open it</a> ·
  <a href="#an-evening-with-ciferos">An evening</a> ·
  <a href="#cifer-vault">CIFER Vault</a> ·
  <a href="#what-it-does-not-do">Limits</a> ·
  <a href="docs/DESIGN.md">Design</a> ·
  <a href="docs/THREAT_MODEL.md">Threat model</a>
</p>

A private computer inside a Mac app. You open it, work, and leave. Everything it does goes through Tor. It has no disk to write to, so when you leave there is nothing to erase. What matters, you seal with twelve words that only you have, and keep in CIFER Vault or on your Mac.

It is inspired by [Ombra](https://github.com/ombra-os/ombra) and shares no code with it.

> **Version 0.1. Nobody outside has audited it.** It has been tested on one Mac, with a private Tor network and with CIFER Vault's own server code. The real ones have only been tried briefly. Read [what it does not do](#what-it-does-not-do) before you rely on it.

## Open it

| You need | |
|---|---|
| Mac | Apple silicon, macOS 26 or later. Tested on one Mac, an M6 with macOS 27.2 |
| Tools | Apple's developer tools. Built and tested with Xcode 27.3 |
| Disk | About 2.5 GB to build. The app itself is 524 MB |

```sh
git clone https://github.com/M1ckal/ciferOS.git
cd ciferOS
./build.sh run
```

The first build takes a few minutes, because it fetches Linux from Alpine and Debian (directly, not through Tor) and checks their signatures. After that it takes seconds. It asks for no password, installs nothing, and writes only inside this folder.

### Keep it fresh

```sh
./build.sh update
```

It brings what is new in ciferOS itself, fetches the newest Linux, browser and Tor, and builds the app again in `build/out`. Like the first build, it goes out directly, not through Tor. Then quit ciferOS and open the new one.

The browser alone gets security fixes about every two weeks, so that is a good rhythm. After two weeks the first screen reminds you. It goes by its own age and asks nobody.

The command does the same as `git pull` and then `./build.sh packages`. Use those two if you want to read what is new before you build it.

## An evening with ciferOS

<table>
  <tr>
    <td width="50%"><img src="docs/images/launch.jpg" alt="Choosing a way out"><br><sub><b>Choose your way out.</b> Tor, Tor through a bridge, or stay offline. Nothing touches the network before you click.</sub></td>
    <td width="50%"><img src="docs/images/notes.jpg" alt="Writing a note"><br><sub><b>A desktop that has never met you.</b> It is there in about two seconds. Browser, files, notes, passwords, Writer and Calc for Word and Excel files, a tool that blacks out parts of a picture, and one that strips hidden data from files.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/proof.jpg" alt="The Proof panel"><br><sub><b>See for yourself.</b> Proof counts what the desktop has, draws your route, and tries to break out from the inside.</sub></td>
    <td width="50%"><img src="docs/images/palette.jpg" alt="The command palette"><br><sub><b>Press ⌘K for anything.</b> A new identity, one paste from the Mac, or the line cut in an instant.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/leave.jpg" alt="Choosing what to keep"><br><sub><b>Keep anything?</b> Files, sign-ins, bookmarks, open tabs. Notes and documents you never saved are kept with your files, and it tells you about files you left elsewhere.</sub></td>
    <td width="50%"><img src="docs/images/sessions.jpg" alt="Sealed sessions on the first screen"><br><sub><b>Come back.</b> Open a sealed session in a new desktop and carry on, sign-ins and open tabs included.</sub></td>
  </tr>
</table>

The pictures were taken on a private test network, and the countries on the route are stand-ins.

## What the desktop can reach

| | |
|---|---|
| Network card | None. Two doors lead out, and both lead to Tor |
| Disk it can write to | None. It runs from memory, over two read-only images |
| Shared folder, camera, microphone | None |
| Your clipboard | Only what you send across yourself, for one paste |
| Your files | Only a copy of the one you drop on the window |
| The bar, the dock and the Vault screens | Drawn by the Mac, outside the desktop. All it can add to them is words and numbers, such as the titles of its windows |

Tor runs in a second, smaller machine with its own firewall. If Tor stops, that machine switches its network card off. The desktop never had one.

## Files in and out

- **In:** drop a file from the Finder on the window. A copy goes into the Vault folder.
- **Out:** press ⌘K, type `save` and choose **Save a file to your Mac**. The button is also in the Vault panel. ciferOS warns you first, then macOS asks where to put it.

One file at a time, and only when you do it. The desktop cannot ask for a file or send one, and there is still no shared folder.

## Word and Excel files

Double-click a Word or Excel file and it opens in Writer or Calc, both from LibreOffice. In the dock they are called Documents and Spreadsheets. What you save stays a Word or Excel file.

A document from a stranger can be a trap, so these two run in a box. They see the Vault folder, Downloads and the folder of the file you open, and nothing else of yours. Save your work in the Vault folder or in Downloads. They have no way online, not even through Tor. Macros do not run, and a document cannot fetch anything from outside. For the same reason a link in a document does not open. Right-click it, choose *Copy Hyperlink Location* and paste it into the browser. In Calc, double-click the cell first. If the word is underlined in red, choose *Ignore All* first.

If you seal without saving first, your documents are sealed with your files, in a folder called `Unsaved documents`.

## CIFER Vault

Sessions are locked on your Mac before they leave it. CIFER Vault holds the locked file and has no key to it.

1. Press ⇧⌘2 and choose **Connect**. A code appears.
2. Type it in CIFER Vault: on a phone under **More → Enter agent code**, on a computer under **Connect an AI → Enter agent code**. CIFER Vault asks "Connect your AI agent?", because ciferOS uses the door that agents use. Choose one room and turn on **Allow adding new files**. Turn on **Manage files** as well if replaced sessions should move to the room's Trash.
3. The connection ends by itself after 8 or 24 hours, as you chose. Connect again when you need it.

| The Vault can see | The Vault cannot see |
|---|---|
| Your account, and when you seal or open | What is inside, or what you named it |
| A random name, such as `ciferOS session 7F3A-9C2E.age` | Which sites you use |
| A rounded size | Where you are. It sees a Tor exit |

You can do without it: choose **This Mac**, and the locked file stays here.

## Your twelve words

They are the key to everything you seal. On your Mac the Secure Enclave guards them, and Touch ID or your password opens them. Write them down and keep them away from the Mac. If you lose both, nobody can open your sessions, and neither can CIFER.

You do not need ciferOS to open what you sealed. Ordinary programs do it: Python, [age](https://github.com/FiloSottile/age) (tested with 1.4) and zstd.

```sh
python3 tools/recover.py > key.txt
age -d -i key.txt "ciferOS session 7F3A-9C2E.age" | zstd -dc | tar x
```

## Keys

| | |
|---|---|
| ⌘K | Anything |
| ⇧⌘V | Paste from the Mac, once |
| ⇧⌘C | Copy to the Mac |
| ⇧⌘U | New identity: a new browser and new paths |
| ⇧⌘X | Cut the line, or restore it |
| ⇧⌘1, ⇧⌘2 | Proof, Vault |
| ⌃⌘F | Full screen |
| ⌥⌘⌫ | Vanish. No question, no second chance |

Inside the desktop ⌘ works as on a Mac: ⌘C, ⌘V, ⌘S, ⌘T, ⌘W. ⌘` goes through its windows.

## Next to Ombra

| | ciferOS | Ombra |
|---|---|---|
| Comes as | One Mac app, 524 MB, built on your Mac | Two ready-made machines for VMware Fusion or UTM, about 7.7 GB to download and 45 GB free |
| The desktop's way out | No network card, only wires to Tor | One network card, on a private link to the gateway |
| When you leave | Everything is gone except what you sealed or saved to the Mac | Your choice at every start: gone, or kept |
| Things are kept | In CIFER Vault, or as locked files on the Mac | On the desktop's encrypted disk |
| Tor bridges | Yes | No |
| Browser | Firefox from Debian, hardened | Tor Browser |
| Also has | Writer and Calc, for Word and Excel files | OpenPGP, OnionShare, Electrum, Feather, SimpleX |
| Updates | You build again, and it reminds you | Signed, from inside |

Take Ombra if you need Tor Browser, a wallet, a messenger or a desktop that stays.

## What it does not do

- **It is not Tor Browser.** Tor Browser's users all look alike. This hardened Firefox has no such crowd, so a determined site can recognise it. It cannot learn your address from it.
- **It does not hide that you use Tor,** unless you go through a bridge. In some countries that matters.
- **It does not protect you from your own Mac.** Whoever controls the Mac sees what you see. So does any program that may record the screen, unless you turn on View → Hide from Screenshots and Screen Sharing. macOS also remembers that the app was opened, and may put a machine's memory in its encrypted swap file.
- **It does not make you anonymous where you sign in.** That includes CIFER Vault, which knows your account.
- **It does not protect a file you save to your Mac.** There it can go online without Tor, and a bad one can harm your Mac. It stays there, unlocked, until you delete it. If you only want to keep a file, seal it.
- **It is not Microsoft Office.** Writer and Calc open Word and Excel files, but a complicated layout can shift, and a file that needs its macros will not do its work. PowerPoint files do not open.
- **It does not update itself.** It reminds you after two weeks. Then it is up to you to [update it](#keep-it-fresh), which brings the security fixes for ciferOS, Linux, the browser and Tor.

**Not tried yet:** a whole evening on the real Tor network with the real CIFER Vault, bridges other than obfs4, a Mac that really goes to sleep, and a Developer ID signature. The [threat model](docs/THREAT_MODEL.md) goes through all of it.

## Check it

```sh
./build.sh test
```

This builds a private Tor network, plays the intruder on both machines, and spends eight evenings with the app. It takes a few minutes and opens the app's window now and then. After the first time it needs no internet. It also needs [Node](https://nodejs.org) (tested with 24). What it tries is written down in [`tests`](tests) and [`app/Sources/ciferctl`](app/Sources/ciferctl).

## Taking part

Bug reports, ideas and changes are welcome: [how to contribute](CONTRIBUTING.md). If you found a hole, please [report it privately](SECURITY.md).

## Credits

The idea of two machines with one way out comes from [Ombra](https://github.com/ombra-os/ombra) by Xen (GPL-3.0). ciferOS stands on [Tor](https://www.torproject.org), [lyrebird](https://gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird), [Debian](https://www.debian.org), [Alpine](https://alpinelinux.org), [Firefox](https://www.mozilla.org/firefox/), [uBlock Origin](https://github.com/gorhill/uBlock), [labwc](https://labwc.github.io), the [GNOME](https://www.gnome.org) apps, [LibreOffice](https://www.libreoffice.org), [bubblewrap](https://github.com/containers/bubblewrap), and the [age](https://age-encryption.org) file format. The typeface is [Geist](https://vercel.com/font), the words are those of [BIP 39](https://github.com/bitcoin/bips/blob/master/bip-0039.mediawiki), and the map is drawn from [Natural Earth](https://www.naturalearthdata.com).

## Licence

ciferOS's own code is under the [MIT licence](LICENSE). It does not cover:

- **the name CIFER, its logo and the pictures,** in `assets`, in `docs/images`, on the desktop's background, and wherever the code draws the ring. They belong to CIFER.
- **Geist.** It is under the [Open Font License](assets/fonts/OFL.txt).
- **the Linux packages** that the build fetches. They keep their own licences, and whoever passes the finished app on has to offer their source as well.
