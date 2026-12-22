local fs = require('coder-neovim.fs')

local M = {}

function M.hex(data)
  local code, out = fs.capture({ 'openssl', 'dgst', '-sha1' }, { stdin = data })
  local hex = code == 0 and (out or ''):match('=%s*([0-9a-fA-F]+)') or nil
  if hex and #hex == 40 then return hex:lower() end
  code, out = fs.capture({ 'shasum', '-a', '1' }, { stdin = data })
  hex = code == 0 and (out or ''):match('^([0-9a-fA-F]+)') or nil
  if hex and #hex == 40 then return hex:lower() end
  return nil
end

return M
