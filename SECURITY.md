# Security

ciferOS makes a few promises. If one of them can be broken, please tell us before you tell everyone.

## How to report

Use GitHub's private form: **[Report a vulnerability](https://github.com/M1ckal/ciferOS/security/advisories/new)**. Only the people who look after ciferOS can read it. Please don't open a public issue.

It helps to know:

- what you did, step by step, and what happened
- which commit you built (`git rev-parse --short HEAD`), and whether you changed anything
- your chip and your version of macOS

Leave out your twelve words, your bridge lines, your files, and anything else that says who or where you are.

## What counts

Anything that makes a sentence in the [threat model](docs/THREAT_MODEL.md) untrue. For example:

- traffic that leaves the Mac past Tor, or a name that is looked up outside of it
- a desktop that learns the Mac's address, or reaches the Mac, its files or its clipboard
- a sealed session that opens without its key, or says more about itself than it should
- something left on the Mac that is not on [the list](docs/DESIGN.md#what-stays-on-the-mac)
- a build that accepts a package somebody changed

Some weaknesses are [known already](docs/THREAT_MODEL.md#known-weaknesses).

## What belongs to others

Holes in Tor, Firefox, Debian or Alpine are theirs to fix. Once they have, `./build.sh update` brings the fix.

CIFER Vault is a service of its own, with other people's files in it. Please don't try anything on it. The tests bring a [stand-in](tests/mock-vault.mjs) that you can treat as badly as you like.

## Versions

Only the newest commit on `main` gets fixes. [Two commands](README.md#keep-it-fresh) bring you there.
