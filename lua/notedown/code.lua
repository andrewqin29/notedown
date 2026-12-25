-- The languages that >> blocks can have, and the colors of their code.

local memo = require("notedown.memo")

local M = {}

-- Names for languages, in addition to Neovim's filetypes and file extensions such as
-- "js". Includes some languages that Neovim may not be able to highlight.
local LANGUAGES = {
  ["c++"] = "cpp", ["c#"] = "cs", csharp = "cs", ["f#"] = "fsharp",
  asm = "asm", assembly = "asm",
  bash = "sh", shell = "sh", console = "sh",
  docker = "dockerfile", makefile = "make",
  golang = "go",
  ml = "ocaml",
  ["objective-c"] = "objc",
  pl = "perl",
  powershell = "ps1",
  octave = "matlab",
  agda = "agda", coq = "coq", rocq = "coq", elixir = "elixir", ex = "elixir", lean = "lean", llvm = "llvm",
  nim = "nim", wgsl = "wgsl",
  text = "text", txt = "text", plain = "text",
}

-- The tree-sitter parser for a filetype, if it's installed and has highlights. Without
-- one, we use the syntax file that Neovim has for most languages.
local function parser_for(filetype)
  local lang = vim.treesitter.language.get_lang(filetype) or filetype
  local ok, added = pcall(vim.treesitter.language.add, lang)
  if not ok or not added then return nil end
  local found, query = pcall(vim.treesitter.query.get, lang, "highlights")
  return found and query and lang or nil
end

local function has_syntax(filetype)
  return filetype:find("^[%w_-]+$") ~= nil and #vim.api.nvim_get_runtime_file("syntax/" .. filetype .. ".vim", false) > 0
end

-- The kind of a code block, from its tag: { code = filetype, parser = its name or nil,
-- name = tag }, or false if it isn't a language.
function M.kind(tag)
  for _, filetype in ipairs({ LANGUAGES[tag] or tag, vim.filetype.match({ filename = "file." .. tag }) }) do
    local parser = parser_for(filetype)
    if parser or LANGUAGES[tag] or has_syntax(filetype) then
      return { code = filetype, parser = parser, name = tag }
    end
  end
  return false
end

-- Highlights code with a tree-sitter parser. Returns the group for each byte, by row
-- (from 1) and byte (from 0). Later captures are more specific, so they win.
local function parsed(lang, text, code)
  local groups = {}
  for row = 1, #code do groups[row] = {} end
  local query = vim.treesitter.query.get(lang, "highlights")
  local tree = vim.treesitter.get_string_parser(text, lang):parse()[1]
  for id, node in query:iter_captures(tree:root(), text) do
    local name = query.captures[id]
    if not name:find("^_") and name ~= "spell" and name ~= "nospell" and name ~= "conceal" then
      local group = "@" .. name .. "." .. lang
      local start_row, start_col, end_row, end_col = node:range()
      for row = start_row, math.min(end_row, #code - 1) do
        local from = row == start_row and start_col or 0
        local to = row == end_row and end_col or #code[row + 1]
        for col = from, to - 1 do groups[row + 1][col] = group end
      end
    end
  end
  return groups
end

-- Highlights code with a syntax file, in a hidden buffer for each filetype.
local syntax_buffers = {}

local function by_syntax(filetype, code)
  local buf = syntax_buffers[filetype]
  local new = not buf or not vim.api.nvim_buf_is_valid(buf)
  if new then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].synmaxcol = 0
    syntax_buffers[filetype] = buf
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, code)
  local groups = {}
  vim.api.nvim_buf_call(buf, function()
    if new then
      vim.cmd("silent! runtime! syntax/" .. filetype .. ".vim")
      vim.cmd("silent! syntax sync fromstart")
    end
    local names = {}
    for row, line in ipairs(code) do
      groups[row] = {}
      for col = 1, #line do
        local id = vim.fn.synID(row, col, 1)
        if id ~= 0 then
          names[id] = names[id] or vim.fn.synIDattr(vim.fn.synIDtrans(id), "name")
          groups[row][col - 1] = names[id]
        end
      end
    end
  end)
  return groups
end

-- Highlights code and caches the result: a list of { row, from, to, group }, from 0.
-- The key is the parser (or ""), the filetype and the code, separated by newlines.
local highlighted = memo(function(key)
  local lang, filetype, text = key:match("^(.-)\n(.-)\n(.*)$")
  local code = vim.split(text, "\n", { plain = true })
  if lang == "" and not has_syntax(filetype) then return {} end
  local ok, groups
  if lang ~= "" then
    ok, groups = pcall(parsed, lang, text, code)
  else
    ok, groups = pcall(by_syntax, filetype, code)
  end
  if not ok then return {} end

  local out = {}
  for row, line in ipairs(code) do
    local start = 0
    for col = 1, #line do
      if col == #line or groups[row][col] ~= groups[row][start] then
        local group = groups[row][start]
        if group then out[#out + 1] = { row - 1, start, col, group } end
        start = col
      end
    end
  end
  return out
end)

-- The highlights for the lines of a code block, in the same form.
function M.highlights(kind, code)
  return highlighted((kind.parser or "") .. "\n" .. kind.code .. "\n" .. table.concat(code, "\n"))
end

return M
