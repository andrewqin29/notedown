-- Themes set the colors of notes, and nothing else in Neovim. :theme lists them: j/k
-- previews, Enter keeps, Esc or q goes back. ":theme winter" picks one directly. The
-- choice is a setting (config.lua).
--
-- A theme is a file, lua/notedown/themes/<name>.lua, in this plugin, your config or
-- another plugin (see themes/README.md). "Default" uses the colorscheme. highlights.lua
-- turns a theme into highlight groups, in a namespace that's only set on notedown's
-- windows.

local highlights = require("notedown.highlights")

local M = {}

local DEFAULT = "default"

-- The order these are listed in. Any others follow, by name.
local ORDER = { "winter", "spring", "summer", "autumn", "paper", "sepia", "nord", "print" }

-- How long to wait (ms) before redrawing images in the new colors, so that scrolling
-- through the list doesn't redraw them for every theme.
local SETTLE = 200

local COLORS = { "bg", "fg", "title", "strong", "dim", "link", "note", "tip", "important", "warning", "caution",
  "highlight", "code", "selection" }

-- The current theme.
M.current = DEFAULT

-- What's wrong with a table of colors, or nil if it's fine.
local function bad_colors(theme)
  local function bad(value) return value ~= nil and not (type(value) == "string" and value:find("^#%x%x%x%x%x%x$")) end
  for _, name in ipairs(COLORS) do
    if bad(theme[name]) then return name .. ' isn\'t a color like "#1a2b3c"' end
  end
  for _, name in ipairs({ "headings", "syntax" }) do
    if theme[name] ~= nil and type(theme[name]) ~= "table" then return name .. " isn't a table" end
    for key, value in pairs(theme[name] or {}) do
      if bad(value) then return ('%s %s isn\'t a color like "#1a2b3c"'):format(name, key) end
    end
  end
end

-- Returns what's wrong with a theme, or nil if it's fine.
local function problem(theme)
  if type(theme) ~= "table" then return "it doesn't return a table" end
  for _, name in ipairs({ "bg", "fg" }) do
    if theme[name] == nil then return "it has no " .. name end
  end
  return bad_colors(theme)
end

-- The same for the setting `colors`, which can have any of a theme's.
function M.check(colors)
  for name in pairs(colors) do
    if name ~= "headings" and name ~= "syntax" and not vim.list_contains(COLORS, name) then
      return "there's no color " .. tostring(name)
    end
  end
  return bad_colors(colors)
end

-- All themes, as { id, name, theme }, with Default first. The files are read every
-- time, so you can edit a theme and try it right away. Broken ones are skipped with a
-- warning.
function M.list()
  local found = {}
  for _, path in ipairs(vim.api.nvim_get_runtime_file("lua/notedown/themes/*.lua", true)) do
    local id = vim.fn.fnamemodify(path, ":t:r")
    if not found[id] then
      local ok, theme = pcall(dofile, path)
      local wrong = not ok and tostring(theme) or problem(theme)
      if wrong then
        vim.notify(("notedown: can't use the theme %s: %s"):format(id, wrong), vim.log.levels.WARN)
      else
        found[id] = { id = id, name = theme.name or id, theme = theme }
      end
    end
  end
  local list = { { id = DEFAULT, name = "Default" } }
  for _, id in ipairs(ORDER) do
    list[#list + 1] = found[id]
    found[id] = nil
  end
  local rest = vim.tbl_values(found)
  table.sort(rest, function(a, b) return a.name < b.name end)
  return vim.list_extend(list, rest)
end

-- Windows -----------------------------------------------------------------

local function wants(win)
  if not highlights.differs() then return false end
  if vim.w[win].notedown_pad or vim.w[win].notedown_popup then return true end
  local buf = vim.api.nvim_win_get_buf(win)
  return require("notedown.window").is_note(buf)
end

-- The cursor is often white, which can't be seen on a light page, so there it gets the
-- text's color. Not on the command line, which keeps the colorscheme's colors. Other
-- plugins change 'guicursor' too, so only add and remove our own part.
local CURSOR = "a:NotedownCursor"
local function cursor()
  local light = vim.api.nvim_get_mode().mode:sub(1, 1) ~= "c"
    and wants(vim.api.nvim_get_current_win())
    and highlights.is_light(highlights.page())
  local parts = vim.split(vim.o.guicursor, ",", { trimempty = true })
  if light == vim.list_contains(parts, CURSOR) then return end
  parts = vim.tbl_filter(function(part) return part ~= CURSOR end, parts)
  if light then parts[#parts + 1] = CURSOR end
  vim.o.guicursor = table.concat(parts, ",")
end

-- Applies the theme to a window that should have it, and removes it from others.
function M.window(win)
  if not vim.api.nvim_win_is_valid(win) then return end
  local wanted, has = wants(win), vim.w[win].notedown_theme == true
  if wanted then
    vim.api.nvim_win_set_hl_ns(win, highlights.NS)
    vim.w[win].notedown_theme = true
  elseif has then
    vim.api.nvim_win_set_hl_ns(win, -1)
    -- Setting 'winhighlight' again makes Neovim use it instead of the namespace.
    vim.wo[win].winhighlight = vim.wo[win].winhighlight
    vim.w[win].notedown_theme = nil
  end
end

-- Uses the namespace of highlights.lua as it is now.
function M.windows()
  for _, win in ipairs(vim.api.nvim_list_wins()) do M.window(win) end
end

-- Applies the theme to one of notedown's popups.
function M.popup(win)
  vim.w[win].notedown_popup = true
  M.window(win)
  cursor()
end

-- Turning them on ----------------------------------------------------------

local settle

-- Switches to a theme from M.list(), without remembering it.
local function show(entry)
  M.current = entry.id
  highlights.use(entry.theme)
  M.windows()
  cursor()
  settle = settle or assert(vim.uv.new_timer())
  settle:start(SETTLE, 0, vim.schedule_wrap(function() require("notedown.images").recolor() end))
end

-- The theme with this file name or display name, or nil and a warning.
local function named(name)
  for _, entry in ipairs(M.list()) do
    if entry.id == name:lower() or entry.name:lower() == name:lower() then return entry end
  end
  vim.notify("notedown: no theme " .. name, vim.log.levels.WARN)
end

-- Switches to the theme and colors in the settings.
function M.apply()
  local entry = named(require("notedown.config").get("theme"))
  if entry then return show(entry) end
  for _, now in ipairs(M.list()) do
    if now.id == M.current then show(now) end
  end
end

local function keep() require("notedown.config").set("theme", M.current) end

-- Switches to a theme and changes the setting. False if there's no such theme.
function M.set(name)
  local entry = named(name)
  if not entry then return false end
  show(entry)
  keep()
  return true
end

-- The list ------------------------------------------------------------------

local ns = vim.api.nvim_create_namespace("notedown.themes")
local SAMPLE = "██"

-- Writes the list: each theme's name and a sample of its colors.
local function draw(buf, list, kept)
  local widest = 0
  for _, entry in ipairs(list) do widest = math.max(widest, vim.api.nvim_strwidth(entry.name)) end
  local lines = {}
  for i, entry in ipairs(list) do
    local space = (" "):rep(widest - vim.api.nvim_strwidth(entry.name))
    lines[i] = (entry.id == kept and " ● " or "   ") .. entry.name .. space .. "   " .. SAMPLE:rep(5) .. " "
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  for i, entry in ipairs(list) do
    local colors
    if entry.theme then
      local t = highlights.fill(entry.theme)
      colors = { t.bg, t.fg, t.headings[1], t.headings[2], t.link }
    else
      local function of(group, what) return highlights.colorscheme(group)[what] end
      colors = { of("Normal", "bg") or 0, of("Normal", "fg"), of("NotedownH1", "fg"), of("NotedownH2", "fg"),
        of("@markup.link.label.notedown_inline", "fg") }
    end
    local at = #lines[i] - 1 - 5 * #SAMPLE
    for k = 1, 5 do
      local group = ("NotedownSample_%d_%d"):format(i, k)
      vim.api.nvim_set_hl(0, group, { fg = colors[k] })
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, at + (k - 1) * #SAMPLE, { end_col = at + k * #SAMPLE, hl_group = group })
    end
  end
  return vim.api.nvim_strwidth(lines[1])
end

function M.open()
  local list, before = M.list(), nil
  for i, entry in ipairs(list) do
    if entry.id == M.current then before = i end
  end
  before = before or 1
  local buf = vim.api.nvim_create_buf(false, true)
  local width = draw(buf, list, list[before].id)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "notedown_themes"
  local footer = " Enter keeps · Esc goes back "
  width = math.min(math.max(width, vim.api.nvim_strwidth(footer)), vim.o.columns - 4)
  local height = math.max(1, math.min(#list, vim.o.lines - vim.o.cmdheight - 4))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2),
    col = math.floor((vim.o.columns - width - 2) / 2),
    width = math.max(1, width),
    height = height,
    border = "rounded",
    title = " Themes ",
    title_pos = "center",
    footer = footer,
    footer_pos = "center",
    style = "minimal",
  })
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.api.nvim_win_set_cursor(win, { before, 0 })
  M.popup(win)

  local done = false
  local function close(kept)
    if done then return end
    done = true
    if kept then keep() elseif M.current ~= list[before].id then show(list[before]) end
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  local function look()
    local entry = list[vim.api.nvim_win_get_cursor(win)[1]]
    if not done and entry.id ~= M.current then show(entry) end
  end
  vim.api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = look })
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = function() close(false) end })
  local opts = { buffer = buf, nowait = true }
  vim.keymap.set("n", "<CR>", function()
    look()
    close(true)
  end, opts)
  for _, key in ipairs({ "q", "<Esc>" }) do vim.keymap.set("n", key, function() close(false) end, opts) end
end

function M.setup()
  -- The default needs no reading of files.
  if require("notedown.config").get("theme") ~= DEFAULT or next(require("notedown.config").get("colors")) then M.apply() end
  local group = vim.api.nvim_create_augroup("notedown.themes", { clear = true })
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType", "WinNew", "WinEnter" }, {
    group = group,
    callback = function()
      M.window(vim.api.nvim_get_current_win())
      -- Scheduled, because these events can fire for a window the cursor isn't in.
      vim.schedule(cursor)
    end,
  })
  -- highlights.lua has set the new colors by then.
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = M.windows })
  vim.api.nvim_create_autocmd("CmdlineEnter", { group = group, callback = function() cursor() end })
  vim.api.nvim_create_autocmd("CmdlineLeave", { group = group, callback = function() vim.schedule(cursor) end })
  for _, name in ipairs({ "Theme", "Themes" }) do
    vim.api.nvim_create_user_command(name, function(opts)
      if opts.args == "" then M.open() else M.set(opts.args) end
    end, {
      nargs = "?",
      desc = "Pick a theme for notes",
      complete = function(start)
        local names = vim.tbl_map(function(entry) return entry.id end, M.list())
        return vim.tbl_filter(function(id) return vim.startswith(id, start:lower()) end, names)
      end,
    })
  end
end

return M
