-- :paste saves the picture on the clipboard and adds it to the note, as an >> image block
-- below the cursor's line. It goes in the setting image_folder, images/ next to the note, named after the
-- note and numbered, or as typed: `:paste cosets` makes images/cosets.png.

local M = {}

local WAIT = 5000 -- ms

-- The kinds of picture we take, best first, and their file extensions.
local TYPES = { { "image/png", "png" }, { "image/jpeg", "jpg" }, { "image/webp", "webp" }, { "image/gif", "gif" } }

local function run(command)
  local ok, done = pcall(function() return vim.system(command):wait(WAIT) end)
  return ok and done.code == 0 and done.stdout or nil
end

-- For Linux: the commands that list the clipboard's types, and that print it as one.
local function commands()
  if vim.env.WAYLAND_DISPLAY and vim.fn.executable("wl-paste") == 1 then
    return { "wl-paste", "--list-types" }, function(type) return { "wl-paste", "--no-newline", "--type", type } end
  elseif vim.env.DISPLAY and vim.fn.executable("xclip") == 1 then
    local function get(type) return { "xclip", "-selection", "clipboard", "-o", "-t", type } end
    return get("TARGETS"), get
  end
end

-- Whether the clipboard can be read here, for :checkhealth.
function M.supported() return vim.fn.has("mac") == 1 or commands() ~= nil end

-- The clipboard's picture and its file extension, or nil and the reason why not.
function M.clipboard()
  if vim.fn.has("mac") == 1 then
    -- Prints «data PNGf89504E47...».
    local hex = (run({ "osascript", "-e", "the clipboard as «class PNGf»" }) or ""):match("PNGf(%x+)")
    if hex then return vim.text.hexdecode(hex), "png" end
    return nil, "there's no picture on the clipboard"
  end
  local list, get = commands()
  if not list then return nil, "needs wl-clipboard, or xclip on X11" end
  local offered = vim.split(run(list) or "", "\n")
  for _, type in ipairs(TYPES) do
    local data = vim.list_contains(offered, type[1]) and run(get(type[1]))
    if data and data ~= "" then return data, type[2] end
  end
  return nil, "there's no picture on the clipboard"
end

-- Where a path in the note is.
local function at(folder, path) return path:find("^[/~]") and vim.fs.normalize(path) or folder .. "/" .. path end
M.at = at

-- The first path of the form images/note-1.png that isn't taken.
local function numbered(folder, images, note, extension)
  local n = 0
  local path
  repeat
    n = n + 1
    path = ("%s/%s-%d.%s"):format(images, note, n, extension)
  until not vim.uv.fs_stat(at(folder, path))
  return path
end

-- The row after which the block can go: the cursor's, or the end of the code, table or
-- other block it's in. And how far to indent it, to stay in the cursor's list item.
local function place(buf, row)
  local scan = require("notedown.blocks").scan(buf)
  local _, in_table = require("notedown.tables").find(scan)
  local indent
  for _, block in ipairs(scan.blocks) do
    if not block.kind.bg and not block.within and row >= block.first and row <= block.last then
      row, indent = block.last, scan.pad[block.first] + block.indent
    end
  end
  while (scan.fenced[row] or in_table[row]) and (scan.fenced[row + 1] or in_table[row + 1]) do row = row + 1 end
  local line = scan.raw[row + 1]
  local item = require("notedown.lists").parse(line)
  return row, indent or item and item.content or #line:match("^ *"), not line:find("%S")
end

-- Adds the block, and puts the cursor at the end of its tag, where a caption can go.
local function insert(buf, path)
  local row, indent, blank = place(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
  local lines = vim.tbl_map(function(line) return (" "):rep(indent) .. line end, { ">> image", require("notedown.autoindent").step() .. path, "<<" })
  vim.api.nvim_buf_set_lines(buf, blank and row or row + 1, row + 1, false, lines)
  vim.api.nvim_win_set_cursor(0, { row + (blank and 1 or 2), #lines[1] - 1 })
end

function M.paste(name)
  local buf = vim.api.nvim_get_current_buf()
  local function problem(why) vim.notify("notedown: " .. why, vim.log.levels.WARN) end
  if vim.bo[buf].filetype ~= "notedown" then return problem(":paste works in notes") end
  if not vim.bo[buf].modifiable then return problem("the note can't be edited in reading mode") end
  local note = vim.api.nvim_buf_get_name(buf)
  if note == "" then return problem("save the note first, since the picture goes next to it") end

  local data, extension = M.clipboard()
  if not data then return problem(extension) end
  local folder = vim.fs.dirname(note)
  name = vim.trim(name or ""):gsub("%.%a+$", "")
  local images = require("notedown.config").get("image_folder"):gsub("(.)/+$", "%1")
  local path = name ~= "" and ("%s/%s.%s"):format(images, name, extension)
    or numbered(folder, images, vim.fn.fnamemodify(note, ":t:r"), extension)
  local full = at(folder, path)
  if vim.uv.fs_stat(full) then return problem(path .. " exists already") end
  local ok, why = pcall(function()
    vim.fn.mkdir(vim.fs.dirname(full), "p")
    local file = assert(io.open(full, "wb"))
    assert(file:write(data))
    assert(file:close())
  end)
  if not ok then return problem("couldn't save the picture: " .. tostring(why)) end
  insert(buf, path)
end

return M
