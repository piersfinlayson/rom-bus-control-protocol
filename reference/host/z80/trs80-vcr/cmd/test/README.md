# Testing CASDRV without hardware

An emulated One ROM in [MAME](https://mamedev.org)'s Lua, in ROM A's socket of an
emulated TRS-80 Model I. The CMD program runs on the emulated machine and its
pipe reaches a real `cassette_server.py` over TCP.

`rbcp_dev.lua` watches every read of $0000-$1FFF, decodes the command stream
out of the addresses, and answers by writing into the RAM slot, as One ROM
does. ROM B at $2000-$2FFF is a different chip and isn't watched. Response data
stays in the slot after the session. Only `EXIT_CMD_RESP_RESTORE` and
`SLOT_POKE` put bytes back.

The device starts as DustyBoot leaves it, waiting for a knock:

- RAM slot 0 active, holding Level II's ROM A
- RAM slot 1 holding slot 0 with every byte inverted, so a read served from
  the wrong slot shows
- pipe 0 OUT only and pipe 1 IN only, both reaching `cassette_server.py`, with the
  far end unspecified and attachment not reported, as One ROM's plugin has
  them

Pipe 0 is the firmware's log channel, as on One ROM. A banner reaches
`cassette_server.py` before anything else, and with `RBCP_LOG_LINES` the device
puts log lines in among the host's bytes, inside requests as well as between
them.
`RBCP_FAULTS` makes single instances of commands fail. `RBCP_SEED` seeds where
log lines and faults go, and the device prints it.

It implements `RBCP_RESET`, `NOP`, `ENTER_CMD_RESP`, the `EXIT_CMD_RESP`
commands, `SWITCH_SLOT`, `SWITCH_AND_EXIT`, `GET_PROTOCOL_VERSION` (0.1.4),
`SLOT_POKE` and the pipe group. Any other command in the specification is
framed correctly and then stops the run with its name. In command mode every
command needs a knock. The token continues from the bytes the slot holds.

## Running

```bash
./run.sh <model1-rom-dir> <trs80-zip-dir> <cas-dir> [cmd-file]
```

There are no defaults. `run.sh` names a missing file and stops.

- `<model1-rom-dir>` holds `rom_a_L2_v13.bin` and `rom_b_L2_v13.bin`, or
  the `v12` files for `TRS80_LEVEL2=1.2`. Without them it holds MAME's
  `trs80l2.zip`, which contains both versions.
- `<trs80-zip-dir>` holds MAME's `trs80.zip`, for the character generator.
- `<cas-dir>` holds the `.cas` files `cassette_server.py` plays, joined in name
  order. CSAVE writes to `build/cassette-saves`.

Without `[cmd-file]`, `run.sh` assembles `selfcheck.z` and runs it with
`selfcheck.lua`. That checks the harness, not CASDRV.

The run passes when the last line from MAME is `[trs80] PASS`. MAME's output
goes to `build/trs80.log` and `cassette_server.py`'s status lines are printed after
it.

The machine runs faster than real time and `cassette_server.py` doesn't, so the far
end looks slower to the emulated machine than it would on hardware.
`TRS80_REAL_TIME` runs the machine at its real speed.

## Testing CASDRV

```bash
./casdrv.sh <model1-rom-dir> <trs80-zip-dir> <skipped.cas> <wanted.cas> <basic.cas>
```

`casdrv.sh` builds CASDRV/CMD and runs `casdrv.lua` against it with `run.sh`
on Level II v1.3 with 48, 32 and 16KB of RAM, and on v1.2 with 48 and 16KB.
The cassette is the three files in that order, two SYSTEM files and a BASIC file.
The BASIC program must contain $55 followed by the first letter of the SYSTEM
file loaded. `casdrv.lua` reads what to expect from the files.

| Step | Checks |
|------|--------|
| Install | The installer's messages, READY, ($40B1) below the driver, slot 0 changed only at the five entry points, the relocated driver in RAM |
| `SYSTEM` with the second file's name | The first file is skipped, the blocks are in RAM, ($40DF) is the entry address, `*?` returns. Where the second file loads over the driver the first is loaded instead. |
| `CLOAD` | The program in RAM is the cassette's, with the line links Level II rewrites |
| `LIST` | The program's first line |
| `CSAVE "X"` | `X.cas` is a leader, the sync byte, the header and the program in RAM |
| `CLOAD?` | Displays no `BAD`, against `X.cas` |
| `CLOAD` | Reads round the end of the cassette to the BASIC file |
| `SYSTEM` again | As the first `SYSTEM`, from after the BASIC file. Level II's `SYSTEM` can't find the file by reading the cassette past the BASIC program's $55, so the driver sends the name and `cassette_server.py` goes to the file |

`CLOAD?` against a file saved with the program at another address displays
`BAD`, because CLOAD rewrites the line links.

`casdrv.sh` turns on the device's log lines and faults unless
`RBCP_LOG_LINES` or `RBCP_FAULTS` is set, and displays each run's
`RBCP_SEED`. A run with the same seed puts them in the same places.

| Variable | `casdrv.sh` default |
|----------|---------------------|
| `RBCP_LOG_LINES` | `400` |
| `RBCP_FAULTS` | `04:03:300:F,04:02:300:F,04:02:300:I,00:04:100:I` |
| `RBCP_SEED` | random |

`CASDRV_RUNS` replaces the list of runs, for example `CASDRV_RUNS="1.3:48
1.2:16"`. Each run's MAME output is copied to
`build/casdrv-<version>-<KB>.log`.

## Testing cassette_server.py

`test_cassette_server.py` tests `cassette_server.py`'s protocol without MAME. The
directory holds `meteor.cas`, `robot.cas`, `startrek.cas` and `taipan.cas`.

```bash
TRS80_CAS_DIR=<cas-dir> python3 test_cassette_server.py
```

## ROM files

Level II v1.3 is MAME's `-bios rsl2` and v1.2 is `-bios level2`. `run.sh`
splits the two Model I ROMs into MAME's three, or takes the three from
`trs80l2.zip`, and checks each CRC.

| File | Source | MAME's name | CRC |
|------|--------|-------------|-----|
| `rom_a_L2_v13.bin` | first 4KB | `rom-a_alt.z1` | `be46faf5` |
| `rom_a_L2_v13.bin` | second 4KB | `rom-b_alt.z2` | `6c791c2d` |
| `rom_b_L2_v13.bin` | first 4KB | `rom-c_alt.z3` | `55b3ad13` |
| `rom_a_L2_v12.bin` | first 4KB | `rom-a.z1` | `37c59db2` |
| `rom_a_L2_v12.bin` | second 4KB | `rom-b.z2` | `05818718` |
| `rom_b_L2_v12.bin` | first 4KB | `rom-c.z3` | `306e5d66` |
| `trs80.zip` | `mcm6670p.z29` | `mcm6670p.z29` | `0033f2b9` |

## How the CMD starts

MAME's quickload (`-quik`) isn't used. One emulated second after start it
writes the CMD's blocks and sets PC, leaving BASIC's stack and interrupt
state. `trs80.lua` instead waits for `MEM SIZE?`, `MEMORY SIZE?` on v1.2,
and then:

1. sends `cassette_server.py` a HELLO and waits for its reply, which the CMD never
   sees
2. fills $4036-$5BFF with $E5
3. loads the CMD's blocks and sets SP to $5BFF, IM 1 and interrupts enabled
4. jumps to the transfer address

That differs from DustyBoot in these ways:

- The screen holds `MEM SIZE?`, not DustyBoot's menu.
- $4036-$5BFF holds $E5, not what DustyBoot left there.
- RAM from $5C00 holds what Level II's start-up left, not DustyBoot's carrier.
- MAME's `trs80l2` raises the 40 Hz clock interrupt, which a Model I has only
  with an expansion interface.
- MAME's `trs80l2` has 48KB of RAM. With `TRS80_RAM` at 16 or 32, reads above
  that return $FF and writes still reach the RAM.

MAME doesn't model the Z80's refresh cycles, so the test can't catch a
refresh address the device would see as a read.

## Settings

Environment variables.

| Variable | Default | Meaning |
|----------|---------|---------|
| `PYTHON` | `python3` | The Python that runs `cassette_server.py`. It needs pyserial. |
| `ZMAC` | `zmac` | The assembler. |
| `TRS80_TEST` | none | The test script. Without one, the run lasts `TRS80_SECONDS` and prints the screen. |
| `TRS80_SECONDS` | 5 | Emulated seconds to run without a test script. |
| `TRS80_LEVEL2` | 1.3 | The Level II version, 1.3 or 1.2. |
| `TRS80_RAM` | 48 | KB of RAM, 16, 32 or 48. |
| `TRS80_REAL_TIME` | unset | Run at the machine's real speed. |
| `RBCP_DEAF` | unset | `GG:CC` — the command the device ignores, so the token never moves. |
| `RBCP_REFUSE` | unset | `GG:CC` — the command the device answers with failed. |
| `RBCP_LATE_RSP` | unset | `GG:CC:reads` — the command whose response byte keeps its old value for that many reads after the device has said it is complete. |
| `RBCP_DEBUG` | unset | Print every command byte and pipe transfer the device sees. |
| `RBCP_LOG_LINES` | unset | `N` — a 1 in N chance of a log line before each `PIPE_WRITE`'s bytes. |
| `RBCP_FAULTS` | unset | `GG:CC:N:F` or `GG:CC:N:I`, comma separated — a 1 in N chance that an instance of the command is answered with failed (`F`) or ignored (`I`). A command without a response is ignored either way. |
| `RBCP_SEED` | the time | The seed for log lines and faults. |

## Writing a test

A test script runs once the CMD has started. Reaching its end is a pass.
Times are emulated seconds.

| Function | Does |
|----------|------|
| `wait_for(text, seconds)` | Waits for text on the screen, or prints the screen and fails |
| `type(text)` | Types through MAME's natural keyboard. `\n` is ENTER |
| `wait(seconds)` | Lets the machine run |
| `frame()` | Lets the machine run one frame |
| `screen()` | The screen as 16 lines of 64 characters. A graphics character is `#` |
| `print_screen()` | Prints the screen |
| `now()` | Emulated seconds since the machine started |
| `peek(addr)`, `peek16(addr)`, `peek_bytes(addr, n)` | Read memory without the device decoding the reads |
| `poke(addr, v)` | Writes memory |
| `hex(bytes)` | A table of bytes as hex |
| `slot_changes(slot)` | Address ranges where a RAM slot differs from how it started |
| `check_slot0()` | Fails unless slot 0 matches ROM A everywhere but the five cassette entry points |
| `log(fmt, ...)` | Prints a line |
| `fail(msg)` | Fails the test |

`rbcp.pipe_out` and `rbcp.pipe_in` count the bytes moved each way, and
`rbcp.injected` counts log lines and faults.
`TRS80_CASSETTE` holds the cassette's files, one a line, and `TRS80_SAVES` the
directory CSAVE writes to.
`selfcheck.lua` is an example.
