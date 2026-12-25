# What ciferOS protects you from, and what it doesn't

Version 0.1. Nobody outside has checked this yet. If something here is wrong, that is a bug.

ciferOS is made for one situation: you want to do something on your own Mac without it being tied to your name, your address or your Mac, and without leaving it lying around afterwards.

| Who | What they learn | What they don't |
|---|---|---|
| [A website](#a-website) | That someone comes through Tor with an unusual browser | Your address, your Mac, what you do elsewhere |
| [Your network](#your-network) | That your Mac speaks to Tor, when, and how much | Where you go and what you do there |
| [Tor's relays](#tor-itself) | The first one your address, the last one the site | Both at once, unless they work together |
| [A bad file or app](#a-bad-file-or-app-in-the-desktop) | Everything in that desktop | Your address, your Mac, your other sessions, unless you [save it to the Mac](#files-you-move) |
| [CIFER Vault](#cifer-vault) | Your account, when you seal, a rounded size | What is inside, what you called it, where you are |
| [Someone with your Mac](#someone-with-your-mac) | That you have ciferOS, and when it ran | Your sessions, without your finger or your Mac's password |

## A website

It sees a Tor exit, the time zone UTC, English, and a Linux Firefox whose page area comes in standard steps. It gets no WebRTC, WebGL, WebGPU, battery or sensors to look at, and pictures it draws to measure your Mac come back scrambled. It can find out which fonts Debian brings, but not the one ciferOS adds. Each site has cookies of its own and a path through Tor of its own.

**It is still not Tor Browser.** Millions of people share Tor Browser's fingerprint. Almost nobody shares this one: a Firefox from Debian, with uBlock Origin, behind Tor. Two sites that compare notes, or one site you visit twice, may work out that it is the same rare browser. A new identity changes your paths and forgets your cookies, but it is the same kind of browser again. If you need to vanish in a crowd, use Tor Browser.

If you sign in, the site knows who you are. Do one thing per desktop, and leave in between.

If a site breaks out of the browser, it is a [bad app in the desktop](#a-bad-file-or-app-in-the-desktop).

## Your network

Your internet provider, the owner of the Wi-Fi or your employer sees a connection from your Mac to a Tor relay, with times and amounts. With a bridge it looks like something else, but someone who hunts for bridges may still find out. Using Tor is restricted in some countries. Find out what applies where you are before you connect.

It sees nothing else. Nothing in ciferOS asks your network for a name, not even for CIFER Vault, except for the bridge kinds that need it (Snowflake, WebTunnel, meek). Stay offline, and there is nothing to see at all.

**Building and updating are different.** They fetch packages from Alpine and Debian directly, not through Tor, so your network can see that. So does the first run of the tests.

## Tor itself

The first relay knows your address, the last one knows the site. Someone who watches both ends can match them by time and amount. No Tor software prevents that. ciferOS keeps the same first relays from one start to the next, as Tor advises, because drawing new ones every time would sooner or later pick a bad one.

If someone breaks into Tor, they are in the gateway. There they can connect to anyone without Tor, learn your real address, and see which sites you visit. That is the worst thing that can happen to your anonymity here. The firewall holds back everybody else in the gateway, but Tor itself needs its way out. What you do on those sites stays encrypted, and the gateway has no disk and is gone when you leave.

## A bad file or app in the desktop

Assume it can do everything you can do in that desktop: read your open files, take your sign-ins, use the passwords you unlock, and send it all through Tor. Offline it can send nothing.

**Word and Excel files have less to work with.** Writer and Calc run in [a box](DESIGN.md#the-box-around-writer-and-calc). Something that breaks into them can read, spoil and add files in the Vault folder, in Downloads and in the folder of the document. It cannot send them anywhere, not even through Tor, and it does not get your sign-ins, your saved passwords or your other windows. For that it would first have to break the Linux kernel, or wait until you open a file it left behind with another app. It can read what you copied last, as soon as its window is in front. If you edit a stranger's document and send it back, it could carry something along, so keep what matters in another desktop.

It has no network card, so it cannot look up your address or see your home network. It cannot read your Mac's clipboard. It cannot become root by itself, and root would find no network card either. The bar, the dock, the Vault screens and your twelve words belong to the Mac, outside the desktop.

It cannot settle down. A session you keep is only files and the browser's data. Programs, settings, add-ons, trusted certificates and site permissions are left out, when it is sealed and again when it is opened. But it can spoil the data you keep. If a desktop behaves oddly, vanish, and go back to an older session.

It would have to break Apple's hypervisor to reach the Mac. The app treats every answer from the desktop as hostile, and one of the tests is a desktop that lies and floods.

## Files you move

Nothing crosses by itself. You drop a file on the window, or you choose one and save it to the Mac.

**A file you bring in can tell who you are.** It keeps what is inside it, such as the name of its author or the place where a photo was taken. Its own name can tell as well. *Clean files*, in the dock, removes hidden data. A document you write here does not hold your name, but it does say that LibreOffice on Linux made it, and when. *Clean files* removes the time and the version, but an expert can still tell LibreOffice's hand, and an .ods file can keep the day. It cannot clean .doc, .xls and .rtf, so save those as .docx or .xlsx first. Every program in the desktop can read the file and send it on.

**A file you save is out of ciferOS's hands.** Opened on your Mac, it can go online without Tor and show your address. A bad one can harm your Mac. The app says so each time, before it asks where to put the file. It also marks the file as a download, so macOS checks a program before it runs. That does not make a document safe. The file stays there, unlocked, until you delete it, and the goodbye reminds you of that. If you only want to keep it, seal it.

## CIFER Vault

Sessions are locked on your Mac, with keys CIFER does not have. The Vault, and everyone in the room you chose, can see the file's random name, its rounded size and when it came. They can delete it or put an older one back. They cannot read it, and cannot change it without you noticing.

The Vault knows which account sealed it. ciferOS hides where you are, not who you are, from a service you sign in to.

**Forged sessions.** The file format does not say who locked a file. Someone who has your public key could make a session that opens on your Mac. That key is not published, and lies on your Mac next to the locked one. A forged session is treated like any other: data only, in a new desktop.

## Someone with your Mac

**You closed ciferOS.** They find the app, how many sessions you have and how large they are, your choice of route, your bridge lines, whether you wrote your words down, and the files you saved to the Mac. Opening a session takes your finger or your Mac's password. **Whoever knows your Mac's password can open everything.** Turn on FileVault, and choose a good password.

**You are using it.** They see what you see. Vanish (⌥⌘⌫) takes about a tenth of a second and asks nothing.

**They have control of the Mac,** through malware or because it is not really yours. Then they can watch the screen and the keyboard, and nothing here helps.

**They make you open it.** There is no second set of words that opens something harmless. They can see that locked files exist.

## What stays on the Mac

ciferOS keeps its things in `~/Library/Application Support/ciferOS` and nowhere else. [The list](DESIGN.md#what-stays-on-the-mac) is short, and says what is locked and what is not. A file you save to the Mac lies where you put it. macOS writes things of its own that no app can prevent:

- that the app was opened, and when, in its system log
- a line in `/var/db/dhcpd_leases` for each time you connect: a random hardware address and a time
- the machines' memory, if it runs short, in its encrypted swap file
- on a MacBook that sleeps deeply or runs out of battery, possibly all of its memory. Leave ciferOS before you close the lid
- a report if the app or one of its machines crashes: when, and where in the code
- on each file you save to the Mac, a mark that tells macOS which app wrote it
- the folder you saved it in, in the list of recent folders that all apps share

Deleting the app and that folder removes what is ours.

## What you have to trust

- **Apple,** for the chip, macOS, the hypervisor and the Secure Enclave.
- **Debian, Alpine, Mozilla and the Tor Project,** for the programs. The build checks their signatures, and refuses a package that was changed.
- **This code.** About 6,000 lines run on your Mac, and 3,000 lines of scripts and settings in the machines. You build it yourself, so you can read it first. `./build.sh update` fetches the newest and builds it in one go. To read that first as well, [take the two steps one by one](../README.md#keep-it-fresh).

You do not have to trust CIFER with your content.

## Known weaknesses

- **It ages.** Nothing updates itself, and a browser that is two months old has known holes. After two weeks the first screen asks you to [update it](../README.md#keep-it-fresh). It goes by its own age. It does not look on the internet for something newer, because that question would tell somebody that you use ciferOS.
- **An old Alpine could be passed off as new.** Alpine's package list is signed but has no expiry date. Someone who controls the download server could hold back a fix. They cannot take you backwards with the kernel: one that is older than yours, or than the one this repository names, is refused. Debian's list of security fixes expires after a week, and the build checks that.
- **Apps in the desktop are not walled off from each other.** The browser has its own sandbox, and Writer and Calc have a box. The others share one user.
- **Screenshots and screen sharing show the window.** Any program you allow to record the screen sees it, your twelve words included while they are open. View → Hide from Screenshots and Screen Sharing asks macOS to leave the window out, and ciferOS remembers that. Tried by hand on macOS 27.2, another program then got an empty picture, in each of three ways. That is up to macOS, not to ciferOS. If you work on this Mac from elsewhere, you will not see the window either.
- **The signature is local.** The app is signed on your Mac and for your Mac. macOS cannot tell anyone else who made it.
- **A program in the desktop can end that desktop.** You lose what you have not sealed.

## Not tested yet

Everything was tested on one Mac, on a private Tor network, with a stand-in for CIFER Vault and with CIFER Vault's own server code. That code is not public, so the tests here bring only the stand-in. That leaves:

- a whole evening on the real Tor network with the real CIFER Vault. Both have only been tried briefly
- Snowflake, WebTunnel and meek bridges. Only obfs4 was tried
- what comes out of the loudspeakers. Sound was followed up to the virtual sound card
- a Mac that really goes to sleep. It was simulated
- the Touch ID question itself, which needs a finger
- other Macs than the one it was made on, and a real Retina screen. That was simulated
