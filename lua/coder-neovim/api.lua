local http = require('coder-neovim.http')
local json = require('coder-neovim.json')
local redact = require('coder-neovim.redact')

local M = {}

local USER_AGENT = 'coder-neovim/0.2.1'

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
    max_time = opts.max_time,
  })
  if not ok then
    if response == 'timeout' then error('timeout', 0) end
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

--- Seconds sign-out and :CoderRemoveDeployment wait for the server before removing local data.
M.LOGOUT_TIMEOUT = 5

--- Ends this session on the Coder server: POST /api/v2/users/logout deletes exactly the API key
--- the request is made with (coderd postLogout -> DeleteAPIKeyByID), the same call `coder
--- logout` makes, without needing the CLI. A 401 means the token is already invalid, which
--- counts as ended. Returns true, or false and a reason. The token goes only to `origin`.
function M.end_session(origin, token, opts)
  opts = opts or {}
  local ok, response = pcall(M.request, origin .. '/api/v2/users/logout', {
    origin = origin,
    token = token,
    method = 'POST',
    fetch = opts.fetch,
    max_time = M.LOGOUT_TIMEOUT,
    max_bytes = 64 * 1024,
  })
  if not ok then
    if response == 'timeout' then return false, 'no answer within 5 seconds' end
    return false, 'it could not be reached'
  end
  local status = response.status or 0
  if (status >= 200 and status < 300) or status == 401 then return true end
  return false, 'the server answered ' .. tostring(status)
end

--- What the person reads when the server did not end the session. Never contains the token.
function M.session_left_open(host, reason)
  return 'Removed on this computer, but ' .. host .. ' did not end the session (' .. reason .. '). '
    .. 'The token stays valid on the server until it expires, after 7 days with Coder\'s default token lifetime. '
    .. 'Coder\'s Account -> Tokens page does not list this kind of session, so it cannot be revoked there.'
end

return M
