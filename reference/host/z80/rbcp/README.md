# Z80 RBCP Host Routines

Z80 assembly routines for an RBCP host whose device is an 8-bit ROM.

## Files

| File | Purpose |
|---|---|
| `rbcp_defs.z` | Protocol constants, build switches and back channel addresses |
| `rbcp.z` | The routines |
| `rbcp_vars.z` | The routines' variables |

Include them after your own `rbcp_config.z`, with `rbcp_vars.z` in RAM, and
assemble with `-I` set to this directory.
[`../trs80-vcr/cmd/rbcp_config.z`](../trs80-vcr/cmd/rbcp_config.z) is an example
configuration.

```
        include rbcp_config.z
        include rbcp_defs.z
        ...
        include rbcp.z
        ...
        include rbcp_vars.z
```

## Configuration

| Constant | Meaning |
|---|---|
| `CONFIG_ROM_BASE` | CPU address of the ROM's first byte |
| `CONFIG_ROM_KB` | ROM size in KB |
| `CONFIG_RBCP_CMD_PAGE_ABS` | CPU address of the command page |
| `CONFIG_RBCP_BCH_ABS` | CPU address of the back channel |
| `CONFIG_RBCP_BCH_SIZE` | Back channel size in bytes |
| `CONFIG_RBCP_COMPLETE` | Progress byte value for complete |
| `CONFIG_RBCP_STATUS_OK` | Response byte value for success |
| `CONFIG_RBCP_POLL_TIMEOUT` | Polls before a wait fails. 0 waits forever |
| `CONFIG_RBCP_TIMEOUT_RETRIES` | Times a command is sent again when the token doesn't change |
| `CONFIG_RBCP_CMD_PAUSE` | Pause after a command without a response, in turns of 26 T-states |

## Build switches

Each defaults to 1. Set one to 0 before including `rbcp_defs.z` to leave its
routines out.

| Switch | Routines |
|---|---|
| `CONFIG_RBCP_DISCOVERY` | `rbcp_cmd_get_proto_version`, `rbcp_check_protocol_version`, `rbcp_cmd_get_pipe_cap`, `rbcp_cmd_get_pipe_info` |
| `CONFIG_RBCP_SLOT_POKE` | `rbcp_cmd_slot_poke` |
| `CONFIG_RBCP_RESTORE` | `rbcp_cmd_exit_cmd_resp_restore` |
| `CONFIG_RBCP_CHOOSE_VALUES` | `rbcp_choose_values` |

## Running

The routines must run from RAM with interrupts off from the reset or knock to
the end of the session. Outside command-response mode every ROM read is part
of a command, so an instruction fetch from the ROM corrupts it.

A refresh cycle puts `I` on A8-A15. Where the ROM's chip select doesn't
exclude refresh cycles, `I` must point outside the ROM during a session.

The routines can be relocated with a relocation table, as
[`../trs80-vcr/cmd`](../trs80-vcr/cmd/README.md) does.

## Calling convention

- A routine that can fail returns carry clear on success, or carry set with an
  error code in `A`.
- Each routine's banner lists the registers it takes, returns and clobbers.
- No routine uses `IX`, `IY` or the alternate registers.

| Code | Meaning |
|---|---|
| `RBCP_ERR_TOKEN` | The token didn't change |
| `RBCP_ERR_PROGRESS` | Progress didn't reach complete |
| `RBCP_ERR_RESPONSE` | The device reported failure |
| `RBCP_ERR_ARG` | $AA as a final argument. Nothing was sent |
| `RBCP_ERR_VERSION` | The device's protocol version isn't supported |

## Routines

| Routine | Purpose |
|---|---|
| `rbcp_reset` | Reset the device |
| `rbcp_knock` | Send the knock |
| `rbcp_issue_cmd` | Send `RBCP_GROUP`, `RBCP_CMD` and `B` arguments from `RBCP_ARG0`, and wait for the response |
| `rbcp_issue_gc` | `rbcp_issue_cmd` with the group in `L` and the command in `H` |
| `rbcp_pause` | Pause after a command without a response |
| `rbcp_choose_values` | Set complete and status-OK values that aren't already in the image |

| Command routine | Arguments |
|---|---|
| `rbcp_cmd_reset` | none |
| `rbcp_cmd_enter_cmd_resp` | none |
| `rbcp_cmd_exit_cmd_resp_restore` | `HL` bytes, `B` count |
| `rbcp_cmd_switch_slot` | `A` RAM slot |
| `rbcp_cmd_switch_and_exit` | `A` RAM slot |
| `rbcp_cmd_get_proto_version` | none |
| `rbcp_check_protocol_version` | none |
| `rbcp_cmd_get_pipe_cap` | none |
| `rbcp_cmd_get_pipe_info` | `A` pipe |
| `rbcp_cmd_slot_poke` | `A` byte, `E:HL` 24-bit offset, `C` RAM slot |
| `rbcp_cmd_pipe_write` | `HL` bytes, `B` count, `C` pipe |
| `rbcp_cmd_pipe_read` | `A` most bytes to read, 0 for 256, `C` pipe |

- `rbcp_check_protocol_version` succeeds for protocol 0.1.2 or a later 0.1
  version.
- `rbcp_cmd_switch_slot`, `rbcp_cmd_switch_and_exit` and
  `rbcp_cmd_exit_cmd_resp_restore` pause after sending, because the commands
  don't have a response. Don't poll after them.
- `rbcp_cmd_pipe_read` returns the byte count in `BC` and the first byte's
  address in `HL`.
- `rbcp_cmd_pipe_write` returns `HL` past the bytes sent. A failed write sends
  none of them.
- `rbcp_defs.z` contains each reply's field offsets.

$AA as a command's final argument starts `RBCP_RESET`. Where the caller
provides the final argument, `rbcp_cmd_switch_slot`, `rbcp_cmd_switch_and_exit`,
`rbcp_cmd_get_pipe_info`, `rbcp_cmd_slot_poke` and `rbcp_cmd_pipe_read` fail
with `RBCP_ERR_ARG` and send nothing.

## Build-time checks

`rbcp_defs.z` fails the assembly unless:

- the ROM base and the command page are page aligned
- the command page and the back channel are inside the ROM
- the back channel is 4-byte aligned in the ROM and at least 8 bytes long
- the back channel doesn't overlap the command page
- neither the complete nor the status-OK value is $AA
