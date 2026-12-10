-- nvim-treesitter's markdown queries, changed for the format. Markdown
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
-- Also elsewhere: > [!NOTE] callouts are plain quotes (markdown.lua draws no
-- callouts), and ```math, $$...$$ and ```mermaid show no image (images.lua).
--
-- A rule that can't be found (the query changed upstream) leaves that query
-- as it is.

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

function M.setup()
  set("markdown", "highlights", without("markdown", "highlights", {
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
  }))
  set("markdown", "injections", without("markdown", "injections", {
    -- Code in a fence highlighted as its language.
    "%(fenced_code_block%s*%(info_string%s*%(language%) @injection%.language%)%s*%(code_fence_content%) @injection%.content%)",
  }))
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
  set("markdown_inline", "highlights", inline and (inline .. "\n" .. EMPHASIS))
end

return M
