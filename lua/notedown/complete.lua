-- Completion in the popup of blink.cmp or nvim-cmp, if one is installed. Without them it's
-- 'omnifunc', which Ctrl-x Ctrl-o uses, and Neovim's own 'autocomplete' if 'complete' has "o".
--
--   after >>             block names and languages; accepting one adds the closing <<
--   after >> video       auto, loop, mute, left, right, center
--   after >> image       left, right, center
--   after >> title       boxed (and the other way around), also after latex, tikz, mermaid,
--                        image and video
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
  { "problem", "with a name, or without" },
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

local BOXED = { "boxed", "in a box" }

-- The words that can come after a tag.
local WORDS = {
  video = vim.iter({ VIDEO_WORDS, SIDES, { BOXED } }):flatten():totable(),
  image = vim.iter({ SIDES, { BOXED } }):flatten():totable(),
  title = { BOXED },
  subtitle = { BOXED },
  latex = { BOXED },
  tikz = { BOXED },
  mermaid = { BOXED },
  boxed = { { "title", "large, centered" }, { "subtitle", "smaller, also in a title" }, { "latex", "formulas" },
    { "tikz", "drawing" }, { "mermaid", "diagram" }, { "image", "picture file" }, { "video", "video file" } },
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
  for _, block in ipairs(vim.list_extend(vim.list_slice(theorems.list(buf, scan)), theorems.equations(buf, scan))) do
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
  local start, space = before:match("^ *>>()(%s*)[%w%+#_-]*$")
  local tag, words = before:match("^ *>>%s*(%a+)%s+(.*)$")
  local offered = tag and WORDS[tag:lower()]
  if start or not offered or words:find('"', 1, true) then words = nil end
  if not (start or words) then return labels(buf, scan, row, col, before) end

  local from
  local list, prefix, suffix = {}, "", ""
  if start then
    list = vim.tbl_filter(function(entry) return can_start(scan, row, entry[1]) end, TAGS)
    from = start - 1 + #space
    if space == "" then prefix = " " end
    if not blocks.closed(buf, row) then suffix = "\n" .. require("notedown.autoindent").step() .. "$0\n<<" end
  else
    local typed = words:match("%S*$")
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

-- Those that nvim-cmp calls.
local cmp_source = {}

function cmp_source:is_available() return vim.bo.filetype == "notedown" end

function cmp_source:get_trigger_characters() return { ">", "@" } end

-- A tag's letters, or a label with its @.
function cmp_source:get_keyword_pattern() return [[@\?\%(\k\|[-.]\)*]] end

function cmp_source:complete(params, callback)
  local buf = params.context.bufnr
  local row, col = params.context.cursor.row - 1, params.context.cursor.col - 1
  local items = M.items(buf, row, col)
  -- It counts columns in UTF-16, as LSP does.
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  for _, item in ipairs(items) do
    for _, place in pairs(item.textEdit.range) do
      place.character = vim.str_utfindex(line, "utf-16", place.character)
    end
  end
  callback({ items = items, isIncomplete = false })
end

-- 'omnifunc' (see :help complete-functions). It only adds the tag: Enter adds the <<. Neovim calls it
-- twice, for where the word starts and then for what can be there.
local offered = {}
function M.omni(findstart, base)
  if findstart == 1 then
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    offered = M.items(vim.api.nvim_get_current_buf(), row - 1, col)
    return offered[1] and offered[1].textEdit.range.start.character or -3
  end
  local out = {}
  for _, item in ipairs(offered) do
    local word = item.textEdit.newText:match("^[^\n]*")
    if vim.startswith(vim.trim(word):lower(), vim.trim(base):lower()) then
      out[#out + 1] = { word = word, abbr = item.label, menu = item.labelDetails.description }
    end
  end
  return out
end

local added = false

-- Registers the source with the completion plugin when the first note opens.
function M.setup()
  if added then return end
  added = true
  local ok, blink = pcall(require, "blink.cmp")
  -- Words and snippets are offered only where there are no tags to complete.
  if ok and pcall(blink.add_source_provider, "notedown", {
    name = "notedown",
    module = "notedown.complete",
    fallbacks = { "buffer", "snippets" },
  }) then
    pcall(blink.add_filetype_source, "notedown", "notedown")
    return
  end
  local has_cmp, cmp = pcall(require, "cmp")
  if not has_cmp then return end
  cmp.register_source("notedown", cmp_source)
  -- The user's own are kept, in groups after ours: those are only offered where we have nothing.
  local sources = { { name = "notedown", group_index = 1 } }
  for _, source in ipairs(cmp.get_config().sources or {}) do
    if source.name ~= "notedown" then
      sources[#sources + 1] = vim.tbl_extend("force", source, { group_index = (source.group_index or 1) + 1 })
    end
  end
  cmp.setup.filetype("notedown", { sources = sources })
end

return M
