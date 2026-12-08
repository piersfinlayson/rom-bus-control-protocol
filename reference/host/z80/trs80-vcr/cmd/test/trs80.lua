-- trs80.lua — starts a CMD program on MAME's TRS-80 Model I the way DustyBoot
-- does, with rbcp_dev.lua in ROM A's socket and cassette_server.py at the far
-- end of the pipe, then runs a test script against it.
--
-- run.sh sets these:
--   TRS80_HERE   this directory
--   TRS80_PORT   the port cassette_server.py connects to
--   TRS80_CMD    the CMD file
--   TRS80_TEST   the test script, or unset to run TRS80_SECONDS and print the
--                screen
--   TRS80_RAM    16, 32 or 48, the KB of RAM
--
-- A test script runs as a coroutine once the CMD has started.  It calls the
-- helpers below and fails by calling fail() or raising an error.  Reaching its
-- end is a pass.

local here = os.getenv("TRS80_HERE")
local rbcp = dofile(here .. "/rbcp_dev.lua")

local cpu = manager.machine.devices[":maincpu"]
local mem = cpu.spaces["program"]
local kbd = manager.machine.natkeyboard

-- MAME's Model I has 48KB of RAM.  A smaller machine's missing RAM reads as
-- $FF.
local RAM_KB = tonumber(os.getenv("TRS80_RAM") or "48")
if RAM_KB ~= 16 and RAM_KB ~= 32 and RAM_KB ~= 48 then
  error("TRS80_RAM must be 16, 32 or 48")
end
-- A tap that isn't referenced is collected, and goes with it.
NO_RAM_TAP = nil
if RAM_KB < 48 then
  NO_RAM_TAP = mem:install_read_tap(0x4000 + RAM_KB * 1024, 0xFFFF, "no_ram",
                                function() return 0xFF end)
end

-- DustyBoot's hand-over: BASIC's vectors at $4000-$4035 and nothing else set.
local FILL_FROM, FILL_TO, FILL = 0x4036, 0x5BFF, 0xE5
local START_SP = 0x5BFF

-- Level II's cassette entry points, three bytes each, which CASDRV patches.
local CASSETTE_ENTRIES = { 0x01F8, 0x0235, 0x0264, 0x0287, 0x0296 }

local function say(fmt, ...) print(string.format("[trs80] " .. fmt, ...)) end

local T = setmetatable({}, { __index = _G })

function T.fail(msg) error(msg, 0) end

function T.log(fmt, ...) print(string.format("[test] " .. fmt, ...)) end

-- Emulated seconds since the machine started.
function T.now() return manager.machine.time:as_double() end

function T.frame() coroutine.yield() end

function T.wait(seconds)
  local t = T.now() + seconds
  while T.now() < t do T.frame() end
end

function T.peek(addr)
  rbcp.quiet = true
  local v = mem:read_u8(addr)
  rbcp.quiet = false
  return v
end

function T.peek16(addr) return T.peek(addr) | (T.peek(addr + 1) << 8) end

function T.peek_bytes(addr, n)
  local t = {}
  for i = 0, n - 1 do t[#t + 1] = T.peek(addr + i) end
  return t
end

function T.poke(addr, v) mem:write_u8(addr, v) end

function T.hex(bytes)
  local s = {}
  for _, b in ipairs(bytes) do s[#s + 1] = string.format("%02X", b) end
  return table.concat(s, " ")
end

-- The screen as 16 lines of 64 characters.  A graphics character is a #.
function T.screen()
  local lines = {}
  for r = 0, 15 do
    local s = {}
    for c = 0, 63 do
      local b = T.peek(0x3C00 + r * 64 + c)
      if b >= 0x80 then b = 0x23 elseif b < 0x20 then b = b + 0x40 end
      s[#s + 1] = string.char(b)
    end
    lines[#lines + 1] = table.concat(s)
  end
  return lines
end

function T.print_screen()
  for r, line in ipairs(T.screen()) do print(string.format("%02d|%s|", r - 1, line)) end
end

function T.on_screen(text)
  return table.concat(T.screen(), "\n"):find(text, 1, true) ~= nil
end

function T.wait_for(text, seconds)
  local t = T.now() + seconds
  while not T.on_screen(text) do
    if T.now() >= t then
      T.print_screen()
      T.fail(string.format("\"%s\" didn't appear on the screen within %g s", text, seconds))
    end
    T.frame()
  end
end

-- Types text through MAME's natural keyboard.  A line feed is ENTER.
function T.type(text)
  kbd:post((text:gsub("\n", "\r")))
  while kbd.is_posting do T.frame() end
end

-- The slots as they start.  Slot 0 is Level II's ROM A.
local original = { [0] = {}, [1] = {} }
for s = 0, 1 do
  for i = 0, 0x1FFF do original[s][i] = rbcp.slot_byte(s, i) end
end

-- Address ranges where a slot differs from how it started, as strings.
function T.slot_changes(slot)
  local was, out, i = original[slot], {}, 0
  while i <= 0x1FFF do
    if rbcp.slot_byte(slot, i) ~= was[i] then
      local j = i
      while j < 0x1FFF and rbcp.slot_byte(slot, j + 1) ~= was[j + 1] do j = j + 1 end
      out[#out + 1] = i == j and string.format("$%04X", i) or string.format("$%04X-$%04X", i, j)
      i = j + 1
    else
      i = i + 1
    end
  end
  return out
end

-- Fails unless slot 0 matches ROM A everywhere but the cassette entry points.
function T.check_slot0()
  local allowed = {}
  for _, a in ipairs(CASSETTE_ENTRIES) do
    for i = 0, 2 do allowed[a + i] = true end
  end
  local bad = {}
  for i = 0, 0x1FFF do
    if rbcp.slot_byte(0, i) ~= original[0][i] and not allowed[i] then bad[#bad + 1] = i end
  end
  if #bad > 0 then
    T.fail(string.format("slot 0 differs from ROM A outside the cassette entry points: %s",
                         table.concat(T.slot_changes(0), " ")))
  end
end

T.rbcp = rbcp
T.cpu = cpu

-- Loads a TRS-80 CMD file into RAM and returns its transfer address.
local function load_cmd(path)
  local f = io.open(path, "rb")
  if not f then T.fail("can't open " .. path) end
  local s = f:read("a")
  f:close()
  local i = 1
  while i <= #s do
    local kind, len = s:byte(i), s:byte(i + 1)
    if not len then T.fail(path .. ": truncated record") end
    if kind == 0x01 then
      if len < 3 then len = len + 256 end
      local addr = s:byte(i + 2) | (s:byte(i + 3) << 8)
      if addr < 0x4000 or addr + len - 2 > 0x10000 then
        T.fail(string.format("%s: a block at $%04X is outside RAM", path, addr))
      end
      for k = 0, len - 3 do mem:write_u8(addr + k, s:byte(i + 4 + k)) end
      i = i + 2 + len
    elseif kind == 0x02 then
      return s:byte(i + 2) | (s:byte(i + 3) << 8)
    elseif kind == 0x05 then
      i = i + 2 + len
    else
      T.fail(string.format("%s: record type $%02X isn't supported", path, kind))
    end
  end
  T.fail(path .. " has no transfer address")
end

-- cassette_server.py answers HELLO, seq 0, with 'T' and its protocol, 3.  The
-- reply is taken here so the CMD never sees it.  The wait is in real seconds
-- because cassette_server.py's start-up is.
local function far_end_ready()
  rbcp.far_end_send("\xFE\0\6\0\x66\x3A")
  local t = os.time() + 20
  while true do
    local r = rbcp.far_end_take(4)
    if r == "\0\2T\3" then return end
    if r then
      T.fail("cassette_server.py answered HELLO with "
        .. T.hex({ r:byte(1, 4) }))
    end
    if os.time() >= t then
      T.fail("cassette_server.py didn't answer HELLO within 20 s")
    end
    T.frame()
  end
end

local function main()
  T.wait_for("SIZE?", 10)              -- MEM SIZE? or MEMORY SIZE?
  far_end_ready()
  for a = FILL_FROM, FILL_TO do mem:write_u8(a, FILL) end
  local start = load_cmd(os.getenv("TRS80_CMD"))
  cpu.state.SP.value = START_SP
  cpu.state.IM.value = 1
  cpu.state.IFF1.value = 1
  cpu.state.IFF2.value = 1
  cpu.state.PC.value = start
  say("%s started at $%04X", os.getenv("TRS80_CMD"):match("[^/]*$"), start)

  local test = os.getenv("TRS80_TEST")
  if test and test ~= "" then
    local chunk, err = loadfile(test, "t", T)
    if not chunk then T.fail(err) end
    chunk()
  else
    T.wait(tonumber(os.getenv("TRS80_SECONDS") or "5"))
    T.print_screen()
  end
end

local port = os.getenv("TRS80_PORT")
if not port then error("TRS80_PORT isn't set") end
rbcp.listen(port)

local co = coroutine.create(main)
local finished = false

local function finish(msg)
  finished = true
  if msg then say("FAIL: %s", msg) else say("PASS") end
  manager.machine:exit()
end

emu.register_frame_done(function()
  if finished then return end
  rbcp.pump()
  if rbcp.stopped then return finish(rbcp.stopped) end
  local ok, err = coroutine.resume(co)
  if not ok then return finish(tostring(err)) end
  if coroutine.status(co) == "dead" then finish(nil) end
end)
