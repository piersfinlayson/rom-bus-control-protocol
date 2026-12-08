-- casdrv.lua — tests CASDRV/CMD against the cassette that casdrv.sh puts together:
-- a SYSTEM program that isn't the one asked for, the SYSTEM program asked for,
-- then a BASIC program containing $55 followed by the first letter of the
-- SYSTEM program loaded.
--
-- run.sh sets TRS80_CASSETTE to the cassette's files, in order, and
-- TRS80_SAVES to cassette_server.py's save directory.  TRS80_RAM is 16, 32 or
-- 48, as trs80.lua presents the machine.

local BUILD = os.getenv("TRS80_HERE") .. "/../build"
local RAM_KB = tonumber(os.getenv("TRS80_RAM") or "48")
local SAVES = os.getenv("TRS80_SAVES")

local PROGRAM_START = 0x42E9            -- Level II's BASIC program, ($40A4)
local TOP_OF_MEMORY = 0x40B1
local SYSTEM_ENTRY = 0x40DF
local END_OF_PROGRAM = 0x40F9
local JP = 0xC3

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then fail("can't open " .. path) end
  local s = f:read("a")
  f:close()
  return s
end

local function bytes(s, from, to)
  local t = {}
  for i = from, to do t[#t + 1] = s:byte(i) end
  return t
end

-- ---------------------------------------------------------------------------
-- The cassette, from the files
-- ---------------------------------------------------------------------------

-- The bytes after a file's first leader and sync byte.
local function after_sync(path, s)
  local zeros = 0
  for i = 1, #s do
    local b = s:byte(i)
    if b == 0 then
      zeros = zeros + 1
    elseif b == 0xA5 and zeros >= 128 then
      return s:sub(i + 1)
    else
      break
    end
  end
  fail(path .. " doesn't start with a leader and sync byte")
end

-- A BASIC file is D3 D3 D3, a name byte, then the program, which Level II
-- reads up to three $00 bytes in a row.
local function parse_basic(path, d)
  local zeros, i = 0, 5
  while zeros < 3 do
    if i > #d then fail(path .. ": the program doesn't end with three $00 bytes") end
    zeros = d:byte(i) == 0 and zeros + 1 or 0
    i = i + 1
  end
  return { kind = "BASIC", name = d:sub(4, 4), program = bytes(d, 5, i - 1),
           trailing = bytes(d, i, #d), data = d }
end

-- A SYSTEM file is $55, a six character name, blocks of $3C, length,
-- address, data and checksum, then $78 and the entry address.
local function parse_system(path, d)
  local f = { kind = "SYSTEM", name = d:sub(2, 7):gsub(" +$", ""), blocks = {} }
  local i = 8
  while true do
    local b = d:byte(i)
    if not b then fail(path .. ": the blocks don't end with an entry address") end
    if b == 0x3C then
      local n = d:byte(i + 1)
      if n == 0 then n = 256 end
      local addr = d:byte(i + 2) | (d:byte(i + 3) << 8)
      local sum = (d:byte(i + 2) + d:byte(i + 3)) & 0xFF
      for k = 0, n - 1 do sum = (sum + d:byte(i + 4 + k)) & 0xFF end
      if sum ~= d:byte(i + 4 + n) then
        fail(string.format("%s: the block at $%04X has a bad checksum", path, addr))
      end
      f.blocks[#f.blocks + 1] = { addr = addr, data = bytes(d, i + 4, i + 3 + n) }
      i = i + 5 + n
    elseif b == 0x78 then
      f.entry = d:byte(i + 1) | (d:byte(i + 2) << 8)
      return f
    else
      i = i + 1
    end
  end
end

local function parse(path)
  local d = after_sync(path, read_file(path))
  if d:sub(1, 3) == "\xD3\xD3\xD3" then return parse_basic(path, d) end
  if d:sub(1, 1) == "\x55" then return parse_system(path, d) end
  fail(path .. " is neither a BASIC nor a SYSTEM file")
end

local cassette = {}
for path in os.getenv("TRS80_CASSETTE"):gmatch("[^\n]+") do
  local f = parse(path)
  f.file = path:match("[^/]*$")
  cassette[#cassette + 1] = f
end
local skipped, wanted, basic = cassette[1], cassette[2], cassette[3]
if #cassette ~= 3 or skipped.kind ~= "SYSTEM" or wanted.kind ~= "SYSTEM" or basic.kind ~= "BASIC" then
  fail("the cassette must be a SYSTEM file, a SYSTEM file and a BASIC file")
end

-- The program as it is in RAM after CLOAD.  Level II rewrites each line's
-- link to the next line ($1AFC), because the cassette's links are where the
-- program was when it was saved.
local function relinked(program)
  local p, out = 1, {}
  for i, b in ipairs(program) do out[i] = b end
  while out[p] ~= 0 or out[p + 1] ~= 0 do
    local q = p + 4
    while out[q] ~= 0 do q = q + 1 end
    local next = PROGRAM_START + q            -- q + 1, less 1 for Lua
    out[p], out[p + 1] = next & 0xFF, next >> 8
    p = q + 1
  end
  return out
end

local in_ram = relinked(basic.program)

-- ---------------------------------------------------------------------------
-- Checks
-- ---------------------------------------------------------------------------

local function differences(got, want, base)
  local out = {}
  for i = 1, math.max(#got, #want) do
    if got[i] ~= want[i] then
      out[#out + 1] = string.format("$%04X %s/%s", base + i - 1,
        got[i] and string.format("%02X", got[i]) or "--",
        want[i] and string.format("%02X", want[i]) or "--")
      if #out == 8 then out[#out + 1] = "..." break end
    end
  end
  return out
end

local function check_bytes(what, got, want, base)
  local diff = differences(got, want, base)
  if #diff > 0 then
    fail(string.format("%s: %d bytes, wanted %d. Differences (got/wanted): %s",
                       what, #got, #want, table.concat(diff, " ")))
  end
  log("%s: %d bytes match", what, #want)
end

local function check(what, got, want, fmt)
  fmt = fmt or "%s"
  if got ~= want then
    fail(string.format("%s: got " .. fmt .. ", wanted " .. fmt, what, got, want))
  end
  log("%s: " .. fmt, what, got)
end

local function screen_has(text) return table.concat(screen(), "\n"):find(text, 1, true) end

-- Blanks the screen's memory, so text that appears afterwards is new.
local function blank_screen()
  for a = 0x3C00, 0x3FFF do poke(a, 0x20) end
end

-- READY then the > prompt.  CLOAD displays READY before it relinks the
-- program, so READY alone isn't the end.
local function at_prompt()
  local lines = screen()
  for i = 1, #lines - 1 do
    if lines[i]:find("^READY") and lines[i + 1]:find("^>") then return true end
  end
  return false
end

-- Types a line and waits for BASIC's prompt, or for text.  Returns the
-- emulated seconds from ENTER.
local function command(line, timeout, text)
  blank_screen()
  type(line .. "\n")
  local t = now()
  local limit = t + timeout
  while not (text and screen_has(text) or not text and at_prompt()) do
    if now() > limit then
      print_screen()
      fail(string.format("\"%s\" didn't finish within %g s", line, timeout))
    end
    frame()
  end
  return now() - t
end

local function syms()
  local s = {}
  for name, v in read_file(BUILD .. "/driver_syms.z"):gmatch("(DRIVER_[%w_]+)%s+equ%s+%$(%x+)") do
    s[name] = tonumber(v, 16)
  end
  return s
end

-- driver_0.cim relocated to base with driver_reloc.bin, as the installer does.
local function driver_image(base)
  local cim = read_file(BUILD .. "/driver_0.cim")
  local img = bytes(cim, 1, #cim)
  local tab = read_file(BUILD .. "/driver_reloc.bin")
  local at = 0
  for i = 1, #tab do
    local step = tab:byte(i)
    if step == 0 then break end
    at = at + step
    if step ~= 255 then
      local v = img[at + 1] | (img[at + 2] << 8)
      v = (v + base) & 0xFFFF
      img[at + 1], img[at + 2] = v & 0xFF, v >> 8
    end
  end
  return img
end

-- ---------------------------------------------------------------------------
-- Install
-- ---------------------------------------------------------------------------

local ERRORS = { "NOT FOUND", "REQUIRES RBCP", "PIPE", "NOT RESPONDING", "FAILED",
                 "MISMATCH", "NOT INSTALLED", "POWER CYCLE" }
local seen, order = {}, {}
local started = now()
local t = now() + 20
while not screen_has("READY") do
  for _, line in ipairs(screen()) do
    line = line:gsub(" +$", "")
    if line ~= "" and not seen[line] then
      seen[line] = true
      order[#order + 1] = line
      for _, e in ipairs(ERRORS) do
        if line:find(e, 1, true) then print_screen() fail("installing: " .. line) end
      end
    end
  end
  if now() > t then print_screen() fail("READY didn't appear within 20 s") end
  frame()
end
log("seen while installing: %s", table.concat(order, " | "))
local version = read_file(os.getenv("TRS80_HERE") .. "/../src/casdrv.z")
    :match('\nAPP_VERSION%s+macro%s*\n%s*defb%s+"([^"]*)"')
if not version then fail("src/casdrv.z doesn't define APP_VERSION") end
for _, want in ipairs({ "CASDRV " .. version .. " - ONE ROM USB CASSETTE",
                        "CONNECTING TO ONE ROM",
                        "CONNECTING TO CASSETTE SERVER" }) do
  if not seen[want] then fail("\"" .. want .. "\" didn't appear while installing") end
end
log("installed in %.2f s", now() - started)

local s = syms()
local top = ({ [16] = 0x7FFF, [32] = 0xBFFF, [48] = 0xFFFF })[RAM_KB]
local base = top + 1 - s.DRIVER_END
log("driver at $%04X-$%04X, %d bytes, %d of them code", base, top, s.DRIVER_END,
    s.DRIVER_CODE_END)
check("($40B1), BASIC's top of memory", peek16(TOP_OF_MEMORY), base - 1, "$%04X")

for _, e in ipairs({ { 0x01F8, "DRIVER_MOTOR_OFF" }, { 0x0235, "DRIVER_READ_BYTE" },
                     { 0x0264, "DRIVER_WRITE_BYTE" }, { 0x0287, "DRIVER_WRITE_LEADER" },
                     { 0x0296, "DRIVER_READ_LEADER" } }) do
  local a = e[1]
  local op = rbcp.slot_byte(0, a)
  local to = rbcp.slot_byte(0, a + 1) | (rbcp.slot_byte(0, a + 2) << 8)
  if op ~= JP or to ~= base + s[e[2]] then
    fail(string.format("slot 0 at $%04X holds %02X %04X, wanted JP $%04X", a, op, to,
                       base + s[e[2]]))
  end
end
log("slot 0 patched at %s", table.concat(slot_changes(0), " "))
check_slot0()

local img = driver_image(base)
img[s.DRIVER_PIPE_OUT + 1] = 0
img[s.DRIVER_PIPE_IN + 1] = 1
img[s.DRIVER_BASIC + 1] = rbcp.slot_byte(0, 0x0E04)
img[s.DRIVER_SEQ + 1] = 1                      -- the installer's HELLO
check_bytes("the driver in RAM", peek_bytes(base, s.DRIVER_CODE_END), img, base)

-- The driver's stack, filled so the end of the test shows how much was used.
local STACK_FILL = 0xA5
local stack = base + s.DRIVER_STACK - s.DRIVER_STACK_SIZE
for a = stack, base + s.DRIVER_STACK - 1 do poke(a, STACK_FILL) end

-- ---------------------------------------------------------------------------
-- SYSTEM.  The first SYSTEM file on the cassette is skipped, unless the one
-- asked for would load over the driver.
-- ---------------------------------------------------------------------------

local function fits(f)
  for _, b in ipairs(f.blocks) do
    if b.addr + #b.data > base then return false end
  end
  return true
end

local sys = wanted
if not fits(wanted) then
  log("%s loads over the driver, so %s is loaded instead", wanted.name, skipped.name)
  sys = skipped
end
if not fits(sys) then fail(sys.name .. " loads over the driver too") end

-- BREAK at *? returns to READY.
local brk
for _, port in pairs(manager.machine.ioport.ports) do
  for name, field in pairs(port.fields) do
    if name == "Break" then brk = field end
  end
end
if not brk then
  local names = {}
  for _, port in pairs(manager.machine.ioport.ports) do
    for name in pairs(port.fields) do names[#names + 1] = name end
  end
  fail("MAME's TRS-80 doesn't have a field called Break: " .. table.concat(names, ", "))
end

-- Loads sys with SYSTEM, checks it and BREAKs back to READY.  SYSTEM's entry
-- address and the blocks in the BASIC program's space are cleared first, so
-- what is checked there was loaded this time.
local function system_load(why)
  poke(SYSTEM_ENTRY, 0)
  poke(SYSTEM_ENTRY + 1, 0)
  for _, b in ipairs(sys.blocks) do
    for a = math.max(b.addr, PROGRAM_START), math.min(b.addr + #b.data, base) - 1 do
      poke(a, 0)
    end
  end
  command("SYSTEM", 5, "*?")
  blank_screen()
  type(sys.name .. "\n")
  local t0 = now()
  local t = now() + 600
  while peek16(SYSTEM_ENTRY) ~= sys.entry or not screen_has("*?") do
    if now() > t then print_screen() fail("SYSTEM " .. sys.name .. " didn't finish within 600 s") end
    frame()
  end
  log("SYSTEM %s%s: %.2f s", sys.name, why, now() - t0)
  if peek(0x3C3E) == 0x43 then
    print_screen()
    fail("SYSTEM displayed C, for a checksum error")
  end
  check("($40DF), SYSTEM's entry address", peek16(SYSTEM_ENTRY), sys.entry, "$%04X")
  for _, b in ipairs(sys.blocks) do
    local got = peek_bytes(b.addr, #b.data)
    local diff = differences(got, b.data, b.addr)
    if #diff > 0 then
      fail(string.format("%s's block at $%04X differs: %s", sys.name, b.addr,
                         table.concat(diff, " ")))
    end
  end
  log("%s's %d blocks are in RAM", sys.name, #sys.blocks)

  blank_screen()
  brk:set_value(1)
  wait(0.2)
  brk:clear_value()
  t = now() + 5
  while not at_prompt() do
    if now() > t then print_screen() fail("BREAK at *? didn't return to READY") end
    frame()
  end
end

system_load("")

-- ---------------------------------------------------------------------------
-- CLOAD, CSAVE, CLOAD? and CLOAD again
-- ---------------------------------------------------------------------------

local function check_program(what)
  check_bytes(what, peek_bytes(PROGRAM_START, #in_ram), in_ram, PROGRAM_START)
  check("($40F9), the end of the program", peek16(END_OF_PROGRAM),
        PROGRAM_START + #in_ram, "$%04X")
end

log("CLOAD: %.2f s", command("CLOAD", 600))
if screen_has("BAD") then print_screen() fail("CLOAD displayed BAD") end
check_program("the program in RAM after CLOAD")
local relinks = 0
for i = 1, #in_ram do
  if in_ram[i] ~= basic.program[i] then relinks = relinks + 1 end
end
log("%d bytes of line links differ from the cassette's", relinks)
log("%d bytes on the cassette after the program: %s", #basic.trailing, hex(basic.trailing))

local line = basic.program[3] | (basic.program[4] << 8)
command("LIST " .. line, 10)
local listed = ""
local lines = screen()
for i = 1, #lines - 1 do
  if lines[i]:find("LIST " .. line, 1, true) then listed = lines[i + 1]:gsub(" +$", "") end
end
if not listed:find("^" .. line .. " ") then
  print_screen()
  fail(string.format("LIST %d displayed \"%s\"", line, listed))
end
log("LIST %d: %s", line, listed)

log("CSAVE \"X\": %.2f s", command("CSAVE \"X\"", 600))
local saved = read_file(SAVES .. "/X.cas")
local want = string.rep("\0", 256) .. "\xA5\xD3\xD3\xD3X"
for _, b in ipairs(in_ram) do want = want .. string.char(b) end
check_bytes("X.cas", bytes(saved, 1, #saved), bytes(want, 1, #want), 0)

log("CLOAD?: %.2f s", command("CLOAD?", 600))
if screen_has("BAD") then print_screen() fail("CLOAD? displayed BAD") end

-- Cleared so the second CLOAD has to write every byte.  The cassette was read to
-- the end of X, so the load goes round to the BASIC file.
for a = PROGRAM_START, PROGRAM_START + #in_ram - 1 do poke(a, 0) end
log("CLOAD again: %.2f s", command("CLOAD", 600))
if screen_has("BAD") then print_screen() fail("CLOAD displayed BAD") end
check_program("the program in RAM after a second CLOAD")

-- SYSTEM again, from after the BASIC file.  Level II's SYSTEM doesn't go back
-- to the start of the name when a match fails partway, so $55 and the name's
-- first letter in the BASIC program stop it finding the file by reading the
-- cassette.  The driver sends the name, and cassette_server.py goes to the
-- file.
local partial = false
for i = 1, #basic.program - 1 do
  if basic.program[i] == 0x55 and basic.program[i + 1] == sys.name:byte(1) then partial = true end
end
if not partial then
  fail(string.format("%s doesn't contain $55 then %s, so SYSTEM %s after it doesn't test the driver sending the name",
                     basic.file, sys.name:sub(1, 1), sys.name))
end
system_load(" from after " .. basic.file)
log("bytes through the pipe: %d out, %d in", rbcp.pipe_out, rbcp.pipe_in)

local unused = 0
while unused < s.DRIVER_STACK_SIZE and peek(stack + unused) == STACK_FILL do
  unused = unused + 1
end
if unused == 0 then fail("the driver used all of its stack") end
log("the driver used %d of its %d stack bytes", s.DRIVER_STACK_SIZE - unused,
    s.DRIVER_STACK_SIZE)

local injected = {}
for k, v in pairs(rbcp.injected) do injected[#injected + 1] = k .. " " .. v end
table.sort(injected)
log("the device injected %s", table.concat(injected, ", "))
