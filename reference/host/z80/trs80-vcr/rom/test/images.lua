-- images.lua — tests the Virtual Cassette Recorder ROM.  The cassette, from
-- images.sh, is:
--   - a SYSTEM program that isn't the one asked for
--   - the SYSTEM program asked for
--   - a BASIC program containing $55 followed by the first letter of the
--     SYSTEM program loaded
--
-- run.sh sets TRS80_CASSETTE to the cassette's files, in order, and
-- TRS80_SAVES to cassette_server.py's save directory.
--
-- Each cassette operation is timed.  So is each switch to image 2, from
-- image 1's loader to the first read of a cassette routine in image 2, and
-- each switch back, from image 2's to_image1 to the first read of image 1.

local BUILD = os.getenv("TRS80_HERE") .. "/../build"
local SAVES = os.getenv("TRS80_SAVES")

local PROGRAM_START = 0x42E9            -- Level II's BASIC program, ($40A4)
local SYSTEM_ENTRY = 0x40DF
local END_OF_PROGRAM = 0x40F9
local IMAGE1_RAM, IMAGE2_RAM = 1, 0     -- DustyBoot loads image 1 into slot 1
local LBCH, LBCH_SIZE = 0x029C, 12      -- image 1's back channel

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

local function wait_prompt(what, timeout)
  local limit = now() + timeout
  while not at_prompt() do
    if now() > limit then
      print_screen()
      fail(string.format("%s didn't finish within %g s", what, timeout))
    end
    frame()
  end
end

-- Waits for the > prompt that follows a program line or an edit, which
-- comes without READY.
local function wait_line_prompt(what)
  local limit = now() + 5
  while true do
    local last = ""
    for _, l in ipairs(screen()) do
      if l:find("%S") then last = l end
    end
    if last:find("^>") then return end
    if now() > limit then print_screen() fail(what .. " didn't end") end
    frame()
  end
end

-- Types a program line and waits for the prompt.
local function program_line(text)
  blank_screen()
  type(text .. "\n")
  wait_line_prompt(text)
end

-- Types a line and waits for BASIC's prompt or for text.  Returns the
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

-- ---------------------------------------------------------------------------
-- Switches between the images, timed from the emulated One ROM's reads of ROM A
-- ---------------------------------------------------------------------------

local function symbols(path)
  local s = {}
  for line in read_file(path):gmatch("[^\n]+") do
    local name, v = line:match("^([%w_]+)%s+(%x+)%s+%d+%s*$")
    if name then s[name:lower()] = tonumber(v, 16) end
  end
  return s
end

local s1, s2 = symbols(BUILD .. "/image1.lst"), symbols(BUILD .. "/image2.lst")
for _, n in ipairs({ "loader" }) do if not s1[n] then fail("image1.lst has no " .. n) end end
for _, n in ipairs({ "to_image1", "drv_entry" }) do if not s2[n] then fail("image2.lst has no " .. n) end end
local ENTRIES = { [0x01F8] = true, [0x0235] = true, [0x0264] = true, [0x0287] = true,
                  [0x0296] = true }

local timing = { state = "idle", there = {}, back = {} }

rbcp.on_read = function(addr)
  local slot = rbcp.active_slot()
  if timing.state == "idle" and slot == IMAGE1_RAM and addr == s1.loader then
    timing.state, timing.t = "switching", now()
  elseif timing.state == "switching" and slot == IMAGE2_RAM and addr == s2.drv_entry then
    timing.state = "switched"
  elseif timing.state == "switched" and ENTRIES[addr] then
    timing.there[#timing.there + 1] = now() - timing.t
    timing.state = "image 2"
  elseif timing.state ~= "switching back" and slot == IMAGE2_RAM and addr == s2.to_image1 then
    timing.state, timing.t = "switching back", now()
  elseif timing.state == "switching back" and slot == IMAGE1_RAM then
    timing.back[#timing.back + 1] = now() - timing.t
    timing.state = "idle"
  end
end

local function ms(list)
  local out = {}
  for _, v in ipairs(list) do out[#out + 1] = string.format("%.1f", v * 1000) end
  return table.concat(out, ", ")
end

-- Image 1 as make_images.py wrote it, ROM A then ROM B's first 4KB
local image1 = read_file(os.getenv("TRS80_IMAGES") .. "/image1_rom_a.bin")
    .. read_file(os.getenv("TRS80_IMAGES") .. "/image1_rom_b.bin"):sub(1, 0x1000)

-- Checks that image 1 is served again, unchanged except for its back
-- channel, and that the operation switched to image 2 and back once.
local function after_op(what)
  check(what .. ": RAM slot served", rbcp.active_slot(), IMAGE1_RAM)
  for a = 0, #image1 - 1 do
    if (a < LBCH or a >= LBCH + LBCH_SIZE) and rbcp.slot_byte(IMAGE1_RAM, a) ~= image1:byte(a + 1) then
      fail(string.format("%s: RAM slot %d at $%04X isn't image 1's", what, IMAGE1_RAM, a))
    end
  end
  if timing.state ~= "idle" then fail(what .. ": still " .. timing.state) end
  log("%s: switch %s ms, back %s ms", what, ms(timing.there), ms(timing.back))
  if #timing.there ~= 1 or #timing.back ~= 1 then
    fail(string.format("%s: %d switches to image 2 and %d back, wanted 1 of each",
                       what, #timing.there, #timing.back))
  end
  timing.there, timing.back = {}, {}
end

-- A timed cassette operation, which ends at BASIC's prompt or at text
local function op(line, timeout, text)
  local t = command(line, timeout, text)
  log("%s: %.2f s", line, t)
  return t
end

-- ---------------------------------------------------------------------------
-- SYSTEM.  The first SYSTEM file on the cassette is skipped, unless the one
-- asked for would load over BASIC's stack.
-- ---------------------------------------------------------------------------

-- Below BASIC's stack, with room for SYSTEM's use of it
local limit = cpu.state.SP.value - 64

local function fits(f)
  for _, b in ipairs(f.blocks) do
    if b.addr + #b.data > limit then return false end
  end
  return true
end

local sys = wanted
if not fits(wanted) then
  log("%s loads over BASIC's stack, so %s is loaded instead", wanted.name, skipped.name)
  sys = skipped
end
if not fits(sys) then fail(sys.name .. " loads over BASIC's stack too") end

-- BREAK at *? returns to READY.
local brk
for _, port in pairs(manager.machine.ioport.ports) do
  for name, field in pairs(port.fields) do
    if name == "Break" then brk = field end
  end
end
if not brk then fail("MAME's TRS-80 doesn't have a field called Break") end

-- Loads sys with SYSTEM, checks it and BREAKs back to READY.  SYSTEM's entry
-- address and the blocks in the BASIC program's space are cleared first, so
-- what is checked there was loaded this time.
local function system_load(why)
  poke(SYSTEM_ENTRY, 0)
  poke(SYSTEM_ENTRY + 1, 0)
  for _, b in ipairs(sys.blocks) do
    for a = math.max(b.addr, PROGRAM_START), b.addr + #b.data - 1 do poke(a, 0) end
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
    local diff = differences(peek_bytes(b.addr, #b.data), b.data, b.addr)
    if #diff > 0 then
      fail(string.format("%s's block at $%04X differs: %s", sys.name, b.addr,
                         table.concat(diff, " ")))
    end
  end
  log("%s's %d blocks are in RAM", sys.name, #sys.blocks)
  after_op("SYSTEM " .. sys.name .. why)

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

check("at READY: RAM slot served", rbcp.active_slot(), IMAGE1_RAM)
system_load("")

-- ---------------------------------------------------------------------------
-- CLOAD, then LIST and EDIT, which image 2 doesn't have
-- ---------------------------------------------------------------------------

local function check_program(what)
  check_bytes(what, peek_bytes(PROGRAM_START, #in_ram), in_ram, PROGRAM_START)
  check("($40F9), the end of the program", peek16(END_OF_PROGRAM),
        PROGRAM_START + #in_ram, "$%04X")
end

op("CLOAD", 600)
if screen_has("BAD") then print_screen() fail("CLOAD displayed BAD") end
check_program("the program in RAM after CLOAD")
after_op("CLOAD")

local line = basic.program[3] | (basic.program[4] << 8)
local listed
local function list_line()
  command("LIST " .. line, 10)
  listed = ""
  local lines = screen()
  for i = 1, #lines - 1 do
    if lines[i]:find("LIST " .. line, 1, true) then listed = lines[i + 1]:gsub(" +$", "") end
  end
  if not listed:find("^" .. line .. " ") then
    print_screen()
    fail(string.format("LIST %d displayed \"%s\"", line, listed))
  end
  log("LIST %d: %s", line, listed)
end

-- EDIT's L lists the line and starts it again.  ENTER ends the edit with the
-- line unchanged, at the > prompt without READY.
local function edit_line()
  blank_screen()
  type("EDIT " .. line .. "\n")
  wait(0.5)
  type("L")
  wait(0.5)
  local count = 0
  for _, l in ipairs(screen()) do
    if l:gsub(" +$", "") == listed then count = count + 1 end
  end
  if count == 0 then
    print_screen()
    fail(string.format("EDIT %d then L didn't list the line", line))
  end
  type("\n")
  wait_line_prompt("EDIT " .. line)
  log("EDIT %d listed the line", line)
end

list_line()
edit_line()
check_program("the program in RAM after EDIT")

-- ---------------------------------------------------------------------------
-- CSAVE and CLOAD?, then PRINT#-1 and INPUT#-1.  CLOAD stopped short of the
-- end of the last file on the cassette, so CSAVE's recording is the next one
-- read, and PRINT#-1's the one after X.
-- ---------------------------------------------------------------------------

op("CSAVE \"X\"", 600)
after_op("CSAVE")
local saved = read_file(SAVES .. "/X.cas")
local want = string.rep("\0", 256) .. "\xA5\xD3\xD3\xD3X"
for _, b in ipairs(in_ram) do want = want .. string.char(b) end
check_bytes("X.cas", bytes(saved, 1, #saved), bytes(want, 1, #want), 0)

op("CLOAD?", 600)
if screen_has("BAD") then print_screen() fail("CLOAD? displayed BAD") end
after_op("CLOAD?")

op("PRINT#-1,12345,-678", 60)
after_op("PRINT#-1")
local data = read_file(SAVES .. "/cassette-1.cas")
if data:sub(1, 257) ~= string.rep("\0", 256) .. "\xA5" or not data:find("12345", 258, true)
   or not data:find("-678", 258, true) then
  fail(string.format("cassette-1.cas is %q", data))
end
log("cassette-1.cas: %q", data:sub(258))

-- INPUT#-1 requires a program.  The line is added after the program's last
-- line and deleted after, so the program is as CLOAD left it.
local LINE = 65000
program_line(LINE .. " INPUT#-1,A,B:PRINT A;B")
op("RUN " .. LINE, 60)
local got = false
for _, l in ipairs(screen()) do
  if l:find("^ 12345 %-678") then got = true end
end
if not got then print_screen() fail("INPUT#-1 didn't read back 12345 and -678") end
log("INPUT#-1 read 12345 and -678")
after_op("INPUT#-1")
program_line(tostring(LINE))
check_program("the program in RAM after deleting line " .. LINE)

-- ---------------------------------------------------------------------------
-- CLOAD and SYSTEM again
-- ---------------------------------------------------------------------------

-- Cleared so the second CLOAD has to write every byte.  INPUT#-1 read to the
-- end of the cassette, so the load goes round to the BASIC file.
for a = PROGRAM_START, PROGRAM_START + #in_ram - 1 do poke(a, 0) end
op("CLOAD", 600)
if screen_has("BAD") then print_screen() fail("CLOAD displayed BAD") end
check_program("the program in RAM after a second CLOAD")
after_op("CLOAD again")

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

list_line()
edit_line()

-- ---------------------------------------------------------------------------
-- ON ERROR GOTO, for an error partway through PRINT#-1.  The error switches
-- back to image 1, so the handler's LIST works.  It runs last because the
-- file PRINT#-1 started is saved.  SYSTEM has loaded over the rest of the
-- program, so only its first line is checked.
-- ---------------------------------------------------------------------------

program_line(LINE .. " ON ERROR GOTO " .. LINE + 10 .. ":PRINT#-1,1/0")
program_line(LINE + 10 .. " LIST " .. line)
op("RUN " .. LINE, 60)
local n = 0
for _, l in ipairs(screen()) do
  if l:gsub(" +$", "") == listed then n = n + 1 end
end
if n == 0 then print_screen() fail("the ON ERROR GOTO handler's LIST didn't list the line") end
log("the ON ERROR GOTO handler listed line %d", line)
after_op("PRINT#-1 ended by an error")
edit_line()
log("bytes through the pipe: %d out, %d in", rbcp.pipe_out, rbcp.pipe_in)

local injected = {}
for k, v in pairs(rbcp.injected) do injected[#injected + 1] = k .. " " .. v end
table.sort(injected)
log("the device injected %s", table.concat(injected, ", "))
