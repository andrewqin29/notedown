-- Wraps fn(key) so that it remembers its results. Most lines stay the same when a note
-- changes, so work done per line can be reused. At LIMIT results, all are forgotten, to
-- keep memory use bounded.

local LIMIT = 20000

return function(fn)
  local results, count = {}, 0
  return function(key)
    local result = results[key]
    if result == nil then
      if count >= LIMIT then results, count = {}, 0 end
      result = fn(key)
      results[key], count = result, count + 1
    end
    return result
  end
end
