-- trs80.lua — boots image 1 on MAME's TRS-80 Model I as DustyBoot does, with
-- rbcp_dev.lua in the ROM sockets and cassette_server.py at the far end of
-- the pipe, then runs a test script against it.
--
-- run.sh sets these:
--   TRS80_HERE    this directory
--   TRS80_PORT    the port cassette_server.py connects to
--   TRS80_IMAGES  the directory make_images.py wrote the images to
--   TRS80_TEST    the test script, or unset to run TRS80_SECONDS and print the
--                 screen
--   TRS80_RAM     16, 32 or 48, the KB of RAM
--
-- A test script runs as a coroutine once BASIC is at READY.  It calls the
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
-- MAME removes a tap once it is garbage collected, so this one is global.
NO_RAM_TAP = nil
if RAM_KB < 48 then
  NO_RAM_TAP = mem:install_read_tap(0x4000 + RAM_KB * 1024, 0xFFFF, "no_ram",
                                function() return 0xFF end)
end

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

T.rbcp = rbcp
T.cpu = cpu

-- cassette_server.py replies to HELLO, seq 0, with 'T' and its protocol, 3.
-- The reply is read here so it never reaches the images.  The wait is in real
-- seconds because cassette_server.py's start-up is.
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

-- An image as stored in rbcp_dev.lua's slots: ROM A, then ROM B's first 4KB.
local function image(n)
  local dir = os.getenv("TRS80_IMAGES")
  local t, i = {}, 0
  for _, rom in ipairs({ { "a", 0x2000 }, { "b", 0x1000 } }) do
    local path = string.format("%s/image%d_rom_%s.bin", dir, n, rom[1])
    local f = io.open(path, "rb")
    if not f then T.fail("can't open " .. path) end
    local s = f:read(rom[2])
    f:close()
    if not s or #s ~= rom[2] then T.fail(path .. " is too short") end
    for k = 1, #s do t[i] = s:byte(k) i = i + 1 end
  end
  return t
end

local function main()
  -- DustyBoot runs Level II's start-up from image 1, which reaches the same
  -- prompt as starting from $0000 does.
  rbcp.boot({ image(1), image(2) })
  cpu.state.PC.value = 0
  T.wait_for("SIZE?", 10)              -- MEM SIZE? or MEMORY SIZE?
  far_end_ready()
  T.type("\n")
  T.wait_for("READY", 10)
  say("image 1 at READY")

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
