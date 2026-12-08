-- selfcheck.lua — checks the harness with selfcheck.cmd.  Not a test of CASDRV.

local RESULT = 0x7000
local STEPS = { "SWITCH_SLOT 1", "ENTER_CMD_RESP", "GET_PROTOCOL_VERSION",
                "GET_PIPE_CAPABILITY", "GET_PIPE_INFO", "PIPE_WRITE", "PIPE_READ",
                "SLOT_POKE", "ENTER_CMD_RESP in slot 0", "NOP" }

local function check(what, got, want)
  if got ~= want then fail(string.format("%s: got %s, wanted %s", what, got, want)) end
  log("%s: %s", what, got)
end

local t = now() + 30
while peek(RESULT) ~= 0xFF do
  local s = peek(RESULT)
  if s >= 0x80 then fail("selfcheck.cmd failed at " .. (STEPS[s - 0x80] or s)) end
  if now() > t then fail("selfcheck.cmd didn't finish, at " .. (STEPS[s] or s)) end
  frame()
end

local r = function(off, n) return hex(peek_bytes(RESULT + off, n)) end
local probe = peek(0x1000)
check("$1000 read in slot 0", r(1, 1), string.format("%02X", probe))
check("$1000 read in slot 1", r(2, 1), string.format("%02X", ~probe & 0xFF))
check("protocol version", r(3, 4), "00 01 04 00")
check("pipes", r(7, 1), "02")
check("pipe 0 info", r(8, 8), "00 01 FF 00 00 00 00 00")
check("pipe 1 info", r(38, 8), "00 02 00 00 00 00 00 00")
check("HELLO reply from cassette_server.py", r(46, 4), "01 02 54 03")
log("PIPE_READs for the reply: %d", peek16(RESULT + 18))
check("A after CALL $0296", r(20, 1), "77")
check("$0297 read as data", r(21, 1), "77")
check("slot 0 at $0E00 restored", r(30, 8), r(22, 8))
check("serving slot", rbcp.active_slot(), 0)
log("slot 1 written at %s", table.concat(slot_changes(1), " "))
log("slot 0 differs from ROM A at %s", table.concat(slot_changes(0), " "))
check_slot0()

-- BASIC sees the patch too, after a restart.
cpu.state.PC.value = 0
wait_for("SIZE?", 10)              -- MEM SIZE? or MEMORY SIZE?
type("\n")
wait_for("READY", 10)
type("PRINT PEEK(662);PEEK(663);PEEK(664)\n")
wait_for(" 62  119  201", 10)
print_screen()
