# Working in this repository

## Never commit

Do not run `git commit` or `git push`. Stage if asked, and supply the message
text. The commit is the user's.

## Nothing personal in a repository file

No home directories, no machine-specific paths, no defaults inferred from where
the user happens to keep things. A script that needs a path takes it as an
argument. Symlinks that point outside the repository are not a solution to
anything.

## A test that fabricates its inputs is not a test

If a harness cannot get what it needs, it says what is missing and stops. It
does not substitute something made up and then report a pass. Applies to ROM
images, device responses and anything else a test stands on.

## What a document says

Documents state what is true today. Do not write a promise about future work
into a README, a changelog, a specification, a commit message or a comment —
not "comes later", not "to be added", however hedged. Say it in chat instead.

## Adding an application

Adding one under `reference/host/` means all of:

- a job in `.github/workflows/build.yml`, plus a test leg when it has a
  `test/run.sh`
- an `app.json` in its directory when the binaries are a deliverable — see
  `RELEASE.md`
- an entry in `README.md`, in `reference/host/README.md`, and in
  `reference/host/<arch>/README.md` — all three
- its own README, covering what it does, what it needs, how to build it and
  how to test it

## Layout

- `spec/` — the protocol. Another session may be working in here. Do not touch
  it unless the task is the specification itself.
- `reference/host/6502/rbcp/` — the 6502 library: `rbcp_core.s` plus one module
  per command under `cmd/`, built into `rbcp.lib` with `ar65` so a host links
  only the commands it calls. Adding a command means adding a file.
- `reference/host/6502/<app>/` — one application each, with `rbcp_config.s`
  holding its ROM address, size, command page and back-channel region.
- `reference/host/68k/rbcp/` — the 68K RBCP library, a single file the
  application includes.
- `reference/host/68k/amiga-common/` — the routines every Amiga application
  shares, one file per subject. A file with strings of its own has a `_data.s`
  beside it.
- `reference/host/68k/amiga-boot/` — the Amiga bootloader, with its own
  `rbcp_config.s`, `amiga_config.s` and `amiga_defs.s`.
- `reference/host/x86/romsel/` — a DOS application, built with Open Watcom's
  `wmake`. `GNUmakefile` catches `make` and says to use `wmake`.
- `host-apps/` — applications that are not reference implementations.
- `tools/publish.py` — copies release artefacts into a `one-rom-images`
  checkout and updates its manifests. See `RELEASE.md`.

`build/` is ignored everywhere. Nothing else is generated into the tree.

## Writing

- A routine carries a banner comment giving its purpose, the registers it takes
  and returns, and the ones it clobbers.
  `reference/host/68k/rbcp/rbcp.s` is the model for 68K,
  `reference/host/6502/rbcp/cmd/` for 6502.
- A comment says why, or says the thing the code cannot. It does not narrate
  the instruction under it or the history of the code.
- A README covers the ground listed under **Adding an application**. Tables
  for images, keys and build switches. Match the length and the detail of the
  ones already here.

## Toolchains

- 6502: cc65 (`ca65`, `ld65`, `ar65`), from `brew install cc65` or `apt install
  cc65`.
- 68K: `vasmm68k_mot`, built from the tarball at
  http://sun.hasenbraten.de/vasm/ with `make CPU=m68k SYNTAX=mot`. The Amiga
  bootloader's 32-bit build also requires Python 3.
- Z80: zmac, built from http://48k.ca/zmac.zip with `make` in its `src`
  directory. It requires bison, and on macOS `make YACC="bison -y"`. The
  TRS-80 driver's relocation table requires Python 3.
- Apple II testing: MAME, plus the machine's ROM files, which are not in the
  repository and must be supplied as a path.
- C64 and VIC-20 testing: MAME, plus the machines' ROM files, which are not in
  the repository and must be supplied as a path.

## Running MAME

MAME's default on macOS is fullscreen, which opens a new Space and drags the
desktop across to it. `-video none` on its own does not stop that, because SDL
still brings the real video subsystem up.

- `SDL_VIDEODRIVER=dummy` in the environment, every time.
- `-video none`, unless a snapshot is needed, and then `-video soft -window
  -nomaximize`. A snapshot comes out correctly under the dummy driver.
- `-sound none -skip_gameinfo -nothrottle`.
- `-cfg_directory`, `-nvram_directory` and `-snapshot_directory` under
  `build/`, so a run writes nothing outside the tree.
- Bound the run with `-seconds_to_run` or exit from the Lua script.

`reference/host/6502/apple2-boot/test/run.sh` does all of this.

## Before saying it works

Build it. Run it. Say which of the two you did, and on what. "It should work"
is not a report.
