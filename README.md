# ROM Bus Control Protocol (RBCP)

RBCP enables bidirectional communication between a host computer and an RBCP-capable ROM emulator using only the ROM address and data buses — no additional hardware required.

This allows a host system to query and modify the state of the emulated ROM installed within it, allowing a wide range of applications, including:

- Remote debugging of code running on real retro systems
- ROM based bootloaders (think `grub` for the C64)
- Dynamic ROM patching for games, demos and other applications
- Controlling digital lines and LEDs attached to the ROM emulator
- Streaming logs out of the ROM emulator's USB port

RBCP is supported by [One ROM](https://onerom.org), the most flexible replacement ROM for your retro systems.

As well as the core [specification](spec/rbcp.md), this repo also contains many reference applications, for systems including:

- Apple II
- VIC-20
- Commmodore 64
- Amiga A500

## Contents

- [`spec/rbcp.md`](spec/rbcp.md) — The RBCP specification
- [`reference/host/`](reference/host/README.md) — Reference host implementations
  - [`6502/rbcp/`](reference/host/6502/rbcp/README.md) — Generic 6502 RBCP routines which can be used on any 6502 based system
  - [`6502/c64-boot/`](reference/host/6502/c64-boot/README.md) — A sample C64 kernal bootloader using RBCP
  - [`6502/vic20-boot/`](reference/host/6502/vic20-boot/README.md) — A sample VIC-20 kernal bootloader using RBCP
  - [`6502/c64-pipe-test/`](reference/host/6502/c64-pipe-test/README.md) — A C64 pipe throughput test, a ROM measuring how many bytes the machine can push through an RBCP pipe
  - [`6502/vic20-pipe-test/`](reference/host/6502/vic20-pipe-test/README.md) — A pipe throughput test for a VIC-20
  - [`6502/apple2-pipe-test/`](reference/host/6502/apple2-pipe-test/README.md) — A pipe throughput test for an Apple IIe
  - [`6502/pipe/`](reference/host/6502/pipe/README.md) — Pipe throughput test shared 6502 routines, and the script that receives the stream
  - [`6502/c64-led-test/`](reference/host/6502/c64-led-test/README.md) — A C64 LED tester, driving a device's LEDs and showing on screen what each one should be doing
  - [`6502/apple2-boot/`](reference/host/6502/apple2-boot/README.md) — An Apple II bootloader, picking between monitor, dead test and other images, in a 2KB F8 ROM on a II or II+ and an 8KB EF ROM on a IIe
  - [`6502/apple2-boot/test/`](reference/host/6502/apple2-boot/test/README.md) — An emulated RBCP device in MAME's Lua, which runs the Apple II bootloader against an emulated machine with no hardware attached
  - [`6502/c64-boot/test/`](reference/host/6502/c64-boot/test/README.md) — A test harness that runs every C64 and VIC-20 image under MAME against an emulated RBCP device
  - [`6502/c64-rbcp-stress/`](reference/host/6502/c64-rbcp-stress/README.md) — A C64 RBCP reliability meter, showing how well RBCP works on the C64.
  - [`6502/vic20-rbcp-stress/`](reference/host/6502/vic20-rbcp-stress/README.md) — An RBCP reliability meter for a VIC-20
  - [`6502/apple2-rbcp-stress/`](reference/host/6502/apple2-rbcp-stress/README.md) — An RBCP reliability meter for an Apple IIe
  - [`6502/stress/`](reference/host/6502/stress/README.md) — Reliability meter shared 6502 routines
  - [`6502/c64-aux-io/`](reference/host/6502/c64-aux-io/README.md) — A C64 auxiliary I/O tester ROM, driving and reading a device's pins and showing them on screen
  - [`6502/vic20-aux-io/`](reference/host/6502/vic20-aux-io/README.md) — An auxiliary I/O tester for a VIC-20
  - [`6502/apple2-aux-io/`](reference/host/6502/apple2-aux-io/README.md) — An auxiliary I/O tester for an Apple IIe
  - [`6502/c64-rbcp-term/`](reference/host/6502/c64-rbcp-term/README.md) — A C64 RBCP terminal ROM that sends what you type down an RBCP pipe and out of the device's USB port, and displays what the other end sends
  - [`6502/vic20-rbcp-term/`](reference/host/6502/vic20-rbcp-term/README.md) — An RBCP terminal for a VIC-20
  - [`6502/apple2-rbcp-term/`](reference/host/6502/apple2-rbcp-term/README.md) — An RBCP terminal for an Apple IIe
  - [`68k/rbcp/`](reference/host/68k/rbcp/README.md) — Generic 68K RBCP routines, including the bus mapping needed where the device is narrower than the host's bus
  - [`68k/amiga-common/`](reference/host/68k/amiga-common/README.md) — Amiga shared routines
  - [`68k/amiga-boot/`](reference/host/68k/amiga-boot/README.md) — A sample Amiga Kickstart bootloader using RBCP
  - [`68k/amiga-rbcp-stress/`](reference/host/68k/amiga-rbcp-stress/README.md) — An RBCP reliability meter for an Amiga
  - [`68k/amiga-pipe-test/`](reference/host/68k/amiga-pipe-test/README.md) — A pipe throughput test for an Amiga
  - [`68k/amiga-rbcp-term/`](reference/host/68k/amiga-rbcp-term/README.md) — An RBCP terminal for an Amiga
  - [`68k/amiga-aux-io/`](reference/host/68k/amiga-aux-io/README.md) — An auxiliary I/O tester for an Amiga
  - [`68k/amiga-led-test/`](reference/host/68k/amiga-led-test/README.md) — An LED tester for an Amiga
  - [`x86/romsel/`](reference/host/x86/romsel/README.md) — A DOS program that picks which image a One ROM serves from an 8088 machine's BIOS socket, and resets into it
  - [`z80/rbcp/`](reference/host/z80/rbcp/README.md) — Generic Z80 RBCP routines which can be used on any Z80 based system
  - [`z80/trs80-vcr/`](reference/host/z80/trs80-vcr/README.md) — TRS-80 Model I Virtual Cassette Recorder
    - [`z80/trs80-vcr/cmd/`](reference/host/z80/trs80-vcr/cmd/README.md) — CMD version
    - [`z80/trs80-vcr/rom/`](reference/host/z80/trs80-vcr/rom/README.md) — ROM version
- [`reference/device/`](reference/device/README.md) — Reference device implementations (i.e. emulated ROMs supporting RBCP)
- [`RELEASE.md`](RELEASE.md) — How a release, and an application, is published

## Status

The specification version is indicated in the [RBCP specification](spec/rbcp.md).

The protocol and this repository are currently under active development.  It is expected that formally released versions of the specification will be made available using GitHub releases. 

## License

MIT — see [LICENSE](LICENSE).

The ROM Bus Control Protocol may be freely implemented without restriction.

## Contributing

Contributions to the specification and reference implementations are very welcome. Open an issue or submit a pull request.