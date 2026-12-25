-- Completion in blink.cmp's popup, if it's installed:
--
--   after >>             block names and languages; accepting one adds the closing <<
--   after >> video       auto, loop, mute, left, right, center
--   after >> image       left, right, center
--   after >> title       boxed (and the other way around)
--   after @              the names of the note's theorems and numbered formulas, the sources in the .bib file,
--                        and the theorems of the project's other notes

local blocks = require("notedown.blocks")

local M = {}

-- Tags in the order they're offered: { tag, description }.
local TAGS = {
  { "note", "callout" },
  { "tip", "callout" },
  { "important", "callout" },
  { "warning", "callout" },
  { "caution", "callout" },
  { "title", "large, centered" },
  { "subtitle", "smaller, also in a title" },
  { "theorem", "numbered" },
  { "lemma", "numbered" },
  { "corollary", "numbered" },
  { "proposition", "numbered" },
  { "definition", "numbered" },
  { "example", "example" },
  { "proof", "ends with □" },
  { "latex", "formulas" },
  { "tikz", "drawing" },
  { "mermaid", "diagram" },
  { "image", "picture file" },
  { "video", "video file" },
  { "boxed", "box" },
  { "output", "what code printed" },
}
-- Any other language works too, but has to be typed out.
local LANGUAGES = {
  "python", "c", "cpp", "java", "rust", "ocaml", "javascript", "typescript", "go", "haskell", "bash", "lua", "sql",
  "html", "css", "json", "yaml", "toml", "xml", "ruby", "php", "perl", "r", "julia", "matlab", "kotlin", "swift",
  "scala", "csharp", "zig", "clojure", "elixir", "erlang", "lisp", "scheme", "prolog", "coq", "lean", "agda", "asm",
  "make", "cmake", "dockerfile", "diff", "vim", "tex", "text",
}
for _, language in ipairs(LANGUAGES) do TAGS[#TAGS + 1] = { language, "code" } end

local VIDEO_WORDS = {
  { "auto", "plays by itself" },
  { "loop", "plays again when it ends" },
  { "mute", "without its sound" },
}

local SIDES = {
  { "left", "on the left" },
  { "right", "on the right" },
  { "center", "in the center, as without a word" },
}

-- The words that can come after a tag.
local WORDS = {
  video = vim.list_extend(VIDEO_WORDS, SIDES),
  image = SIDES,
  title = { { "boxed", "in a box" } },
  subtitle = { { "boxed", "in a box" } },
  boxed = { { "title", "large, centered" }, { "subtitle", "smaller, also in a title" } },
}

-- The numbers LSP uses for these kinds of item.
local KEYWORD, REFERENCE, SNIPPET = 14, 18, 2

-- Whether a block with this tag is allowed on the row. For example, not inside code.
local function can_start(scan, row, tag)
  if scan.fenced[row] then return false end
  for _, block in ipairs(scan.blocks) do
    if row > block.first and row < block.last then
      -- Blocks are listed innermost first, so this is the one the row is in.
      return blocks.holds(block.kind, blocks.kinds[tag] or {})
    end
  end
  return true
end

-- The theorem names to offer after an @.
local function labels(buf, scan, row, col, before)
  local typed = (" " .. before):match("[^%w@/\\._-]@([%w\128-\255:._-]*)$")
  if not typed or scan.verbatim[row] or scan.fenced[row] then return {} end
  local theorems = require("notedown.theorems")
  local items, seen = {}, {}
  local function offer(label, description)
    if seen[label] then return end
    seen[label] = true
    items[#items + 1] = {
      label = "@" .. label,
      labelDetails = { description = description },
      kind = REFERENCE,
      sortText = ("%05d"):format(#items),
      textEdit = {
        newText = "@" .. label,
        range = { start = { line = row, character = col - #typed - 1 }, ["end"] = { line = row, character = col } },
      },
    }
  end
  for i, block in ipairs(vim.list_extend(vim.list_slice(theorems.list(buf, scan)), theorems.equations(buf, scan))) do
    -- Offer the number instead if the theorem has no name, or if a number is being
    -- typed.
    local label = not typed:find("^%d") and block.label or block.number
    if label then offer(label, theorems.reference(block)) end
  end
  local sources = require("notedown.citations").sources(buf)
  for _, source in ipairs(sources and sources.list or {}) do offer(source.key, source.fields.title or source.type) end
  for _, other in ipairs(require("notedown.index").all(buf)) do
    offer(other.label, ("%s (%s)"):format(other.reference, vim.fn.fnamemodify(other.path, ":t:r")))
  end
  return items
end

-- LSP completion items for the text before the cursor. row and col start from 0.
function M.items(buf, row, col)
  local scan = blocks.scan(buf)
  local before = (scan.raw[row + 1] or ""):sub(1, col)
  local start, space, typed = before:match("^ *>>()(%s*)([%w%+#_-]*)$")
  local tag, words = before:match("^ *>>%s*(%a+)%s+(.*)$")
  local offered = tag and WORDS[tag:lower()]
  if start or not offered or words:find('"', 1, true) then words = nil end
  if not (start or words) then return labels(buf, scan, row, col, before) end

  local list, from, prefix, suffix = {}, nil, "", ""
  if start then
    list = vim.tbl_filter(function(entry) return can_start(scan, row, entry[1]) end, TAGS)
    from = start - 1 + #space
    if space == "" then prefix = " " end
    if not blocks.closed(buf, row) then suffix = "\n" .. require("notedown.autoindent").step() .. "$0\n<<" end
  else
    typed = words:match("%S*$")
    from = col - #typed
    local used = " " .. scan.lines[row + 1]:lower() .. " "
    for _, word in ipairs(offered) do
      -- A video or image can have several words. The others only have one.
      local fits = tag:lower() == "video" or tag:lower() == "image" or words == typed
      local block = blocks.kinds[word[1]] and word[1] or tag:lower()
      if tag:lower() ~= "boxed" and word[1] == "boxed" then block = tag:lower() end
      if fits and can_start(scan, row, block) and not used:find(" " .. word[1] .. " ", 1, true) then list[#list + 1] = word end
    end
  end

  local items = {}
  for i, entry in ipairs(list) do
    items[i] = {
      label = entry[1],
      labelDetails = { description = entry[2] },
      kind = KEYWORD,
      sortText = ("%03d"):format(i),
      insertTextFormat = suffix ~= "" and SNIPPET or nil,
      textEdit = {
        newText = prefix .. entry[1] .. suffix,
        range = { start = { line = row, character = from }, ["end"] = { line = row, character = col } },
      },
    }
  end
  return items
end

-- The functions blink.cmp calls on a completion source.
function M.new() return setmetatable({}, { __index = M }) end

function M:get_trigger_characters() return { ">", "@" } end

function M:get_completions(context, callback)
  callback({
    is_incomplete_forward = false,
    is_incomplete_backward = false,
    items = M.items(context.bufnr, context.cursor[1] - 1, context.cursor[2]),
  })
end

local added = false

-- Registers the source with blink.cmp when the first note opens.
function M.setup()
  if added then return end
  added = true
  local ok, blink = pcall(require, "blink.cmp")
  if not ok then return end
  -- Words and snippets are offered only where there are no tags to complete.
  if pcall(blink.add_source_provider, "notedown", {
    name = "notedown",
    module = "notedown.complete",
    fallbacks = { "buffer", "snippets" },
  }) then
    pcall(blink.add_filetype_source, "notedown", "notedown")
  end
end

return M
