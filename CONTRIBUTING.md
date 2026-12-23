# Contributing

Thank you for looking in here. Bug reports, ideas and small, clear changes are welcome. Before you start on something large, open an issue, so that nobody works for nothing.

Security problems go [somewhere else](SECURITY.md).

## Build and test

You need what the [README](README.md#open-it) lists. The tests also need [Node](https://nodejs.org); version 24 was used.

```sh
./build.sh dev                        # the app with test hooks, in build/work/dev
./build.sh test                       # the checks, a few minutes
tests/run.sh build/work units plain   # only these
```

The names of the suites, and what each of them does, are in the [design](docs/DESIGN.md#testing). The tests open the app's window now and then. They never touch the real Tor network or CIFER Vault.

To look inside the desktop without the app, for example at its open windows:

```sh
build/work/ciferctl desk build/work/parts --open notes --windows 5 --run "uname -a" --shot build/work/desk.png
```

[Where things are](docs/DESIGN.md#where-things-are) is a map of the code.

## What makes a change easy to accept

- It does one thing.
- If it changes what ciferOS does, it brings a check that fails without it.
- If it changes what ciferOS promises, it changes the [threat model](docs/THREAT_MODEL.md) or the [design](docs/DESIGN.md) as well.
- It adds no dependency. The app uses Apple's frameworks and nothing else, and what runs in the machines comes from Debian and Alpine, signed.
- Words on the screen are short and plain. Somebody who has never heard of Tor should understand them.

## Never in an issue or a change

This place is public. Leave out twelve words, keys, tokens, bridge lines, sealed files, and pictures that show something personal.

## Licence

What you contribute is under the [MIT licence](LICENSE), like the rest of ciferOS's own code. Everyone here follows the [code of conduct](CODE_OF_CONDUCT.md).
