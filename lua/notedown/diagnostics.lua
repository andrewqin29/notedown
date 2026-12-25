-- Mistakes in a note that would otherwise go unnoticed, as Neovim's diagnostics: labels that two
-- theorems or formulas have, references and links to what isn't there, and blocks without a <<. They're looked
-- for a moment after the last change, but not while typing.

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.diagnostics")
-- No signs, since their column would make the text narrower whenever there's a first mistake.
vim.diagnostic.config({ signs = false }, ns)

local WAIT = 300 -- ms

local WARN, HINT = vim.diagnostic.severity.WARN, vim.diagnostic.severity.HINT

function M.find(buf)
  local scan = require("notedown.blocks").scan(buf)
  local links = require("notedown.links")
  local out = {}
  local function add(row, col, end_col, severity, message)
    local pad = scan.pad[row] or 0
    out[#out + 1] = { lnum = row, col = col + pad, end_lnum = row, end_col = end_col + pad, severity = severity, message = message,
      source = "notedown" }
  end

  local first, named = {}, false
  local theorems = require("notedown.theorems")
  for _, block in ipairs(vim.list_extend(vim.list_slice(theorems.list(buf, scan)), theorems.equations(buf, scan))) do
    if block.label then
      named = true
      local other = first[block.label]
      if other then
        add(block.first, 0, #scan.lines[block.first + 1], WARN,
          ("@%s goes to the %s in line %d, which has the same label"):format(block.label, other.kind.theorem and other.kind.theorem:lower() or "formula", other.first + 1))
      else
        first[block.label] = block
      end
    end
  end
  -- In a note without names or sources, an @ is something else.
  local sources = require("notedown.citations").sources(buf) ~= nil
  local unknown = (named or sources) and links.unknown(buf, scan) or {}
  -- It could still be in another note.
  if #unknown > 0 and not require("notedown.index").ready(buf) then unknown, out.waits = {}, true end
  for _, word in ipairs(unknown) do
    add(word.row, word.col, word.end_col, HINT, (sources and "there's no theorem, formula or source @%s" or "there's no theorem or formula @%s"):format(word.label))
  end
  for _, link in ipairs(links.list(buf, scan)) do
    local problem = link.address and not link.address:find("%.nd$") and links.problem(buf, link)
    if problem then
      add(link.row, link.col, link.end_row == link.row and link.end_col or #scan.lines[link.row + 1], WARN, problem)
    end
  end
  for _, block in ipairs(scan.open) do
    add(block.first, 0, #scan.lines[block.first + 1], WARN, "this block has no <<")
  end
  return out
end

local timers, update = {}, nil

function update(buf)
  if not vim.api.nvim_buf_is_loaded(buf) then return end
  local on = require("notedown.config").get("diagnostics") and vim.bo[buf].filetype == "notedown"
  if not on then return vim.diagnostic.reset(ns, buf) end
  local found = M.find(buf)
  local waits = found.waits
  found.waits = nil
  vim.diagnostic.set(ns, buf, found)
  if waits and timers[buf] then timers[buf]:start(WAIT, 0, vim.schedule_wrap(function() update(buf) end)) end
end

function M.update_all()
  for buf in pairs(timers) do update(buf) end
end

function M.attach(buf)
  if timers[buf] then return end
  local timer = assert(vim.uv.new_timer())
  timers[buf] = timer
  local group = vim.api.nvim_create_augroup("notedown.diagnostics." .. buf, { clear = true })
  local function later()
    timer:start(WAIT, 0, vim.schedule_wrap(function()
      if timers[buf] and not require("notedown.util").is_typing() then update(buf) end
    end))
  end
  -- A file that a link goes to can be made in the meantime.
  vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged", "BufEnter", "FocusGained", "BufFilePost" }, { group = group, buffer = buf, callback = later })
  -- (also if the filetype changes to another)
  vim.api.nvim_create_autocmd({ "FileType", "BufUnload" }, {
    group = group,
    buffer = buf,
    callback = function(event)
      if event.event == "FileType" and event.match == "notedown" then return end
      timer:close()
      timers[buf] = nil
      vim.diagnostic.reset(ns, buf)
      vim.api.nvim_del_augroup_by_id(group)
    end,
  })
  later()
end

return M
