-- What the commands of venule-rust do. Each function in `rust` belongs to an entry in plugin.toml.
local rust = {}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function count(n, one) return n .. " " .. one .. (n == 1 and "" or "s") end
local function add(list, x) list[#list + 1] = x end
local function lines(s) return ((s or ""):gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") end

-- Checking ---------------------------------------------------------------------

-- The error codes of the last check, by "path:row", for `explain`.
local codes = {}
-- The number of the check that goes on.
local going

-- Cargo gives paths from the folder of the workspace. The package's folder is known in full, and
-- its end is what such a path starts with.
local function full_path(name, manifest)
  if name:sub(1, 1) == "/" then return name end
  local dir = (manifest or ""):gsub("/[^/]*$", "")
  local best = dir
  local at = 0
  while true do
    at = dir:find("/", at + 1, true)
    if not at then break end
    local tail = dir:sub(at + 1)
    if tail ~= "" and name:sub(1, #tail + 1) == tail .. "/" then best = dir:sub(1, at - 1) break end
  end
  return best .. "/" .. name
end

-- Cargo counts characters, Venule counts bytes.
local function byte_col(text, col)
  if not text:find("[\128-\255]") then return col end
  local at = 1
  for _ = 2, col do
    at = at + 1
    while (text:byte(at) or 0) >= 128 and text:byte(at) < 192 do at = at + 1 end
  end
  return at
end

-- The place of a message. One inside of a macro from elsewhere belongs to where that is used.
local function place(message)
  for _, span in ipairs(message.spans or {}) do
    if span.is_primary then
      local label = span.label
      while span.expansion and span.expansion.span and span.file_name:match("^[/<]") do span = span.expansion.span end
      return span, label
    end
  end
end

local function problem(entry)
  local m = entry.message
  if m.level ~= "error" and m.level ~= "warning" then return end
  local span, label = place(m)
  if not span then return end
  local code = m.code and m.code.code
  local text = m.message
  if label and label ~= "" and not text:find(label, 1, true) then text = text .. ": " .. label end
  if code then text = text .. " (" .. code .. ")" end
  for _, child in ipairs(m.children or {}) do
    if child.message and not child.message:match("^for further information") and not child.message:match("^`#%[") then
      text = text .. "\n" .. child.level .. ": " .. child.message
    end
  end
  local source = span.text and span.text[1] and span.text[1].text or ""
  local col = byte_col(source, span.column_start)
  local to = span.line_end == span.line_start and byte_col(source, span.column_end) or #source + 1
  return {
    path = full_path(span.file_name, entry.manifest_path), row = span.line_start,
    col = col, end_col = math.max(to, col + 1), message = text, level = m.level,
  }, code
end

local function show(result, here)
  local problems, report, seen, errors, warnings, ended = {}, {}, {}, 0, 0, false
  codes = {}
  for line in lines(result.out) do
    if line:find('"reason":"build-finished"', 1, true) then ended = true end
    local entry = line:find('"reason":"compiler-message"', 1, true) and ven.json(line)
    if entry and entry.message then
      local p, code = problem(entry)
      if p then
        -- The same file is checked once as it is and once for its tests.
        local key = p.path .. ":" .. p.row .. ":" .. p.col .. ":" .. p.message
        if not seen[key] then
          seen[key] = true
          add(problems, p)
          if code then codes[p.path .. ":" .. p.row] = code end
          if p.level == "error" then errors = errors + 1 else warnings = warnings + 1 end
          for l in lines(trim(entry.message.rendered or p.message)) do add(report, l) end
          add(report, "")
        end
      elseif entry.message.level == "error" and not entry.message.message:match("^aborting due to") then
        add(report, entry.message.message)
      end
    end
  end
  ven.problems("cargo", problems)

  if result.code == -1 then return ven.say(trim(result.err) ~= "" and trim(result.err):match("^[^\n]*") or "The check was stopped", "bad") end
  if #problems == 0 and result.code ~= 0 then
    -- It did not get as far as the code: a mistake in Cargo.toml, no network, no Clippy.
    for l in lines(trim(result.err)) do add(report, l) end
    ven.panel("Check", report)
    return ven.say(result.err:find("clippy", 1, true) and not ended and "Clippy is missing: rustup component add clippy" or "The check did not work", "bad")
  end
  if #problems == 0 then
    ven.panel("Check", { "No problems" }, "keep")
    return ven.say("No problems", "good")
  end
  local mine = false
  for _, p in ipairs(problems) do if here and (p.path == here or p.path:sub(-#here - 1) == "/" .. here) then mine = true end end
  local what = {}
  if errors > 0 then add(what, count(errors, "error")) end
  if warnings > 0 then add(what, count(warnings, "warning")) end
  ven.panel("Check", report, "keep")
  ven.say(table.concat(what, " and ") .. ". " .. (mine and "]d goes there" or "Space d lists them") .. ", Space o shows more", errors > 0 and "bad" or nil)
end

function rust.check(file)
  local tool = ven.setting("check") == "check" and "check" or "clippy"
  if going then ven.stop(going) end
  ven.say("Checking…")
  local mine
  mine = ven.run({ "cargo", tool, "--workspace", "--all-targets", "--message-format", "json", beside = true }, function(result)
    if going ~= mine then return end
    going = nil
    show(result, file.path)
  end)
  going = mine
end

function rust.explain(file)
  local row, code = file:cursor().row, nil
  local word = (file:line(row) or ""):match("%f[%w](E%d%d%d%d)%f[%W]")
  for place, c in pairs(codes) do
    -- Clippy's own names have no explanation in rustc.
    if c:match("^E%d+$") and (place == file.path .. ":" .. row or place:sub(-#file.path - #tostring(row) - 2) == "/" .. file.path .. ":" .. row) then code = c end
  end
  ven.ask("Error to explain, such as E0502:", function(answer)
    local number = answer:match("%d+")
    if not number then return ven.say("“" .. answer .. "” is no error code", "bad") end
    local name = "E" .. ("0"):rep(4 - #number) .. number
    ven.run({ "rustc", "--explain", name }, function(result)
      if result.code ~= 0 then return ven.say("rustc knows nothing about " .. name, "bad") end
      ven.panel(name, result.out)
    end)
  end, code or word or "E")
end

-- Cargo ------------------------------------------------------------------------

-- Splits what you type like a shell does: at spaces, except in quotes.
local function words(s)
  local out, at = {}, 1
  while true do
    at = s:find("%S", at)
    if not at then return out end
    local word = ""
    while at <= #s and not s:sub(at, at):match("%s") do
      local c = s:sub(at, at)
      local stop = (c == "'" or c == '"') and s:find(c, at + 1, true)
      if stop then
        word, at = word .. s:sub(at + 1, stop - 1), stop + 1
      else
        word, at = word .. c, at + 1
      end
    end
    add(out, word)
  end
end

-- These ask questions, or reach other people and cannot be taken back. `:!` still runs them.
local hidden = { help = true, login = true, logout = true, owner = true, publish = true, yank = true }

function rust.cargo()
  if not ven.exists("Cargo.toml") then return ven.say("There is no Cargo.toml in this project") end
  ven.run({ "cargo", "--list" }, function(result)
    if result.code ~= 0 then return ven.panel("Cargo did not answer", result.out .. result.err) end
    local items = {}
    for line in lines(result.out) do
      local name, note = line:match("^%s+([%w_%-]+)%s*(.*)$")
      if name and not hidden[name] and not note:match("^alias:") and not note:match("^REMOVED") and not note:match("^DEPRECATED") then add(items, { title = name, note = note }) end
    end
    ven.pick("Cargo", items, function(item)
      ven.ask("cargo", function(line)
        local command = { "cargo", output = "show" }
        for _, w in ipairs(words(line)) do add(command, w) end
        if #command == 1 then return end
        ven.run(command, function(done)
          local good = done.code == 0
          ven.say("cargo " .. trim(line) .. (good and " is done" or " failed"), good and "good" or "bad")
        end)
      end, item.title .. " ")
    end)
  end)
end

-- Modules ----------------------------------------------------------------------

local keywords = {}
for w in ([[as async await break const continue crate dyn else enum extern false fn for gen if impl in let loop match mod
  move mut pub ref return self static struct super trait true try type unsafe use where while yield abstract become box
  do final macro override priv typeof unsized virtual]]):gmatch("%a+") do keywords[w] = true end

-- The folder that the modules declared in this file are in, with a slash at the end.
local function module_dir(path)
  local dir, name = path:match("^(.*/)([^/]+)%.rs$")
  if not dir then dir, name = "", path:match("^([^/]+)%.rs$") end
  if name == "mod" or name == "lib" or name == "main" or name == "build" then return dir end
  -- Each file in these folders is a program of its own.
  if dir == "src/bin/" or dir == "tests/" or dir == "examples/" or dir == "benches/" then return dir end
  return dir .. name .. "/"
end

-- The row that a new `mod` goes above: after the last one, or else before the first line of code.
local function module_row(rows)
  local after
  for r, line in ipairs(rows) do
    if line:match("^mod%s+[%w_#]+;") or line:match("^pub%s+mod%s+[%w_#]+;") or line:match("^pub%s*%b()%s*mod%s+[%w_#]+;") then
      -- `#[cfg(test)] mod tests;` tends to be the last one of all.
      if not (r > 1 and rows[r - 1]:match("^#%[")) or not after then after = r end
    end
  end
  if after then return after + 1, true end
  local r, open = 1, false
  while rows[r] do
    local line = rows[r]
    if open then
      open = not line:find("%]%s*$")
    elseif line:match("^#!%[") then
      open = not line:find("%]%s*$")
    elseif not line:match("^//!") and not line:match("^%s*$") and not line:match("^//[^/]") then
      break
    end
    r = r + 1
  end
  return r, false
end

function rust.new_module(file)
  if not file.path:match("%.rs$") then return ven.say("Save this file first. A module is declared in the file around it", "bad") end
  local parent = file.path
  ven.ask("New module in " .. parent .. " (pub in front if others may use it):", function(answer)
    local seen, name = trim(answer):match("^(pub%s*%b())%s*([%w_]+)$")
    if not seen then seen, name = trim(answer):match("^(pub)%s+([%w_]+)$") end
    if not seen then name = trim(answer):match("^[%w_]+$") end
    if not name or name:match("^%d") or name == "_" or keywords[name] then return ven.say("“" .. answer .. "” is no name for a module", "bad") end
    local text = ven.read(parent)
    if not text then return ven.say("Save " .. parent .. " first", "bad") end
    local base = module_dir(parent)
    local path = base .. name .. ".rs"
    if ven.exists(base .. name .. "/mod.rs") then path = base .. name .. "/mod.rs" end

    local rows, declared = {}, false
    for line in lines(text) do
      add(rows, line)
      if line:match("^%s*mod%s+" .. name .. "%s*[;{]") or line:match("^%s*pub.-%f[%w]mod%s+" .. name .. "%s*[;{]") then declared = true end
    end
    if not declared then
      local row, beside = module_row(rows)
      local new = { (seen and seen .. " " or "") .. "mod " .. name .. ";" }
      if not beside and rows[row] and rows[row] ~= "" then add(new, "") end
      -- What `lines` sees after the last line break is no line of the file.
      local last = text:sub(-1) == "\n" and #rows - 1 or #rows
      row = math.min(row, last + 1)
      -- An empty file has one empty line, which the new one replaces.
      local empty = not text:find("%S")
      ven.edit({ [parent] = empty and { row = 1, end_row = 1, lines = new } or { row = row, end_row = row - 1, lines = new } })
    end
    if ven.exists(path) then
      ven.open(path)
      return ven.say(path .. " is there already" .. (declared and "" or ". " .. parent .. " knows it now"))
    end
    ven.create(path, "")
    ven.say(declared and path .. " is new" or path .. " is new, and " .. parent .. " knows it. :wa saves both", "good")
  end)
end

-- Tests ------------------------------------------------------------------------

-- Where you were in a file before you went to its tests.
local came_from = {}

function rust.code_and_tests(file)
  local first, last
  for r = 1, file:rows() do
    local line = file:line(r)
    if line:match("^mod%s+tests?%s*;") then
      local base = module_dir(file.path)
      local name = line:match("mod%s+(%w+)")
      for _, path in ipairs({ base .. name .. ".rs", base .. name .. "/mod.rs" }) do if ven.exists(path) then return ven.open(path) end end
    end
    if line:match("^mod%s+tests?%s*{") then first = r elseif first and not last and line:match("^}") then last = r end
  end
  local row = file:cursor().row
  if first and row >= first - 1 and row <= (last or file:rows()) then
    return ven.open(file.path, math.min(came_from[file.path] or 1, first - 1), 1)
  end
  -- A file with the tests of the one around it.
  local around = file.path:match("^(.*)/tests?%.rs$")
  if not first and around then
    for _, path in ipairs({ around .. ".rs", around .. "/mod.rs", around .. "/lib.rs", around .. "/main.rs" }) do if ven.exists(path) then return ven.open(path) end end
  end
  came_from[file.path] = row
  if first then return ven.open(file.path, first, 1) end
  if file.path:match("^tests/") then return ven.say("This file is all tests") end
  local n = file:rows()
  local new = { "#[cfg(test)]", "mod tests {", "    use super::*;", "", "    #[test]", "    fn it_works() {", "        todo!();", "    }", "}" }
  if (file:line(n) or "") ~= "" then table.insert(new, 1, "") end
  file:edit({ row = n + 1, end_row = n, lines = new })
  ven.open(file.path, n + #new - 2, 9)
  ven.say("This file had no tests yet. u takes them away again")
end

return rust
