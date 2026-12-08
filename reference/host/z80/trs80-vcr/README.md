# TRS-80 Model I Virtual Cassette Recorder

Replaces the TRS-80's cassette recorder with a PC, Mac or Linux machine
plugged into One ROM's USB port. It is faster, more reliable and more
convenient than a real cassette recorder.

| Directory | Contents |
| --- | --- |
| [`cmd/`](cmd/README.md) | The CMD version |
| [`rom/`](rom/README.md) | The ROM version |
| [`server/`](server/cassette_server.py) | `cassette_server.py`, which serves `.CAS` files from the USB host to either version |

## Version Comparison

The ROM version is recommended.

| | CMD version | ROM version |
|---|---|---|
| RAM used | ~1.5KB at the top of RAM | None |
| Machine-code programs loaded with SYSTEM | All except those that load into that ~1.5KB | All |
| Programs with their own cassette loader | No | No |
| Loading | Slower | About twice as fast |
| Saving | Slower | About a third faster |
| DustyBoot menu entries | One | Two, and you only select the first, unless DustyBoot adds both as one |