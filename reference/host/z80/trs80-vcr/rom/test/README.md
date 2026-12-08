# Testing the Virtual Cassette Recorder ROM without hardware

An emulated One ROM in [MAME](https://mamedev.org)'s Lua, in the ROM A and ROM B
sockets of an emulated TRS-80 Model I. Image 1 runs on the emulated machine
and its pipe reaches a real `cassette_server.py` over TCP.

`rbcp_dev.lua` is [`CASDRV`'s](../../cmd/test/README.md) emulated One ROM
with One ROM's flash and RAM slots added. A slot is ROM A and the first 4KB of
ROM B. The device watches every read of ROM A, at $0000-$1FFF, and of ROM B,
at $2000-$2FFF. Commands are reads of ROM A.

As One ROM's plugin does, the device finds a knock as it arrives, and takes
everything after the knock's command byte from a ring of the last 64 reads.
It spends `RBCP_DECODE_A` microseconds on each read of ROM A in the ring and
`RBCP_DECODE_B` on each read of ROM B. A read it hasn't reached when 64 more
arrive is lost. The defaults are estimates from the instructions One ROM's
firmware runs to decode one read of a two-ROM set.

The device starts as DustyBoot leaves it after selecting image 1:

- flash slot 0 containing a placeholder for DustyBoot's menu, every byte HALT
- flash slots 1 and 2 containing images 1 and 2
- RAM slot 0 containing the placeholder
- RAM slot 1 containing image 1, loaded with `LOAD_SLOT`, and served
- pipe 0 OUT only and pipe 1 IN only, both reaching `cassette_server.py`

It implements `LOAD_SLOT`, `GET_SERVED_SLOT_INFO` and `SLOT_PEEK` as well as
`CASDRV`'s device's commands. As in host-control, `GET_SERVED_SLOT_INFO`'s
flash slot is known after a `LOAD_SLOT` of the RAM slot served. It is unknown
after a switch to any other RAM slot or a `SLOT_POKE` of the RAM slot served.

## Running

```bash
./run.sh <model1-rom-dir> <trs80-zip-dir> <cas-dir>
```

There are no defaults. `run.sh` stops with the name of any missing file.
Build with `make` first.

- `<model1-rom-dir>` contains `rom_a_L2_v13.bin` and `rom_b_L2_v13.bin`,
  or the `v12` files for `TRS80_LEVEL2=1.2`. Otherwise it contains MAME's
  `trs80l2.zip`, with both versions.
- `<trs80-zip-dir>` contains MAME's `trs80.zip`, for the character generator.
- `<cas-dir>` contains the `.cas` files `cassette_server.py` plays, joined
  in name order. CSAVE writes to `build/cassette-saves`.

`run.sh` makes the images in `build/images` from MAME's ROM set with
`make_images.py`. `trs80.lua` starts image 1 at $0000, sends
`cassette_server.py` a HELLO, presses ENTER at `MEM SIZE?` and waits for
`READY`. Without a test script the run then lasts `TRS80_SECONDS` and prints
the screen.

The run passes when the last line from MAME is `[trs80] PASS`. MAME's output
goes to `build/trs80.log` and `cassette_server.py`'s status lines are printed
after it.

## Testing the images

```bash
./images.sh <model1-rom-dir> <trs80-zip-dir> <skipped.cas> <wanted.cas> <basic.cas>
```

`images.sh` builds the patches and runs `images.lua` with `run.sh` on:

- Level II v1.3 and v1.2, each with 48KB and 16KB of RAM
- v1.3 with 48KB, with the device missing reads for 1.5ms after each command
  outside a session

The cassette is the three files in that order, two SYSTEM files then a BASIC
file. The BASIC program must contain $55 followed by the first letter of the
SYSTEM file loaded.

After every cassette command `images.lua` checks that RAM slot 1 is served
and contains image 1, and that the command switched to image 2 and back once.
It logs the time of each command and each switch:

- A switch to image 2 is timed from image 1's `loader` to the first read of a
  cassette routine in image 2.
- A switch back is timed from image 2's `to_image1` to the first read of
  image 1.

| Step | Checks |
|------|--------|
| `SYSTEM` with the second file's name | The first file is skipped, the blocks are in RAM, ($40DF) is the entry address and `*?` returns. If the second file loads over BASIC's stack the first is loaded instead. |
| `CLOAD` | The program in RAM is the cassette's, with the line links Level II rewrites |
| `LIST`, `EDIT` | `LIST` lists the program's first line, and so does `EDIT`'s `L` |
| `CSAVE "X"` | `X.cas` is a leader, the sync byte, the header and the program in RAM |
| `CLOAD?` | Doesn't display `BAD` when compared with `X.cas` |
| `PRINT#-1,12345,-678` | The saved file is a leader, the sync byte and both numbers |
| `INPUT#-1`, from a program line | Reads back 12345 and -678. The line is deleted after. |
| `CLOAD` | Reads round the end of the cassette to the BASIC file |
| `SYSTEM` again | As the first `SYSTEM`, from after the BASIC file, where Level II's `SYSTEM` can't find the file by reading |
| `LIST`, `EDIT` | As before |
| `ON ERROR GOTO` and `PRINT#-1,1/0`, from program lines | The handler's `LIST` lists the line, and `EDIT` works after |

`images.sh` turns on the device's log lines and faults unless
`RBCP_LOG_LINES` or `RBCP_FAULTS` is set, and prints each run's `RBCP_SEED`.
A run with the same seed puts the log lines and faults in the same places.

| Variable | `images.sh` default |
|----------|---------------------|
| `RBCP_LOG_LINES` | `400` |
| `RBCP_FAULTS` | `04:03:300:F,04:02:300:F,04:02:300:I,00:04:100:I,01:09:10:F,01:07:10:F,02:02:2:F,02:01:5:F,02:01:5:I,00:04:5:I,02:00:20:I,00:01:50:I` |
| `RBCP_SEED` | random |

`IMAGES_RUNS` replaces the list of runs. Each run is the Level II version, the
KB of RAM and `RBCP_MISS_US`, for example `IMAGES_RUNS="1.3:48:0
1.2:16:1500"`. Each run's output is written to
`build/images-<version>-<KB>-<miss-us>.log`.

MAME doesn't model the Z80's refresh cycles, so the test can't catch a
refresh address that One ROM would take for a read. The emulated One ROM
executes each command as soon as it decodes it from the ring, so the times
aren't One ROM's.

## Settings

`run.sh` reads [`CASDRV`'s](../../cmd/test/README.md#settings)
environment variables, except those for a CMD file, and these:

| Variable | Default | Meaning |
|----------|---------|---------|
| `RBCP_MISS_US` | 0 | Microseconds the device misses ROM A reads for after each command outside a session, and after a session ends |
| `RBCP_DECODE_A` | 9 | Microseconds the device spends on each read of ROM A in the ring |
| `RBCP_DECODE_B` | 1 | Microseconds the device spends on each read of ROM B in the ring |
| `RBCP_RAM_SLOTS` | 2 | The number of RAM slots |

## Writing a test

A test script runs once image 1 is at `READY`. It has
[`CASDRV`'s](../../cmd/test/README.md#writing-a-test) functions except
`slot_changes` and `check_slot0`, and these:

| Function | Does |
|----------|------|
| `rbcp.active_slot()` | The RAM slot served |
| `rbcp.served()` | The flash slot served, as `GET_SERVED_SLOT_INFO` returns it |
| `rbcp.slot_byte(slot, addr)` | A byte of a RAM slot |

`rbcp.on_read`, if set, is called with the address of every ROM A read.
