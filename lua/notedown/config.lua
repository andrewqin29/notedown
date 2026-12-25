-- Settings. They're all in one file, notedown.lua in Neovim's config folder, and their values
-- are the ones used:
--
--   return {
--     -- how notes open: "normal", "raw", "read" or "live"
--     mode = "live",
--     ...
--   }
--
-- :config opens it, and saving it applies it. Commands that change a setting for good, such as
-- :theme, change its line in the file. The first of these makes the file. Settings that aren't
-- in it, such as those new in an update, have their default until :config adds them.
--
-- SETTINGS below has them all. The file and the checks are made from it, and other modules
-- call get() each time they need one, so that a change applies right away.

local M = {}

-- Checks: each returns what the value has to be, or nil if it's fine.
local function one_of(...)
  local all = { ... }
  return function(value)
    if not vim.list_contains(all, value) then return table.concat(vim.tbl_map(vim.inspect, all), " or ") end
  end
end

local function number(least, most)
  return function(value)
    if type(value) ~= "number" or value < least or most and value > most then
      return most and ("a number from %d to %d"):format(least, most) or ("a number, %d or more"):format(least)
    end
  end
end

local yes_or_no = one_of(true, false)

local function text(value)
  if type(value) ~= "string" or value == "" then return "text in quotes" end
end

local function any_text(value)
  if type(value) ~= "string" then return "text in quotes, or in [[ ]] for several lines" end
end

local function width(value)
  local least = require("notedown.width").MIN
  if value ~= 0 and number(least)(value) then return ("0, or a number from %d"):format(least) end
end

local function commands(value)
  if type(value) ~= "table" then return "a table of commands by language" end
  for language, command in pairs(value) do
    if type(language) ~= "string" or type(command) ~= "table" or #command == 0 then
      return 'a table of commands by language, such as { python = { "uv", "run", "$FILE" } }'
    end
  end
end

local function sizes(value)
  local size = number(1, 4)
  if type(value) ~= "table" or #value ~= 2 or size(value[1]) or size(value[2]) then
    return "two numbers from 1 to 4, such as { 1.5, 1.25 }"
  end
end

local function colors(value)
  if type(value) ~= "table" then return 'a table of colors, such as { link = "#88aaff" }' end
  local problem = require("notedown.themes").check(value)
  return problem and ('a table of colors, such as { link = "#88aaff" } (%s)'):format(problem)
end

-- By section: each setting's name, default, check, and what it does.
M.SETTINGS = {
  { title = "Opening notes",
    { "mode", "normal", one_of("normal", "raw", "read", "live"), 'how notes open: "normal", "raw", "read" or "live"' },
    { "theme", "default", text, "one from :theme, which changes this too" },
    { "width", 0, width, "columns of text, centered, as with :setwidth. 0 fills the window" },
  },
  { title = "Looks",
    { "justify", true, yes_or_no, "straight right edges for paragraphs" },
    { "breadcrumb", true, yes_or_no, "the current headings, at the top of the window" },
    { "smooth_scroll", true, yes_or_no, "scroll smoothly in reading mode and the live preview" },
    { "heading_font", "auto", text, 'the font of large headings. "auto" is the terminal\'s' },
    { "heading_sizes", { 1.5, 1.25 }, sizes, "how large # and ## are, compared to the text" },
    { "title_size", 2.25, number(1, 6), "how large >> title is, compared to the text. Subtitles follow it" },
    { "colors", {}, colors, 'colors to change in the theme, such as { link = "#88aaff" }: see the guide' },
  },
  { title = "Writing",
    { "autoindent", false, yes_or_no, "indent what's in blocks on each save. :autoindent on changes this too" },
    { "diagnostics", true, yes_or_no, "underline mistakes, such as references to theorems that aren't there. ]d goes to the next" },
    { "bibliography", "references.bib", text, "the BibTeX file for citations such as @knuth, in the note's folder or above it" },
    { "live_side", "left", one_of("left", "right"), 'the side of the live preview: "left" or "right"' },
  },
  { title = "Formulas",
    { "latex", "", any_text, "your own LaTeX macros and packages, such as [[\\newcommand{\\R}{\\mathbb{R}}]]" },
  },
  { title = "Pictures",
    { "image_folder", "images", text, "where :paste and plots save pictures, from the note's folder" },
    { "tmux_passthrough", false, yes_or_no, "in tmux, turn on allow-passthrough for the pane, which images need" },
    { "image_width", 80, number(1, 100), "the widest a picture is if its tag has no size, in % of the text" },
  },
  { title = "Running code",
    { "run", {}, commands, 'your own commands, by language, such as python = { "uv", "run", "$FILE" }' },
    { "run_timeout", 60, number(1), "seconds until a program is stopped" },
    { "fold_output", 15, number(0), "outputs with more lines than this start folded" },
  },
  { title = "PDFs",
    { "export_folder", ".", text, "where :export saves, from the note's folder" },
  },
}

local by_name = {}
for _, section in ipairs(M.SETTINGS) do
  for _, setting in ipairs(section) do by_name[setting[1]] = { default = setting[2], check = setting[3] } end
end

-- What the file has, and what require("notedown").setup() was given, for those that the file
-- doesn't have.
M.values = {}
local given = {}

function M.file() return vim.fn.stdpath("config") .. "/notedown.lua" end

-- Before there was a file, two were global variables, and :theme and :autoindent remembered
-- theirs in files of their own. Those count until the setting is in the file.
local GLOBALS = { run = "notedown_run", heading_font = "notedown_font" }
local remembered = {}

local function old_file(name) return vim.fn.stdpath("state") .. "/notedown/" .. name end

local function read_old()
  for _, name in ipairs({ "theme", "autoindent" }) do
    local ok, lines = pcall(vim.fn.readfile, old_file(name))
    local value = ok and lines[1] or nil
    if name == "autoindent" and value then value = value == "on" end
    remembered[name] = value
  end
end

local function forget(name)
  if remembered[name] == nil then return end
  os.remove(old_file(name))
  remembered[name] = nil
end

function M.get(name)
  local setting = assert(by_name[name], name)
  local value = M.values[name]
  if value == nil then value = given[name] end
  if value == nil then value = remembered[name] end
  if value == nil and GLOBALS[name] then value = vim.g[GLOBALS[name]] end
  if value == nil then value = setting.default end
  return value
end

-- Reading the file ---------------------------------------------------------

-- The settings in the file's text, and a list of what's wrong with it. Those with a mistake
-- are left out. nil if none can be read.
function M.read(lua)
  local chunk, problem = loadstring(lua, "=notedown.lua")
  if not chunk then return nil, { problem } end
  local ok, result = pcall(chunk)
  if not ok then return nil, { tostring(result) } end
  if type(result) ~= "table" then return nil, { "it has to return a table: return { ... }" } end
  return M.check(result)
end

-- The settings of a table that are right, and what's wrong with the others.
function M.check(result)
  local values, problems = {}, {}
  for name, value in vim.spairs(result) do
    local setting = by_name[name]
    local wanted = setting and setting.check(value)
    if not setting then
      problems[#problems + 1] = ("there's no setting %s"):format(name)
    elseif wanted then
      problems[#problems + 1] = ("%s has to be %s, and is %s"):format(name, wanted, vim.inspect(value))
    else
      values[name] = value
    end
  end
  return values, problems
end

local function contents() return require("notedown.util").read_file(M.file()) end

local function warn(problems, where)
  if #problems == 0 then return end
  vim.schedule(function() vim.notify((where or "notedown.lua") .. ": " .. table.concat(problems, "\n"), vim.log.levels.WARN) end)
end

-- What's wrong with the file, for :checkhealth.
function M.problems()
  local lua = contents()
  return lua and select(2, M.read(lua)) or {}
end

-- What to do when a setting changes. The others are looked up when they're needed.
local function redraw() require("notedown.render").again() end
local function images() require("notedown.images").recolor() end
local APPLY = {
  theme = function() require("notedown.themes").apply() end,
  width = function() require("notedown.width").set(M.get("width")) end,
  justify = redraw,
  breadcrumb = function() require("notedown.breadcrumb").update_all() end,
  colors = function() require("notedown.themes").apply() end,
  heading_font = images,
  heading_sizes = images,
  title_size = images,
  image_width = images,
  latex = images,
  diagnostics = function() require("notedown.diagnostics").update_all() end,
  bibliography = redraw,
  live_side = function() require("notedown.live").place() end,
  run = redraw,
}

-- Changes settings with fn, and applies those that did.
local function applying(fn)
  local before = {}
  for name in pairs(APPLY) do before[name] = M.get(name) end
  fn()
  for name, apply in vim.spairs(APPLY) do
    if not vim.deep_equal(before[name], M.get(name)) then apply() end
  end
end

-- Reads the file again. If it can't be read, nothing changes.
local function reload()
  local values, problems = M.read(contents() or "return {}")
  warn(problems)
  if not values then return end
  applying(function()
    M.values = values
    for name in pairs(values) do forget(name) end
  end)
end

local started = false

-- Settings from the user's config, for require("notedown").setup().
function M.give(opts)
  local values, problems = M.check(opts)
  warn(problems, "notedown's setup()")
  if not started then
    given = values
  else
    applying(function() given = values end)
  end
end

-- Changing the file --------------------------------------------------------

-- The lines of a section's settings, as in the file. `value` gives each one's by name.
local function lines_of(section, value)
  local lines = {}
  for _, setting in ipairs(section) do
    lines[#lines + 1] = "-- " .. setting[4]
    vim.list_extend(lines, vim.split(("%s = %s,"):format(setting[1], vim.inspect(value(setting[1]))), "\n"))
  end
  return lines
end

local function all_lines(value)
  local lines = {}
  for i, section in ipairs(M.SETTINGS) do
    vim.list_extend(lines, { i > 1 and "" or nil, "-- " .. section.title:upper() })
    vim.list_extend(lines, lines_of(section, value))
  end
  return lines
end

local function indented(lines)
  return table.concat(vim.tbl_map(function(line) return line == "" and "\n" or "  " .. line .. "\n" end, lines))
end

-- A new file, with every setting as it is now.
function M.new()
  return "-- Settings for notedown. Saving applies them. F1 lists the defaults.\nreturn {\n" .. indented(all_lines(M.get)) .. "}\n"
end

-- The table that the file returns, as a syntax node, and the nodes of its values by name. nil
-- if it doesn't end in return { ... }.
local function parse(lua)
  local root = vim.treesitter.get_string_parser(lua, "lua"):parse()[1]:root()
  local statement = root:named_child(root:named_child_count() - 1)
  while statement and statement:type() == "comment" do statement = statement:prev_named_sibling() end
  local list = statement and statement:type() == "return_statement" and statement:named_child(0)
  local all = list and list:named_child(0)
  if not all or all:type() ~= "table_constructor" then return nil end
  local values = {}
  for field in all:iter_children() do
    local key = field:field("name")[1]
    if key then values[vim.treesitter.get_node_text(key, lua):gsub("[\"']", "")] = field:field("value")[1] end
  end
  return all, values
end

-- The text with lines added to the table: on the lines after the one with `field`, or at the
-- end if there's no field, or something else follows on its line.
local function add(lua, all, lines, field)
  local _, _, close = all:end_()
  local last = all:named_child(all:named_child_count() - 1)
  while last and last:type() == "comment" do last = last:prev_named_sibling() end
  local at = close - 1
  if field then
    local _, _, stop = field:end_()
    local _, line_end = lua:find("^[ \t]*[,;]?[ \t]*\n", stop + 1)
    if not line_end then _, line_end = lua:find("^[ \t]*[,;]?[ \t]*%-%-[^%[\n][^\n]*\n", stop + 1) end
    if line_end then last, at = field, line_end end
  end
  local head, tail = lua:sub(1, at), lua:sub(at + 1)
  -- It may have no comma after it.
  if last then
    local _, _, stop = last:end_()
    local after = last:next_sibling()
    if after:type() ~= "," and after:type() ~= ";" then head = head:sub(1, stop) .. "," .. head:sub(stop + 1) end
  end
  head = head:gsub("[ \t]+$", "")
  return head .. (head:sub(-1) == "\n" and "" or "\n") .. indented(lines) .. tail
end

-- The text with a setting changed or added, or nil if that can't be done: if the file doesn't
-- end in return { ... }, or the value is worked out by code.
function M.edit(lua, name, value)
  local all, values = parse(lua)
  if not all then return nil end
  local old = values[name]
  if not old then return add(lua, all, { ("%s = %s,"):format(name, vim.inspect(value)) }) end
  if not vim.list_contains({ "string", "number", "true", "false", "nil" }, old:type()) then return nil end
  local _, _, from = old:start()
  local _, _, to = old:end_()
  return lua:sub(1, from) .. vim.inspect(value) .. lua:sub(to + 1)
end

-- The text with the settings added that aren't in it: each after the others of its section, or
-- the whole section after the one before.
function M.complete(lua)
  local last -- the name of the setting to add them after
  for _, section in ipairs(M.SETTINGS) do
    local all, values = parse(lua)
    if not all then return lua end
    local missing, found = {}, nil
    for _, setting in ipairs(section) do
      local value = values[setting[1]]
      if not value then
        missing[#missing + 1] = setting
      elseif not found or select(3, value:start()) > select(3, values[found]:start()) then
        found = setting[1]
      end
    end
    last = found or last
    if #missing > 0 then
      local lines = found and {} or { last and "" or nil, "-- " .. section.title:upper() }
      lua = add(lua, all, vim.list_extend(lines, lines_of(missing, M.get)), last and values[last]:parent())
      last = missing[#missing][1]
    end
  end
  return lua
end

-- Writes the file. Returns why not if it can't.
local function write(new)
  local path = M.file()
  local buf = vim.fn.bufnr("^" .. vim.fn.fnameescape(path) .. "$")
  if buf ~= -1 and vim.bo[buf].modified then return "notedown.lua has unsaved changes" end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = io.open(path, "w")
  if not file then return "can't write " .. path end
  file:write(new)
  file:close()
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then vim.cmd.checktime(buf) end
  M.values = M.read(new)
  for name in pairs(M.values) do forget(name) end
end

-- Changes a setting for good. For commands, which apply it themselves.
function M.set(name, value)
  if M.values[name] == value then return end
  local new = M.edit(contents() or M.new(), name, value)
  local values = new and M.read(new)
  local problem = "its line in notedown.lua has to be changed by hand"
  if values and values[name] == value then problem = write(new) end
  M.values[name] = value
  if problem then
    require("notedown.util").warn(("%s = %s is only for now, since %s"):format(name, vim.inspect(value), problem))
  end
end

-- :config ------------------------------------------------------------------

-- The list of defaults.
function M.list() return all_lines(function(name) return by_name[name].default end) end

-- Shows it in a popup, which lines can be copied from.
local function show_list()
  local buf = require("notedown.help").popup(M.list(), " Defaults ", "notedown_settings")
  vim.treesitter.start(buf, "lua")
end

local function is_file(path)
  local real = vim.uv.fs_realpath(path)
  return path == M.file() or real ~= nil and real == vim.uv.fs_realpath(M.file())
end

-- Opens the file, with every setting in it.
function M.open()
  local lua = contents()
  local new = not lua and M.new() or M.read(lua) and M.complete(lua) or lua
  local problem = new ~= lua and write(new)
  if problem then require("notedown.util").warn("not all settings are in the file, since " .. problem) end
  vim.cmd("tab drop " .. vim.fn.fnameescape(M.file()))
end

-- Called first, since the others use the settings.
function M.setup()
  started = true
  read_old()
  local lua = contents()
  if lua then
    local values, problems = M.read(lua)
    M.values = values or {}
    warn(problems)
  end
  local group = vim.api.nvim_create_augroup("notedown.config", { clear = true })
  local function on(events, fn)
    vim.api.nvim_create_autocmd(events, { group = group, pattern = "notedown.lua", callback = function(event)
      if is_file(event.match) then fn(event.buf) end
    end })
  end
  on("BufWritePost", reload)
  on("BufReadPost", function(buf)
    vim.keymap.set("n", "<F1>", show_list, { buffer = buf, desc = "The defaults of notedown's settings" })
  end)
end

return M
