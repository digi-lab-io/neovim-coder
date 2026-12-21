local source = debug.getinfo(1, 'S').source
if source:sub(1, 1) == '@' then source = source:sub(2) end
local root = source:match('^(.*)/tests/run%.lua$')
if not root or root == '' then root = '.' end
package.path = root .. '/lua/?.lua;' .. root .. '/?.lua;' .. package.path

dofile(root .. '/tests/harness.lua')
dofile(root .. '/tests/redact_spec.lua')
dofile(root .. '/tests/ssh_spec.lua')
dofile(root .. '/tests/cli_spec.lua')
finish()
