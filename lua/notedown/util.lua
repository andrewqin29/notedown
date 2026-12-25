-- Small helpers that several modules use.

local M = {}

function M.warn(text) vim.notify("notedown: " .. text, vim.log.levels.WARN) end

-- Whether the user is typing: in insert or replace mode.
function M.is_typing() return vim.fn.mode():find("^[iR]") ~= nil end

-- The full form of a path as written in a note or a prompt: relative to `folder`, unless it
-- starts with / or ~.
function M.full_path(path, folder)
  if not path:find("^[/~]") then path = folder .. "/" .. path end
  return vim.fs.normalize(path)
end

-- A file's content, or nil if it can't be read.
function M.read_file(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local content = file:read("*a")
  file:close()
  return content
end

function M.write_file(path, content)
  local file = assert(io.open(path, "wb"))
  file:write(content)
  file:close()
end

local SUPERSCRIPT = { "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }

function M.superscript(number)
  return (tostring(number):gsub("%d", function(digit) return SUPERSCRIPT[tonumber(digit) + 1] end))
end

return M
