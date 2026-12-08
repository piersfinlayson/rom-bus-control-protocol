# Z80 Host Reference RBCP Implementations

Examples and starting points for a Z80 RBCP host.

## Contents

| Directory | Purpose |
| --- | --- |
| [`rbcp/`](rbcp/README.md) | Generic Z80 assembly routines for talking to an RBCP device |
| [`trs80-vcr/`](trs80-vcr/README.md) | TRS-80 Model I Virtual Cassette Recorder |
| [`trs80-vcr/cmd/`](trs80-vcr/cmd/README.md) | CMD version |
| [`trs80-vcr/rom/`](trs80-vcr/rom/README.md) | ROM version |

## Requirements

| Tool | Purpose |
| --- | --- |
| [zmac](http://48k.ca/zmac.html) | builds the programs |
| Python 3 | makes the TRS-80 driver's relocation table and `trs80-vcr/rom`'s ROM images |

zmac ships as source in `zmac.zip`. Build it in the zip's `src` directory with
`make YACC="bison -y"`, which requires bison.
