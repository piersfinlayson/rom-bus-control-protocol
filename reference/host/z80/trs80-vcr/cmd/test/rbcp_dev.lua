-- rbcp_dev.lua — an emulated One ROM for MAME's TRS-80 Model I, in ROM A's socket.
--
-- Watches every read in $0000-$1FFF, decodes the RBCP command stream from the
-- addresses, and answers by writing into the RAM slot that was active at
-- ENTER_CMD_RESP, as One ROM does.  Response data stays in that slot after
-- command-response mode ends.  Only EXIT_CMD_RESP_RESTORE and SLOT_POKE put
-- bytes back.
--
-- Two RAM slots.  Slot 0 holds Level II's ROM A and is active at the start.
-- Slot 1 holds slot 0 with every byte inverted, so a read served from the
-- wrong slot shows.
--
-- Two pipes, as One ROM's plugin has them: pipe 0 OUT only, pipe 1 IN only,
-- far end unspecified and attachment not reported.  Both reach a TCP socket
-- that cassette_server.py connects to.  Pipe 0 is the firmware's log channel,
-- so a banner reaches cassette_server.py first, and with RBCP_LOG_LINES log
-- lines go in among the host's bytes.
--
-- RBCP_FAULTS makes single instances of commands fail.  RBCP_SEED seeds the
-- choice of where log lines and faults go.
--
-- dofile() returns the device's interface to trs80.lua.

local M = {}

local ROM_SIZE  = 0x2000         -- a 2364, at CPU $0000
local RAM_SLOTS = 2
local KNOCK     = { 0x21, 0x52, 0x42, 0x43, 0x50, 0x21 }
local VERSION   = { 0, 1, 4 }
local OUT_SIZE  = 256            -- the OUT buffer's size, for free and PIPE_WRITE
local DEBUG     = os.getenv("RBCP_DEBUG") ~= nil
local DEAF      = os.getenv("RBCP_DEAF")
local REFUSE    = os.getenv("RBCP_REFUSE")
local LATE      = os.getenv("RBCP_LATE_RSP")
local LOG_LINES = tonumber(os.getenv("RBCP_LOG_LINES") or "")
local SEED      = tonumber(os.getenv("RBCP_SEED") or "") or os.time()
local BANNER    = "------------------------------------------------\r\n" ..
                  "Emulated One ROM for MAME\r\n" ..
                  "# of ROM sets: 2\r\n" ..
                  "------------------------------------------------\r\n"

local mem = manager.machine.devices[":maincpu"].spaces["program"]
-- MAME's ROM region holds the active slot, so a write to it is what the CPU
-- reads next.
local rom = manager.machine.memory.regions[":maincpu"]
local slots = { [0] = {}, [1] = {} }
for i = 0, ROM_SIZE - 1 do
  slots[0][i] = rom:read_u8(i)
  slots[1][i] = ~slots[0][i] & 0xFF
end
local active = 0

local late_g, late_c, late_n
if LATE then
  local g, c, n = LATE:match("^(%x%x):(%x%x):(%d+)$")
  if not g then error("RBCP_LATE_RSP must be GG:CC:reads, for example 04:03:5") end
  late_g, late_c, late_n = tonumber(g, 16), tonumber(c, 16), tonumber(n)
end
local late_left, late_val = 0, 0

-- RBCP_FAULTS is a list of GG:CC:N:F or GG:CC:N:I.  Each instance of command
-- GG:CC has a 1 in N chance of failing, F answered as failed and I ignored.
-- A command without a response is ignored either way.
local faults = {}
for g, c, n, kind in (os.getenv("RBCP_FAULTS") or ""):gmatch("(%x%x):(%x%x):(%d+):([FI])") do
  local name = g:upper() .. ":" .. c:upper()
  faults[name] = faults[name] or {}
  table.insert(faults[name], { every = tonumber(n), kind = kind })
end
math.randomseed(SEED)
M.injected = { log_lines = 0 }    -- counts by kind, for tests

-- Argument counts for every command in the specification, so a command this
-- device doesn't implement is still framed correctly.
local ARGS = {
  [0x00] = { [0x00] = 0, [0x01] = 9, [0x02] = 0, [0x03] = 0, [0x04] = 1,
             [0x05] = 2, [0x06] = 9, [0x07] = 9 },
  [0x01] = { [0x00] = 0, [0x01] = 1, [0x02] = 0, [0x03] = 0, [0x04] = 0,
             [0x05] = 0, [0x06] = 0, [0x07] = 5, [0x08] = 0, [0x09] = 0 },
  [0x02] = { [0x00] = 5, [0x01] = 1, [0x02] = 2, [0x03] = 2 },
  [0x03] = { [0x00] = 0, [0x01] = 3, [0x02] = 1, [0x03] = 3, [0x04] = 0,
             [0x05] = 0, [0x06] = 4 },
  [0x04] = { [0x00] = 0, [0x01] = 1, [0x02] = 6, [0x03] = 2 },
  [0x05] = { [0x00] = 0, [0x01] = 1, [0x02] = 2, [0x03] = 5, [0x04] = 5,
             [0x05] = 7 },
  [0x06] = { [0x00] = 0, [0x01] = 1, [0x02] = 2, [0x03] = 8 },
  [0xAA] = { [0xAA] = 0 },
}

-- Commands that end command-response mode without updating the header.
local SILENT = {
  [0x00] = { [0x03] = true, [0x04] = true, [0x05] = true, [0x06] = true },
  [0x05] = { [0x04] = true, [0x05] = true },
  [0xAA] = { [0xAA] = true },
}

-- Groups valid in command mode.  Any other command arriving there has its
-- arguments consumed and is discarded.
local CMD_MODE_OK = { [0x00] = true, [0x02] = true, [0xAA] = true }

local dev = {
  resp     = false,               -- in command-response mode
  knock_at = 0,
  knocked  = false,
  group    = nil,
  cmd      = nil,
  args     = {},
  want     = 0,
  token    = 0,
  page     = 0,
  bch      = 0,
  size     = 0,
  complete = 0,
  ok       = 0,
  slot     = 0,                   -- the slot the header is written into
}

local function log(fmt, ...) print(string.format("[dev] " .. fmt, ...)) end

log("seed %d", SEED)

-- Set while the harness reads memory itself, so its reads aren't decoded.
M.quiet = false
-- Why the run has to stop, where the host used something this device lacks.
M.stopped = nil

local function stop(name)
  M.stopped = name .. " isn't implemented by this emulated One ROM"
  log("STOP: %s", M.stopped)
end

local function slot_write(slot, addr, v)
  slots[slot][addr] = v & 0xFF
  if slot == active then rom:write_u8(addr, v & 0xFF) end
end

local function switch(slot)
  active = slot
  for i = 0, ROM_SIZE - 1 do rom:write_u8(i, slots[slot][i]) end
  log("serving slot %d", slot)
end

-- A byte of a slot, as the device holds it.
function M.slot_byte(slot, addr) return slots[slot][addr] end
function M.active_slot() return active end

local function hdr(i, v) slot_write(dev.slot, dev.bch + i, v) end

-- Writes past the data section are dropped, as the device's are.
local function data(i, v)
  if i < dev.size - 8 then slot_write(dev.slot, dev.bch + 8 + i, v) end
end

local function begin_cmd(g, c)
  hdr(4, ~dev.complete)
  dev.token = (dev.token + 1) & 0xFFFF
  hdr(2, dev.token & 0xFF)
  hdr(3, dev.token >> 8)
  hdr(0, g)
  hdr(1, c)
end

local function end_cmd(ok, g, c, entering)
  if late_g and g == late_g and c == late_c then
    late_left, late_val = late_n, slots[dev.slot][dev.bch + 5]
    log("%02X/%02X response delayed for %d reads", g, c, late_n)
  end
  hdr(5, ok and dev.ok or ~dev.ok)
  if entering then hdr(6, 0) hdr(7, 0) end
  hdr(4, dev.complete)
end

-- out_q holds what the host has written to pipe 0 and the socket hasn't taken
-- yet.  in_q holds what the far end has sent and the host hasn't read from
-- pipe 1.
local sock = nil
local out_q, in_q = BANNER, ""
local PIPE_OUT, PIPE_IN = 0x01, 0x02
local PIPE_FLAGS = { [0] = PIPE_OUT, [1] = PIPE_IN }
M.pipe_out, M.pipe_in = 0, 0     -- bytes moved each way, for tests

-- MAME's "socket.host:port" files listen when opened with the create flag,
-- and accept a connection on the first read after it arrives.  A read and a
-- write each return at once, so neither stops the emulation.
function M.listen(port)
  sock = emu.file("", 0x07)       -- read, write, create
  local err = sock:open("socket.127.0.0.1:" .. port)
  if err then error("can't listen on port " .. port .. ": " .. tostring(err)) end
end

-- run.sh creates the file TRS80_READY once cassette_server.py has connected.
-- On Linux a write to the socket before then kills MAME with SIGPIPE.
local READY = os.getenv("TRS80_READY")
local ready = READY == nil

local function check_ready()
  local f = io.open(READY)
  if f then f:close() ready = true end
  return ready
end

-- Moves bytes between the socket and the queues.  A read of fewer than 512
-- bytes goes through MAME's file buffer, which the next write empties, so
-- every read asks for more than that.
function M.pump()
  if not sock then return end
  local s = sock:read(4096)
  if s and #s > 0 then
    in_q = in_q .. s
    if DEBUG then log("far end sent %d bytes", #s) end
  end
  if #out_q > 0 and (ready or check_ready()) then
    local n = sock:write(out_q)
    if n > 0 then out_q = out_q:sub(n + 1) end
  end
end

-- Bytes to and from the far end that bypass the pipe, for trs80.lua's check
-- that cassette_server.py is there before the CMD starts.
function M.far_end_send(s) out_q = out_q .. s M.pump() end
function M.far_end_take(n)
  M.pump()
  if #in_q < n then return nil end
  local s = in_q:sub(1, n)
  in_q = in_q:sub(n + 1)
  return s
end

local function sat(n) return n > 0xFF and 0xFF or n end

local function execute(g, c, a)
  if g == 0xAA then
    dev.resp = false
    log("RBCP_RESET")
    return true
  end

  if g == 0x00 and c == 0x00 then                 -- NOP
    return true
  elseif g == 0x00 and c == 0x01 then             -- ENTER_CMD_RESP
    if dev.resp then return false end
    local page = a[1] | (a[2] << 8)
    local bch  = a[3] | (a[4] << 8) | (a[5] << 16)
    local size = a[6] | (a[7] << 8)
    if a[8] == 0xAA or a[9] == 0xAA or (bch & 3) ~= 0 or size < 8 or
       (page << 8) >= ROM_SIZE or bch + 8 > ROM_SIZE then
      log("ENTER_CMD_RESP discarded: page $%04X bch $%06X size %d", page, bch, size)
      return false
    end
    dev.bch, dev.complete, dev.ok, dev.slot = bch, a[8], a[9], active
    -- The token continues from whatever the slot holds there.
    dev.token = slots[active][bch + 2] | (slots[active][bch + 3] << 8)
    if bch + size > ROM_SIZE then
      log("ENTER_CMD_RESP failed: bch $%04X size %d runs past the slot", bch, size)
      dev.size = 8
      begin_cmd(g, c)
      end_cmd(false, g, c, false)
      return false
    end
    dev.page, dev.size = page, size
    dev.resp = true
    log("ENTER_CMD_RESP slot %d page $%02X bch $%04X size %d token $%04X",
        active, page, bch, size, dev.token)
    return true
  elseif g == 0x00 and (c == 0x02 or c == 0x03) then   -- EXIT_CMD_RESP_ACK, _SILENT
    dev.resp = false
    log("EXIT_CMD_RESP_%s", c == 0x02 and "ACK" or "SILENT")
    return true
  elseif g == 0x00 and c == 0x04 then             -- SWITCH_AND_EXIT
    dev.resp = false
    if a[1] == 0xAA or a[1] >= RAM_SLOTS then
      log("SWITCH_AND_EXIT slot %d, exit only", a[1])
      return false
    end
    log("SWITCH_AND_EXIT")
    switch(a[1])
    return true
  elseif g == 0x00 and c == 0x06 then             -- EXIT_CMD_RESP_RESTORE
    if not dev.resp then return false end
    dev.resp = false
    local n = a[9]
    if n == 0 or n > 8 then
      log("EXIT_CMD_RESP_RESTORE count %d, nothing restored", n)
      return false
    end
    for i = 0, n - 1 do slot_write(dev.slot, dev.bch + i, a[i + 1]) end
    log("EXIT_CMD_RESP_RESTORE %d bytes", n)
    return true
  elseif g == 0x01 and c == 0x06 then             -- GET_PROTOCOL_VERSION
    data(0, VERSION[1]) data(1, VERSION[2]) data(2, VERSION[3]) data(3, 0)
    return true
  elseif g == 0x02 and c == 0x00 then             -- SLOT_POKE
    local v, addr, slot = a[1], a[2] | (a[3] << 8) | (a[4] << 16), a[5]
    if slot == 0xAA or slot >= RAM_SLOTS or addr >= ROM_SIZE then
      log("SLOT_POKE slot %d $%06X failed", slot, addr)
      return false
    end
    slot_write(slot, addr, v)
    log("SLOT_POKE slot %d $%04X = $%02X", slot, addr, v)
    return true
  elseif g == 0x02 and c == 0x01 then             -- SWITCH_SLOT
    if a[1] == 0xAA or a[1] >= RAM_SLOTS then return false end
    switch(a[1])
    return true
  elseif g == 0x04 and c == 0x00 then             -- GET_PIPE_CAPABILITY
    if dev.size - 8 < 8 then return false end
    data(0, 2)
    for i = 1, 7 do data(i, 0) end
    return true
  elseif g == 0x04 and c == 0x01 then             -- GET_PIPE_INFO
    local flags = PIPE_FLAGS[a[1]]
    if a[1] == 0xAA or dev.size - 8 < 8 or not flags then return false end
    M.pump()
    data(0, 0x00)                                 -- raw
    data(1, flags)
    data(2, flags == PIPE_OUT and sat(OUT_SIZE - #out_q) or 0)
    data(3, flags == PIPE_IN and sat(#in_q) or 0)
    data(4, 0x00)                                 -- far end unspecified
    for i = 5, 7 do data(i, 0) end
    return true
  elseif g == 0x04 and c == 0x02 then             -- PIPE_WRITE
    local n, pipe = a[6], a[5]
    if n == 0 or n > 4 or PIPE_FLAGS[pipe] ~= PIPE_OUT or #out_q + n > OUT_SIZE then
      return false
    end
    local s = ""
    for i = 1, n do s = s .. string.char(a[i]) end
    if LOG_LINES and math.random(LOG_LINES) == 1 then
      M.injected.log_lines = M.injected.log_lines + 1
      local line = string.format("ERROR: emulated One ROM log line %d\r\n", M.injected.log_lines)
      log("log line before %s", (s:gsub(".", function(ch)
        return string.format("%02X ", ch:byte()) end)))
      out_q = out_q .. line
    end
    out_q = out_q .. s
    M.pipe_out = M.pipe_out + n
    if DEBUG then log("PIPE_WRITE %s", (s:gsub(".", function(ch)
      return string.format("%02X ", ch:byte()) end))) end
    M.pump()
    return true
  elseif g == 0x04 and c == 0x03 then             -- PIPE_READ
    local want, pipe = a[1], a[2]
    if want == 0 then want = 256 end
    if pipe == 0xAA or dev.size - 8 < 8 + want or PIPE_FLAGS[pipe] ~= PIPE_IN then
      return false
    end
    M.pump()
    local n = math.min(want, #in_q)
    for i = 1, n do data(7 + i, in_q:byte(i)) end
    in_q = in_q:sub(n + 1)
    M.pipe_in = M.pipe_in + n
    local full = n == want
    data(0, full and a[1] or n)
    data(1, full and 0x02 or 0x00)
    data(2, sat(#in_q))
    for i = 3, 7 do data(i, 0) end
    if DEBUG then log("PIPE_READ %d of %d", n, want) end
    return true
  end
  stop(string.format("command $%02X/$%02X", g, c))
  return false
end

local function run(g, c, a)
  local name = string.format("%02X:%02X", g, c)
  if DEAF == name then
    log("%s ignored", name)
    return
  end
  if not dev.resp and not CMD_MODE_OK[g] then
    log("%s isn't valid in command mode, discarded", name)
    return
  end
  if not dev.resp and g == 0x00 and c == 0x06 then return end
  local was, silent = dev.resp, (SILENT[g] or {})[c]
  local fault
  for _, f in ipairs(faults[name] or {}) do
    if math.random(f.every) == 1 then fault = (silent or f.kind == "I") and "ignored" or "failed" end
  end
  if fault then
    local key = name .. " " .. fault
    M.injected[key] = (M.injected[key] or 0) + 1
    log("fault: %s", key)
    if fault == "ignored" then return end
  end
  if was and not silent then begin_cmd(g, c) end
  local ok
  if (REFUSE == name or fault) and not silent then
    if not fault then log("%s refused", name) end
    ok = false
  else
    ok = execute(g, c, a)
  end
  if was and not silent then
    end_cmd(ok, g, c, false)
  elseif not was and dev.resp then
    begin_cmd(g, c)
    end_cmd(ok, g, c, true)
  end
end

local function frame_done()
  dev.group, dev.cmd, dev.want, dev.args = nil, nil, 0, {}
  if not dev.resp then dev.knocked = false end
end

local function byte_in(b)
  if dev.want > 0 then
    dev.args[#dev.args + 1] = b
    dev.want = dev.want - 1
    if dev.want == 0 then
      run(dev.group, dev.cmd, dev.args)
      frame_done()
    end
    return
  end
  if dev.group == nil then
    -- In command mode nothing but a knock starts a frame.
    if not dev.resp and not dev.knocked then
      if b == KNOCK[dev.knock_at + 1] then
        dev.knock_at = dev.knock_at + 1
        if dev.knock_at == #KNOCK then
          dev.knocked, dev.knock_at = true, 0
        end
      else
        dev.knock_at = (b == KNOCK[1]) and 1 or 0
      end
      return
    end
    dev.group = b
    return
  end
  dev.cmd = b
  local n = (ARGS[dev.group] or {})[b]
  if n == nil then
    -- Unknown: no arguments consumed, and failed where there's a header.
    log("unknown command $%02X/$%02X", dev.group, b)
    if dev.resp then
      begin_cmd(dev.group, b)
      end_cmd(false, dev.group, b, false)
    end
    frame_done()
    return
  end
  dev.want = n
  if n == 0 then
    run(dev.group, b, {})
    frame_done()
  end
end

-- The tap object has to be kept, or Lua collects it and the tap goes with it.
M.tap = mem:install_read_tap(0x0000, ROM_SIZE - 1, "rbcp", function(offset, d, mask)
  if M.quiet then return d end
  if late_left > 0 and dev.resp and offset == dev.bch + 5 then
    late_left = late_left - 1
    return late_val
  end
  if dev.resp and (offset >> 8) ~= dev.page then return d end
  if DEBUG then
    log("byte $%02X (group=%s cmd=%s want=%d)", offset & 0xFF,
        tostring(dev.group), tostring(dev.cmd), dev.want)
  end
  byte_in(offset & 0xFF)
  return d
end)

return M
