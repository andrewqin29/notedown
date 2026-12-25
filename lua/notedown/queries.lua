-- Defines the language notes are parsed as. "notedown" is Neovim's markdown parser
-- under another name, with its own queries, so markdown files aren't affected.
-- "notedown_inline" is the same for markdown_inline.
--
-- The queries start as Neovim's (or nvim-treesitter's, if installed). Then we remove
-- the rules for markdown syntax that notes write differently, which shows as plain
-- text:
--
--   In markdown               In notes
--   ```lang, indented code    >> python
--   Title over === or ---     # Title, ## Title
--   **bold**                  *bold* (and _italic_, __underline__)
--   [ ] and [X]               [-] and [x]
--   ~~strike~~                --strike--
--   [x], [x][], [x][y]        plain text, since math like [G : H] isn't a link
--
-- The parser also reads the contents of >> code blocks as markdown, so every rule is
-- limited to outside them. Otherwise "# a comment" would become a heading.
--
-- If Neovim's query changes and a rule to remove isn't found, that query is used
-- unchanged.

local M = {}

-- The query with the removals taken out, or nil if any of them isn't found.
local function without(lang, name, removals)
  local files = vim.treesitter.query.get_files(lang, name)
  if #files == 0 then return nil end
  local query = table.concat(vim.fn.readfile(files[1]), "\n")
  for _, pattern in ipairs(removals) do
    local new, count = query:gsub(pattern, "")
    if count == 0 then return nil end
    query = new
  end
  return query
end

-- Limits each pattern in the query to text outside >> code blocks, by adding a
-- predicate on its first capture.
local function outside_code(query)
  local root = vim.treesitter.get_string_parser(query, "query"):parse()[1]:root()
  local capture = vim.treesitter.query.parse("query", "(capture) @capture")
  local out = {}
  for pattern in root:iter_children() do
    local text = vim.treesitter.get_node_text(pattern, query)
    local _, first = capture:iter_captures(pattern, query)()
    if first then
      text = ("(%s (#notedown-outside-code? %s))"):format(text, vim.treesitter.get_node_text(first, query))
    end
    out[#out + 1] = text
  end
  return table.concat(out, "\n")
end

-- Takes out the rules that inject a language without a parser, such as HTML. They'd have no
-- effect, but Neovim would go through the whole note for them each time it draws.
local function installed(query)
  if not query then return nil end
  local out = {}
  for pattern in vim.treesitter.get_string_parser(query, "query"):parse()[1]:root():iter_children() do
    local text = vim.treesitter.get_node_text(pattern, query)
    local lang = text:match('injection%.language%s+"([%w_]+)"')
    local ok, added = pcall(vim.treesitter.language.add, lang or "notedown")
    if ok and added then out[#out + 1] = text end
  end
  return table.concat(out, "\n")
end

local function set(lang, name, query)
  if query then vim.treesitter.query.set(lang, name, query) end
end

local EMPHASIS = [[
; *x* bold, _x_ italic, by the mark the text starts with.
((emphasis) @markup.strong (#lua-match? @markup.strong "^%*"))
((emphasis) @markup.italic (#lua-match? @markup.italic "^_"))

; __x__ underlined.
((strong_emphasis) @markup.underline (#lua-match? @markup.underline "^__"))

; Hide the marks of those, but not of **x**.
(emphasis (emphasis_delimiter) @conceal (#set! conceal ""))
(strong_emphasis (emphasis_delimiter) @conceal (#eq? @conceal "_") (#set! conceal ""))
((code_span_delimiter) @conceal (#set! conceal ""))

; Link text, of [text](url) links only (not [x] and the like).
(inline_link [(link_text) (link_title)] @markup.link.label)
]]

-- Registers the parser `from` under the name `to`. False if it isn't installed.
local function copy(from, to)
  local file = vim.api.nvim_get_runtime_file("parser/" .. from .. ".*", false)[1]
  return file ~= nil and (pcall(vim.treesitter.language.add, to, { path = file, symbol_name = from }))
end

function M.setup()
  if not (copy("markdown", "notedown") and copy("markdown_inline", "notedown_inline")) then return end
  vim.treesitter.query.add_predicate("notedown-outside-code?", function(match, _, source, predicate)
    local node = (match[predicate[2]] or {})[1]
    return not node or type(source) ~= "number" or not require("notedown.blocks").is_code(source, (node:range()))
  end, { force = true })

  local highlights = without("markdown", "highlights", {
    -- Setext headings.
    "%(setext_heading%s*%(paragraph%) @markup%.heading%.1%s*%(setext_h1_underline%) @markup%.heading%.1%)",
    "%(setext_heading%s*%(paragraph%) @markup%.heading%.2%s*%(setext_h2_underline%) @markup%.heading%.2%)",
    -- Task list markers ([ ], [x]). markdown.lua draws ours, [x] and [-].
    "%(task_list_marker_unchecked%) @markup%.list%.unchecked%s*\n",
    "%(task_list_marker_checked%) @markup%.list%.checked%s*\n",
    -- Code blocks: their color, and the rules that hide the fence lines.
    "%(indented_code_block%) @markup%.raw%.block",
    "%(%(fenced_code_block%) @markup%.raw%.block%s*%(#set! priority 90%)%)",
    "%(fenced_code_block%s*%(fenced_code_block_delimiter%) @markup%.raw%.block%s*%(#set! conceal \"\"%)%s*%(#set! conceal_lines \"\"%)%)",
    "%(fenced_code_block%s*%(info_string%s*%(language%) @label%s*%(#set! conceal \"\"%)%s*%(#set! conceal_lines \"\"%)%)%)",
  })
  set("notedown", "highlights", outside_code(highlights or without("markdown", "highlights", {})))
  local injected = without("markdown", "injections", {
    -- Highlighting fenced code as its language.
    "%(fenced_code_block%s*%(info_string%s*%(language%) @injection%.language%)%s*%(code_fence_content%) @injection%.content%)",
  }) or without("markdown", "injections", {})
  set("notedown", "injections", installed(injected and injected:gsub('"markdown_inline"', '"notedown_inline"')))
  for _, name in ipairs({ "folds", "indents" }) do set("notedown", name, without("markdown", name, {})) end
  -- Emphasis and links. The rule that hides emphasis marks also hides the backticks of
  -- `code`; EMPHASIS adds that part back.
  local inline = without("markdown_inline", "highlights", {
    "%(emphasis%) @markup%.italic%s*\n",
    "%(strong_emphasis%) @markup%.strong%s*\n",
    "%(strikethrough%) @markup%.strikethrough%s*\n",
    "%(%[%s*%(code_span_delimiter%)%s*%(emphasis_delimiter%)%s*%] @conceal%s*%(#set! conceal \"\"%)%)",
    -- The color of link text and the hidden brackets of [x], [x][] and [x][y]. EMPHASIS
    -- adds the color back for [text](url).
    "%[%s*%(link_label%)%s*%(link_text%)%s*%(link_title%)%s*%(image_description%)%s*%] @markup%.link%.label",
    "%(full_reference_link%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
    "%(collapsed_reference_link%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
    "%(shortcut_link%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
    -- ![pictures](...), which are >> image blocks in notes.
    "%(image%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
  })
  inline = inline and (inline .. "\n" .. EMPHASIS) or without("markdown_inline", "highlights", {})
  set("notedown_inline", "highlights", outside_code(inline))
  -- HTML and $latex$ in text.
  local injections = installed(without("markdown_inline", "injections", {}))
  set("notedown_inline", "injections", injections and outside_code(injections))
end

return M
