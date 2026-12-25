-- Turns the errors of the programs that make images into short messages. Common
-- mistakes are explained in plain words, and anything else is quoted.

local M = {}

-- How many { aren't closed. Negative if there are too many }.
local function open_braces(tex)
  tex = tex:gsub("\\\\", ""):gsub("\\[{}]", ""):gsub("%%[^\n]*", "")
  local _, opened = tex:gsub("{", "")
  local _, closed = tex:gsub("}", "")
  return opened - closed
end

-- LaTeX's messages and what to say instead. %1 is the part the pattern captured.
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

-- The message for a LaTeX log. `source` is what was typed. `setting` is the user's own macros and
-- packages: their text, and the last line of the document they can be on.
function M.latex(log, source, setting)
  if setting then
    local line, file = tonumber(log:match("\nl%.(%d+)")), log:match("! LaTeX Error: File `(.-)%.?%w*' not found")
    if open_braces(setting.text) ~= 0 or line and line <= setting.last or file and setting.text:find(file, 1, true) then
      return "in the setting latex: " .. M.latex(log, setting.text)
    end
  end
  local open = open_braces(source)
  if open > 0 then return "a } is missing" end
  if open < 0 then return "there's a } too many" end
  local lines = vim.split(log, "\n")
  for i, line in ipairs(lines) do
    local message = line:match("^! (.+)")
    if message then
      if message:find("^Undefined control sequence") then
        -- The log breaks the line right after the unknown command.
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

-- The message for mermaid-cli's output.
function M.mermaid(output, source)
  local number = tonumber(output:match("[Ee]rror on line (%d+)"))
  if number then
    -- Mermaid can report a line after the one with the mistake, but never a blank one.
    local lines = vim.split(source, "\n")
    for i = math.min(number, #lines), 1, -1 do
      if lines[i]:find("%S") then return ("can't read line %d: %s"):format(i, vim.trim(lines[i])) end
    end
  end
  local message = output:match("Error: ([^\n]+)")
  return message and "mermaid: " .. message or "mermaid couldn't draw it"
end

-- The message for ffmpeg's output.
function M.ffmpeg(output)
  local lines = vim.split(vim.trim(output), "\n")
  local message = lines[1]:gsub("^%[[^%]]*%]%s*", ""):gsub("^.*: ", "")
  return message ~= "" and "can't play it: " .. message or "can't play it"
end

function M.no_file(path) return "no file " .. vim.fn.fnamemodify(path, ":~:.") end

return M
