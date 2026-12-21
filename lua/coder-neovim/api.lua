local http = require('coder-neovim.http')
local json = require('coder-neovim.json')
local redact = require('coder-neovim.redact')

local M = {}

local USER_AGENT = 'coder-neovim/0.1.0'

function M.request(url, opts)
  opts = opts or {}
  local token = opts.token or ''
  local send = nil
  if token ~= '' and http.same_origin(url, opts.origin) then send = token end
  local fetch = opts.fetch or http.fetch
  local headers = { ['User-Agent'] = USER_AGENT }
  for key, value in pairs(opts.headers or {}) do headers[key] = value end
  local ok, response = pcall(fetch, url, {
    token = send,
    origin = opts.origin,
    headers = headers,
    method = opts.method,
    body = opts.body,
    max_bytes = opts.max_bytes,
  })
  if not ok then
    local message = 'Could not reach the Coder deployment.'
    if type(response) == 'string' and response ~= '' then message = message .. ' ' .. response end
    error(redact.redact_truncate(message, token, 400), 0)
  end
  if type(response) ~= 'table' then error('Could not reach the Coder deployment.', 0) end
  return response
end

function M.json(origin, path, token, opts)
  opts = opts or {}
  if type(path) ~= 'string' or path:sub(1, 1) ~= '/' then
    error('Refusing to send the session outside the deployment.', 0)
  end
  local headers = { Accept = 'application/json' }
  local body
  if opts.body ~= nil then
    headers['Content-Type'] = 'application/json'
    body = json.encode(opts.body)
  end
  local response = M.request(origin .. path, {
    origin = origin,
    token = token,
    method = opts.method,
    body = body,
    headers = headers,
    fetch = opts.fetch,
    max_bytes = opts.max_bytes or (2 * 1024 * 1024),
  })
  local text = response.body or ''
  if response.status ~= 200 and response.status ~= 201 then
    error(string.format(
      'Coder returned %s for %s. %s',
      tostring(response.status),
      path,
      redact.redact_truncate(text, token, 300)
    ), 0)
  end
  local ok, value = pcall(json.decode, text)
  if not ok then error('Coder returned a response that was not JSON for ' .. path .. '.', 0) end
  return value
end

return M
