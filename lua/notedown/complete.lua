-- Completion of >> tags, in blink.cmp's popup if it's installed: after ">>" at
-- the start of a line, the kinds of block and common languages. Accepting one
-- adds the << that ends the block, unless it has one, with the cursor in
-- between. After ">> video", its words (auto, loop, mute). After an @, the labels of
-- the note's theorems (theorems.lua).

local blocks = require("notedown.blocks")

local M = {}

-- Tags in the order they're offered, each { tag, what it is }.
local TAGS = {
  { "note", "callout" },
  { "tip", "callout" },
  { "important", "callout" },
  { "warning", "callout" },
  { "caution", "callout" },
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
  { "video", "video file" },
  { "boxed", "box" },
}
-- (any other language works too, typed out)
local LANGUAGES = {
  "python", "c", "cpp", "java", "rust", "ocaml", "javascript", "typescript", "go", "haskell", "bash", "lua", "sql",
  "html", "css", "json", "yaml", "toml", "xml", "ruby", "php", "perl", "r", "julia", "matlab", "kotlin", "swift",
  "scala", "csharp", "zig", "clojure", "elixir", "erlang", "lisp", "scheme", "prolog", "coq", "lean", "agda", "asm",
  "make", "cmake", "dockerfile", "diff", "vim", "tex", "text", "output",
}
for _, language in ipairs(LANGUAGES) do TAGS[#TAGS + 1] = { language, "code" } end

local VIDEO_WORDS = {
  { "auto", "plays by itself" },
  { "loop", "plays again when it ends" },
  { "mute", "without its sound" },
}

-- LSP's numbers for these.
local KEYWORD, REFERENCE, SNIPPET = 14, 18, 2

-- Whether a block could start on the row: not in code, a fence, or the like.
local function can_start(scan, row)
  if scan.fenced[row] then return false end
  for _, block in ipairs(scan.blocks) do
    if not block.kind.bg and row > block.first and row < block.last then return false end
  end
  return true
end

-- The labels of the note's theorems, after an @ in its text.
local function labels(buf, scan, row, col, before)
  local typed = (" " .. before):match("[^%w@/\\._-]@([%w\128-\255._-]*)$")
  if not typed or scan.verbatim[row] or scan.fenced[row] then return {} end
  local theorems = require("notedown.theorems")
  local items, seen = {}, {}
  for i, block in ipairs(theorems.list(buf, scan)) do
    -- (one without a name, or once a number is being typed, by its number)
    local label = not typed:find("^%d") and block.label or block.number
    if label and not seen[label] then
      seen[label] = true
      items[#items + 1] = {
        label = "@" .. label,
        labelDetails = { description = theorems.reference(block) },
        kind = REFERENCE,
        sortText = ("%03d"):format(i),
        textEdit = {
          newText = "@" .. label,
          range = { start = { line = row, character = col - #typed - 1 }, ["end"] = { line = row, character = col } },
        },
      }
    end
  end
  return items
end

-- What completes the text before the cursor, as LSP completion items, or none.
-- row and col are from 0.
function M.items(buf, row, col)
  local scan = blocks.scan(buf)
  local before = (scan.lines[row + 1] or ""):sub(1, col)
  local start, space, typed = before:match("^>>()(%s*)([%w%+#_-]*)$")
  local words = not start and before:match("^>>%s*[vV][iI][dD][eE][oO]%s+(.*)$")
  if not (start or words) then return labels(buf, scan, row, col, before) end
  if not can_start(scan, row) then return {} end

  local list, from, prefix, suffix = {}, nil, "", ""
  if start then
    list, from = TAGS, start - 1 + #space
    if space == "" then prefix = " " end
    if not blocks.closed(buf, row) then suffix = "\n$0\n<<" end
  else
    typed = words:match("%S*$")
    from = col - #typed
    local used = " " .. scan.lines[row + 1]:lower() .. " "
    for _, word in ipairs(VIDEO_WORDS) do
      if not used:find(" " .. word[1] .. " ", 1, true) then list[#list + 1] = word end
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

-- blink.cmp's side: a source.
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

-- Add it to blink.cmp, once, when the first note opens.
function M.setup()
  if added then return end
  added = true
  local ok, blink = pcall(require, "blink.cmp")
  if not ok then return end
  -- (words and snippets only where there are no tags to offer)
  if pcall(blink.add_source_provider, "notedown", {
    name = "notedown",
    module = "notedown.complete",
    fallbacks = { "buffer", "snippets" },
  }) then
    pcall(blink.add_filetype_source, "notedown", "notedown")
  end
end

return M
