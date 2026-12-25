-- The popup for :export. It asks where to save the PDF and in which colors, and
-- export.lua makes it. A path that ends in .md or .qmd is saved as Markdown instead
-- (export_markdown.lua).
--
--   ╭─ Export to PDF ────────────────────────────────────────────╮
--   │  Save as   ~/notes/algebra.pdf                             │
--   │            algebra-old/                                    │
--   │                                                            │
--   │  Colors    ● Print (black on white)   ○ Winter (current)   │
--   ╰─ Tab completes · ↑↓ colors · Enter saves · Esc closes ─────╯
--
-- The path is the only line in the buffer, which is always in insert mode. Everything
-- else, including the .pdf, is virtual text, so it can't be edited. Paths are relative
-- to the note's folder, unless they start with / or ~.

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.export")

local LABEL, INDENT = "  Save as   ", (" "):rep(12)
local WIDTH, SHOWN = 64, 6 -- the smallest width, and how many matches to show

local function warn(text) vim.notify("notedown: " .. text, vim.log.levels.WARN) end

-- The last choice, "print" or "theme".
local function file() return vim.fn.stdpath("state") .. "/notedown/export" end

local function last_choice()
  local ok, lines = pcall(vim.fn.readfile, file())
  return ok and lines[1] or "print"
end

local function keep(choice)
  vim.fn.mkdir(vim.fs.dirname(file()), "p")
  pcall(vim.fn.writefile, { choice }, file())
end

-- The colors to choose from: { id, name, theme }. `theme` is nil for the current one.
local function choices()
  local themes = require("notedown.themes")
  local print, current
  for _, entry in ipairs(themes.list()) do
    if entry.id == "print" then print = { id = "print", name = entry.name .. " (black on white)", theme = entry.theme } end
    if entry.id == themes.current then current = { id = "theme", name = entry.name .. " (current)" } end
  end
  if themes.current == "print" then return { print } end
  return { print, current }
end

-- The full path for what was typed, relative to `folder`.
local function full(path, folder)
  if not path:find("^[/~]") then path = folder .. "/" .. path end
  return vim.fs.normalize(path)
end

-- Folders and PDFs that complete the path: { text, the path with it; name }.
function M.matches(path, folder)
  local dir, start = path:match("^(.*/)([^/]*)$")
  if not dir then
    if path:sub(1, 1) == "~" then return {} end
    dir, start = "", path
  end
  local folders, pdfs = {}, {}
  local where = full(dir, folder)
  for name, type in vim.fs.dir(where) do
    if vim.startswith(name:lower(), start:lower()) and (name:sub(1, 1) ~= "." or start:sub(1, 1) == ".") then
      if type == "link" then
        local stat = vim.uv.fs_stat(where .. "/" .. name)
        type = stat and stat.type
      end
      if type == "directory" then
        folders[#folders + 1] = { text = dir .. name .. "/", name = name .. "/" }
      elseif name:lower():find("%.pdf$") and dir .. name:sub(1, -5) ~= path then
        pdfs[#pdfs + 1] = { text = dir .. name:sub(1, -5), name = name }
      end
    end
  end
  local function by_name(a, b) return a.name:lower() < b.name:lower() end
  table.sort(folders, by_name)
  table.sort(pdfs, by_name)
  return vim.list_extend(folders, pdfs)
end

-- The longest start that all matches share, spelled as in the first one.
local function common(list)
  local first = vim.fn.split(list[1].text, [[\zs]])
  local count = #first
  for _, match in ipairs(list) do
    local chars = vim.fn.split(match.text, [[\zs]])
    for i = 1, count do
      if not chars[i] or chars[i]:lower() ~= first[i]:lower() then
        count = i - 1
        break
      end
    end
  end
  return table.concat(first, "", 1, count)
end

function M.open()
  local note = vim.api.nvim_get_current_buf()
  if vim.bo[note].filetype ~= "notedown" then return warn("only notes can be exported") end
  local export = require("notedown.export")

  local name = vim.api.nvim_buf_get_name(note)
  local folder = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  local where = require("notedown.config").get("export_folder")
  if where == "." then where = folder end
  local start = vim.fn.fnamemodify(where .. "/" .. (name ~= "" and vim.fs.basename(name):gsub("%.nd$", "") or "note"), ":~")

  local colors, chosen = choices(), 1
  for i, choice in ipairs(colors) do
    if choice.id == last_choice() then chosen = i end
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "notedown_export"
  -- Turn off completion and bracket plugins.
  vim.b[buf].completion, vim.b[buf].minipairs_disable, vim.b[buf].autopairs_disable = false, true, true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { start })

  -- message: shown below the path instead of the matches. asked: the path it asks
  -- about. turn: the matches that Tab goes through, and the current one.
  local message, asked, turn
  local win

  local function text() return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or "" end
  local function as_markdown() return text():find("%.q?md%s*$") ~= nil end

  -- The window's position and size for a number of lines.
  local function shape(lines)
    local width = math.max(WIDTH, vim.api.nvim_strwidth(LABEL .. text() .. ".pdf") + 3)
    width = math.max(1, math.min(width, vim.o.columns - 4))
    local tallest = SHOWN + 5
    return {
      relative = "editor",
      -- Keep its top in place when the number of matches changes.
      row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - tallest - 2) / 2)),
      col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
      width = width,
      height = math.max(1, math.min(lines, vim.o.lines - vim.o.cmdheight - 3)),
    }
  end

  local function draw()
    local lines = {}
    if message then
      lines[1] = { { INDENT }, { message, "NotedownError" } }
    else
      local list = turn and turn.list or M.matches(text(), folder)
      -- Show the matches around the current one.
      local from = math.max(1, math.min((turn and turn.at or 1) - SHOWN + 2, #list - SHOWN + 1))
      for i = from, math.min(#list, from + SHOWN - 1) do
        lines[#lines + 1] = { { INDENT }, { list[i].name, turn and turn.at == i and "NotedownHelpKey" or "NotedownFold" } }
      end
      local more = #list - math.min(#list, from + SHOWN - 1)
      if more > 0 then lines[#lines] = { { INDENT }, { ("… %d more"):format(more + 1), "NotedownFold" } } end
    end
    local markdown = as_markdown()
    local row = { { "  Colors    " }, markdown and { "none in Markdown", "NotedownFold" } or nil }
    for i, choice in ipairs(markdown and {} or colors) do
      row[#row + 1] = { (i == chosen and "● " or "○ ") .. choice.name .. "   ", i ~= chosen and "NotedownFold" or nil }
    end
    vim.list_extend(lines, { { { "" } }, row, { { "" } } })
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_text = { { LABEL } }, virt_text_pos = "inline", right_gravity = false })
    vim.api.nvim_buf_set_extmark(buf, ns, 0, #text(), { virt_text = { { markdown and "" or ".pdf", "NotedownFold" } }, virt_text_pos = "inline",
      virt_lines = lines })
    if win then
      local place = shape(#lines + 1)
      vim.api.nvim_win_set_config(win, place)
      -- It may have scrolled while it was narrower.
      if vim.api.nvim_strwidth(LABEL .. text() .. ".pdf") < place.width then
        vim.api.nvim_win_call(win, function() vim.fn.winrestview({ leftcol = 0 }) end)
      end
    end
    return #lines + 1
  end

  local height = draw()
  win = vim.api.nvim_open_win(buf, true, vim.tbl_extend("error", shape(height), {
    border = "rounded",
    title = " Export to PDF, .md or .qmd ",
    title_pos = "center",
    footer = " Tab completes · ↑↓ colors · Enter saves · Esc closes ",
    footer_pos = "center",
    style = "minimal",
  }))
  vim.wo[win].wrap = false
  vim.wo[win].sidescrolloff = 0
  require("notedown.themes").popup(win)
  vim.cmd("startinsert!")

  local function close()
    if not win then return end
    local closing = win
    win = nil
    vim.cmd("stopinsert")
    if vim.api.nvim_win_is_valid(closing) then vim.api.nvim_win_close(closing, true) end
  end

  local function put(path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { path })
    vim.api.nvim_win_set_cursor(win, { 1, #path })
  end

  local seen = start -- the text when it was last drawn
  local function changed()
    if not win then return end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    -- Keep it to one line, since a paste can add more, and remove a typed .pdf.
    local path = table.concat(lines)
    local bare = path:gsub("%.[pP][dD][fF]$", "")
    if #lines > 1 or bare ~= path then
      local at = vim.api.nvim_win_get_cursor(win)[2]
      put(bare)
      if #lines == 1 then vim.api.nvim_win_set_cursor(win, { 1, math.min(at, #bare) }) end
    end
    if bare == seen then return end
    seen, message, asked, turn = bare, nil, nil, nil
    draw()
  end

  local function complete(step)
    changed()
    message, asked = nil, nil
    if not turn then
      local list = M.matches(text(), folder)
      if #list == 0 then return draw() end
      local shared = common(list)
      if #list == 1 or #shared > #text() then
        put(#list == 1 and list[1].text or shared)
        seen = text()
        return draw()
      end
      turn = { list = list, at = step > 0 and 0 or 1 }
    end
    turn.at = (turn.at - 1 + step) % #turn.list + 1
    put(turn.list[turn.at].text)
    seen = text()
    draw()
  end

  local function pick(step)
    chosen = (chosen - 1 + step) % #colors + 1
    draw()
  end

  local function save()
    changed() -- Neovim doesn't always report this change
    local typed = vim.trim(text())
    if typed == "" or typed:find("/$") or typed == "~" then
      message = "Type a name for it"
      return draw()
    end
    local markdown = as_markdown()
    local missing = not markdown and export.missing()
    if missing then
      message = "A PDF " .. missing
      return draw()
    end
    local path = full(typed, folder) .. (markdown and "" or ".pdf")
    local short = vim.fn.fnamemodify(path, ":~")
    local dir = vim.fs.dirname(path)
    local there, stat = vim.uv.fs_stat(path), vim.uv.fs_stat(dir)
    if there and there.type == "directory" then
      message = "That's a folder"
      return draw()
    end
    if stat and stat.type ~= "directory" then
      message = vim.fn.fnamemodify(dir, ":~") .. " isn't a folder"
      return draw()
    end
    if (there or not stat) and asked ~= path then
      asked = path
      message = there and "It's there already: Enter again replaces it" or "There's no such folder: Enter again makes it"
      return draw()
    end
    if not stat and not pcall(vim.fn.mkdir, dir, "p") then
      message = "Can't make that folder"
      return draw()
    end
    local choice = colors[chosen]
    if #colors > 1 and not markdown then keep(choice.id) end
    close()
    vim.notify("notedown: saving " .. short .. " …")
    local function done(problem, wrong)
      if problem then return vim.notify("notedown: " .. problem, vim.log.levels.ERROR) end
      if wrong > 0 then
        return warn(("saved %s; %s couldn't be shown, and %s as typed"):format(short, wrong == 1 and "1 thing" or wrong .. " things",
          wrong == 1 and "is" or "are"))
      end
      vim.notify("notedown: saved " .. short)
    end
    if markdown then return require("notedown.export_markdown").save(note, path, done) end
    export.save(note, path, choice.theme, done)
  end

  local function map(keys, fn)
    for _, key in ipairs(keys) do
      vim.keymap.set({ "i", "n" }, key, fn, { buffer = buf, nowait = true })
    end
  end
  map({ "<CR>" }, save)
  map({ "<Esc>", "<C-c>" }, close)
  -- Neovim's own keys stop where insert mode started.
  map({ "<C-u>" }, function()
    local rest = text():sub(vim.api.nvim_win_get_cursor(win)[2] + 1)
    put(rest)
    vim.api.nvim_win_set_cursor(win, { 1, 0 })
    changed()
  end)
  map({ "<Tab>" }, function() complete(1) end)
  map({ "<S-Tab>" }, function() complete(-1) end)
  map({ "<Down>", "<C-n>" }, function() pick(1) end)
  map({ "<Up>", "<C-p>" }, function() pick(-1) end)
  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged", "TextChangedP" }, { buffer = buf, callback = changed })
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
end

return M
