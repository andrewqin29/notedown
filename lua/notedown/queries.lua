-- The language notes are parsed as: "notedown", a copy of markdown (the same
-- parser, under another name) whose queries are changed for the format, so that
-- markdown files stay as nvim shows them. "notedown_inline" is markdown_inline's.
--
-- The queries are nvim's, or nvim-treesitter's if it's installed. Markdown
-- syntax the format replaces does nothing, so notes can't mix two ways of
-- writing the same thing:
--
--   ```lang fences   (>> python and the rest)  shown as typed: no colors, the
--   indented code     fence lines not hidden; nvim's markdown parser still
--                     reads what's inside as code, so nothing renders there
--   setext headings  (# and ##)  Title over === or --- is a paragraph
--   **x**            plain text, its marks showing
--   [ ] and [X]      ([-] and [x])  plain text
--   ~~x~~            (--x--)  plain text too
--   [x] [x][] [x][y] plain text, brackets showing: markdown reads these as
--                    links only when the note has a "[x]: url" line, which
--                    its parser can't check, so math like [G : H] was one
--
-- and emphasis is *bold*, _italic_ and __underlined__ (markdown reads * and _
-- both as italic, and ** and __ both as bold).
--
-- None of the rules apply in >> code blocks, whose lines are markdown to its
-- parser: "# a comment" is no heading there, and x[i](y) no link with its
-- brackets hidden (outside_code).
--
-- Also elsewhere: > [!NOTE] callouts are plain quotes (markdown.lua draws no
-- callouts), and ```math, $$...$$ and ```mermaid show no image (images/).
--
-- A rule that can't be found (the query changed upstream) leaves that query's
-- rules as they are.

local M = {}

-- The query with each removal taken out, or nil if one isn't there.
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

-- The query with each of its patterns matching only outside >> code blocks: a
-- predicate added to it, on its first capture.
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

; Link text, of [text](url) links and pictures only (not [x] and the like).
(inline_link [(link_text) (link_title)] @markup.link.label)
(image (image_description) @markup.link.label)
]]

-- Whether the parser is there to copy.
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
    -- Task list markers ([ ], [x]); markdown.lua draws [x] and [-].
    "%(task_list_marker_unchecked%) @markup%.list%.unchecked%s*\n",
    "%(task_list_marker_checked%) @markup%.list%.checked%s*\n",
    -- Code blocks: their color, and hiding the fence and language lines.
    "%(indented_code_block%) @markup%.raw%.block",
    "%(%(fenced_code_block%) @markup%.raw%.block%s*%(#set! priority 90%)%)",
    "%(fenced_code_block%s*%(fenced_code_block_delimiter%) @markup%.raw%.block%s*%(#set! conceal \"\"%)%s*%(#set! conceal_lines \"\"%)%)",
    "%(fenced_code_block%s*%(info_string%s*%(language%) @label%s*%(#set! conceal \"\"%)%s*%(#set! conceal_lines \"\"%)%)%)",
  })
  set("notedown", "highlights", outside_code(highlights or without("markdown", "highlights", {})))
  local injected = without("markdown", "injections", {
    -- Code in a fence highlighted as its language.
    "%(fenced_code_block%s*%(info_string%s*%(language%) @injection%.language%)%s*%(code_fence_content%) @injection%.content%)",
  }) or without("markdown", "injections", {})
  set("notedown", "injections", injected and (injected:gsub('"markdown_inline"', '"notedown_inline"')))
  for _, name in ipairs({ "folds", "indents" }) do set("notedown", name, without("markdown", name, {})) end
  -- The emphasis and link rules, and the conceal rule emphasis shares with
  -- code spans (put back in EMPHASIS, without emphasis in **x**).
  local inline = without("markdown_inline", "highlights", {
    "%(emphasis%) @markup%.italic%s*\n",
    "%(strong_emphasis%) @markup%.strong%s*\n",
    "%(strikethrough%) @markup%.strikethrough%s*\n",
    "%(%[%s*%(code_span_delimiter%)%s*%(emphasis_delimiter%)%s*%] @conceal%s*%(#set! conceal \"\"%)%)",
    -- Link text colored for every kind of link (put back in EMPHASIS for
    -- [text](url) and pictures), and [x] [x][] [x][y] links' brackets hidden.
    "%[%s*%(link_label%)%s*%(link_text%)%s*%(link_title%)%s*%(image_description%)%s*%] @markup%.link%.label",
    "%(full_reference_link%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
    "%(collapsed_reference_link%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
    "%(shortcut_link%s*%[.-%] @markup%.link%s*%(#set! conceal \"\"%)%)",
  })
  inline = inline and (inline .. "\n" .. EMPHASIS) or without("markdown_inline", "highlights", {})
  set("notedown_inline", "highlights", outside_code(inline))
  -- (<html> and $latex$ in text)
  local injections = without("markdown_inline", "injections", {})
  set("notedown_inline", "injections", injections and outside_code(injections))
end

return M
