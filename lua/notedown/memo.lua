-- fn(key), remembered: after a change to a note most of its lines are as they
-- were, so what was worked out for each before is used again. All of it is
-- forgotten at LIMIT keys, so it can't keep growing.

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
