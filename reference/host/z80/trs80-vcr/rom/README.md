# TRS-80 Model I Virtual Cassette Recorder - ROM Version

Replaces the TRS-80's traditional cassette recorder with a PC/Mac/Linux
machine plugged into your RBCP capable ROM emulator's USB port. It is faster,
more reliable and more convenient than a real cassette recorder.

There are two parts:
- Two ROM images, made from your own Level II BASIC ROMs, replace Level II
  BASIC's cassette routines with ones that use One ROM's USB port as the file
  transport.
- `cassette_server.py` runs on the USB host and serves .CAS files.

It supports all Level II BASIC's cassette commands: `CLOAD`, `CLOAD?`,
`CSAVE`, `SYSTEM`, `INPUT#-1`, `PRINT#-1`.

## One ROM

When using One ROM as the RBCP capable ROM emulator, it requires the USB
plugin, and host-control plugin v0.1.8 or later.  The easiest way to program
One ROM for the TRS-80 is with
[DustyBoot](https://dustysvintageworkshop.com/dustyboot-downloads.html).

1. Make the ROM images from your Level II v1.2 or v1.3 ROMs.

   ```
   ./make_images.py rom_a.bin rom_b.bin images
   ```

2. Add image 1 to DustyBoot as a two-ROM set:
   - `image1_rom_a.bin`
   - `image1_rom_b.bin`
3. Add image 2 ROM A/B in the slot immediately following image 1.
4. Use DustyBoot to program One ROM.
5. Start `cassette_server.py` on the USB host with the `.CAS` files to serve.
6. Select image 1 from DustyBoot's menu.

```
./cassette_server.py --save saved-files /dev/ttyACM0 first.cas second.cas
```

`cassette_server.py` creates a virtual cassette with the files provided and
serves it as a loop.

`CSAVE` and `PRINT#-1` write a new file to the --save directory.  It is
automatically added to the end of the cassette being served.

## Limitations

- A program with its own cassette loading routines will continue to use a
  real cassette recorder.

## Dependencies

- [zmac and Python 3](../../README.md#requirements)
- pyserial

## Building

```
make
```

## Testing

[`test/`](test/README.md) runs the ROM images on an emulated TRS-80 Model I in
MAME, with an emulated One ROM and `cassette_server.py`.

It requires:
- MAME
- the Model I's [ROMs](https://github.com/RetroStack/TRS-80-Model-I-System-ROMs)
- `.CAS` files

```
test/images.sh <model1-rom-dir> <trs80-zip-dir> <skipped.cas> <wanted.cas> <basic.cas>
```
