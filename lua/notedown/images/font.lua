-- Finds the font to draw headings and titles in: the terminal's own, so that they match
-- the text. Or the one in the setting heading_font.
--
-- Ghostty tells us its font, and for kitty we read its config file. If that doesn't
-- work, as over ssh, or if the font isn't installed, we use JetBrains Mono or else the
-- system's monospace font.

local M = {}

-- The output of a program, or "" if it fails or isn't installed.
local function output(command)
  local ok, result = pcall(function() return vim.system(command, { text = true, timeout = 2000 }):wait() end)
  return ok and result.code == 0 and result.stdout or ""
end

local function ghostty()
  local dir = vim.env.GHOSTTY_BIN_DIR
  local config = output({ dir and dir .. "/ghostty" or "ghostty", "+show-config" })
  return ("\n" .. config):match("\nfont%-family = \"?([^\n\"]+)")
end

local function kitty()
  local dir = vim.env.KITTY_CONFIG_DIRECTORY or (vim.env.XDG_CONFIG_HOME or vim.fs.normalize("~/.config")) .. "/kitty"
  local ok, lines = pcall(vim.fn.readfile, dir .. "/kitty.conf")
  local name
  for _, line in ipairs(ok and lines or {}) do
    name = line:match("^%s*font_family%s+(.-)%s*$") or name
  end
  if not name or name == "auto" then return nil end
  -- Newer versions also allow font_family family="Fira Code" and other settings.
  return name:match('family="([^"]+)"') or name:match("family=(%S+)") or not name:find("=", 1, true) and name or nil
end

local function terminal()
  local name = ((vim.env.TERM_PROGRAM or "") .. (vim.env.TERM or "")):lower()
  if vim.env.GHOSTTY_BIN_DIR or name:find("ghostty", 1, true) then return ghostty() end
  if vim.env.KITTY_WINDOW_ID or name:find("kitty", 1, true) then return kitty() end
end

-- The font with this name: { family, bold, regular }, the last two being paths. nil if
-- it isn't installed. fontconfig would give another font then, so check its name.
local function find(name)
  local files, family = {}, nil
  for _, style in ipairs({ "bold", "regular" }) do
    local pattern = name:gsub("[\\:,-]", "\\%0") .. ":" .. style .. ":scalable=true"
    local names, file = output({ "fc-match", "-f", "%{family}\n%{file}", pattern }):match("^(.-)\n(.+)$")
    if not names then return nil end
    local all = vim.split(names, ",", { plain = true })
    if name ~= "monospace" and not vim.list_contains(vim.tbl_map(string.lower, all), name:lower()) then return nil end
    files[style], family = file, all[1]
  end
  return { family = family, bold = files.bold, regular = files.regular }
end

local found, found_for

-- The font to use, as from find(), or nil without fontconfig.
function M.get()
  local own = require("notedown.config").get("heading_font")
  if own == "auto" then own = nil end
  if found == nil or found_for ~= own then
    found, found_for = false, own
    for _, name in ipairs({ own or terminal() or "", "JetBrainsMono Nerd Font", "JetBrains Mono", "monospace" }) do
      found = found or name ~= "" and find(name) or false
    end
  end
  return found or nil
end

return M
