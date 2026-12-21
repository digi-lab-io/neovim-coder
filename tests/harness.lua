local failures = 0
local passed = 0

function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
    io.write('ok   ' .. name .. '\n')
  else
    failures = failures + 1
    io.write('FAIL ' .. name .. '\n' .. tostring(err) .. '\n')
  end
end

function assert_eq(actual, expected, message)
  if actual ~= expected then
    error((message or 'values differ') .. '\nexpected: ' .. tostring(expected) .. '\ngot:      ' .. tostring(actual), 2)
  end
end

function assert_true(value, message)
  if not value then error(message or 'expected a true value', 2) end
end

function assert_find(text, needle, message)
  if not tostring(text):find(needle, 1, true) then
    error((message or 'missing text') .. '\nneedle: ' .. tostring(needle) .. '\ntext:   ' .. tostring(text), 2)
  end
end

function assert_absent(text, needle, message)
  if tostring(text):find(needle, 1, true) then
    error((message or 'text contains a secret') .. '\nneedle: ' .. tostring(needle), 2)
  end
end

function finish()
  io.write(string.format('%d passed, %d failed\n', passed, failures))
  os.exit(failures == 0 and 0 or 1)
end
