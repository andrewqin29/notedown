-- Why an image couldn't be made, in a few words, from what the program that makes
-- it says: common mistakes in plain ones, and anything else as it puts it.

local M = {}

-- How many {s in LaTeX aren't closed, less than 0 for }s that close nothing.
local function open_braces(tex)
  tex = tex:gsub("\\\\", ""):gsub("\\[{}]", ""):gsub("%%[^\n]*", "")
  local _, opened = tex:gsub("{", "")
  local _, closed = tex:gsub("}", "")
  return opened - closed
end

-- The start of LaTeX's message, and what it means; %1 is what the pattern caught.
local LATEX = {
  { "^LaTeX Error: Environment (%S+) undefined", "LaTeX doesn't know the environment %1" },
  { "^LaTeX Error: \\begin{(.-)} on input line %d+ ended by", "\\begin{%1} has no \\end{%1}" },
  { "^LaTeX Error: File `(.-)' not found", "LaTeX has no file %1" },
  { "^Missing \\right", "a \\left has no \\right" },
  { "^Extra }, or forgotten \\right", "a \\left has no \\right" },
  { "^Extra \\right", "a \\right has no \\left" },
  { "^Double superscript", "two ^ in a row: group them with { }" },
  { "^Double subscript", "two _ in a row: group them with { }" },
  { "^Misplaced alignment tab", "& only works in aligned, cases, a matrix and the like" },
  { "^Extra alignment tab", "more &s in a line than there are columns" },
  { "^Missing number", "a number is missing" },
  { "^Illegal unit of measure", "a length is missing its unit" },
  { "^Package tikz Error: Giving up on this path%. (.-)%.?$", "%1" },
  { "^Package pgfkeys Error: I do not know the key '(.-)'", function(key)
    return "TikZ doesn't know " .. key:gsub("^/tikz/", "")
  end },
  { "^Package pgf Error: No shape named [`']?(.-)' is known", "there's no node named %1" },
}

-- From LaTeX's log, for that source.
function M.latex(log, source)
  local open = open_braces(source)
  if open > 0 then return "a } is missing" end
  if open < 0 then return "there's a } too many" end
  local lines = vim.split(log, "\n")
  for i, line in ipairs(lines) do
    local message = line:match("^! (.+)")
    if message then
      if message:find("^Undefined control sequence") then
        -- (the text up to it, and on the next line, what's after)
        local command = (lines[i + 1] or ""):match("(\\%a+)%s*$") or (lines[i + 1] or ""):match("(\\.)%s*$")
        return command and "LaTeX doesn't know " .. command or "LaTeX doesn't know a command in it"
      end
      for _, known in ipairs(LATEX) do
        local caught = message:match(known[1])
        if caught then
          if type(known[2]) == "function" then return known[2](caught) end
          return (known[2]:gsub("%%1", function() return caught end))
        end
      end
      return "LaTeX: " .. message:gsub("^LaTeX Error: ", ""):gsub("^Package %S+ Error: ", ""):gsub("%.$", "")
    end
  end
  return "LaTeX couldn't typeset it"
end

-- From what mermaid-cli printed, for that source.
function M.mermaid(output, source)
  local number = tonumber(output:match("[Ee]rror on line (%d+)"))
  if number then
    -- (what's wrong with a line can show only on the ones after it)
    local lines = vim.split(source, "\n")
    for i = math.min(number, #lines), 1, -1 do
      if lines[i]:find("%S") then return ("can't read line %d: %s"):format(i, vim.trim(lines[i])) end
    end
  end
  local message = output:match("Error: ([^\n]+)")
  return message and "mermaid: " .. message or "mermaid couldn't draw it"
end

-- From what ffmpeg printed.
function M.ffmpeg(output)
  local lines = vim.split(vim.trim(output), "\n")
  local message = lines[1]:gsub("^%[[^%]]*%]%s*", ""):gsub("^.*: ", "")
  return message ~= "" and "can't play it: " .. message or "can't play it"
end

function M.no_file(path) return "no file " .. vim.fn.fnamemodify(path, ":~:.") end

return M
