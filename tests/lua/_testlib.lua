local Test = { count = 0 }

local function render(value)
  if type(value) == "string" then return string.format("%q", value) end
  return tostring(value)
end

function Test.eq(actual, expected, message)
  Test.count = Test.count + 1
  if actual ~= expected then
    error((message or "values differ") .. ": expected " .. render(expected) ..
      ", got " .. render(actual), 2)
  end
end

function Test.truthy(value, message)
  Test.count = Test.count + 1
  if not value then error(message or "expected truthy value", 2) end
end

function Test.falsy(value, message)
  Test.count = Test.count + 1
  if value then error(message or "expected falsy value", 2) end
end

function Test.contains(haystack, needle, message)
  Test.count = Test.count + 1
  if not tostring(haystack):find(tostring(needle), 1, true) then
    error((message or "substring not found") .. ": " .. render(needle) ..
      " not in " .. render(haystack), 2)
  end
end

function Test.arrayEq(actual, expected, message)
  Test.eq(#actual, #expected, (message or "arrays differ") .. " (length)")
  for i = 1, #expected do
    Test.eq(actual[i], expected[i], (message or "arrays differ") .. " at " .. i)
  end
end

function Test.finish(name)
  io.write(string.format("ok - %s (%d assertions)\n", name, Test.count))
end

return Test
