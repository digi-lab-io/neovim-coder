local fs = require('coder-neovim.fs')
local redact = require('coder-neovim.redact')

local M = {}

function M.origin_of(url)
  if type(url) ~= 'string' then return nil end
  local scheme, host = url:match('^(https?)://([^/%?#]+)')
  if not scheme or host == '' then return nil end
  scheme = scheme:lower()
  host = host:lower()
  if scheme == 'https' then host = host:gsub(':443$', '') end
  if scheme == 'http' then host = host:gsub(':80$', '') end
  return scheme .. '://' .. host
end

function M.same_origin(url, origin)
  local left = M.origin_of(url)
  local right = M.origin_of(origin)
  return left ~= nil and left == right
end

function M.resolve(base, location)
  if location:match('^https?://') then return location end
  local origin = M.origin_of(base)
  if not origin then error('Coder redirected without a location.', 0) end
  if location:sub(1, 1) == '/' then return origin .. location end
  local prefix = base:match('^(.*)/') or origin
  return prefix .. '/' .. location
end

local function curl_config(url, opts)
  if url:find('[\r\n%z"]') then error('Refusing to request that URL.', 0) end
  local lines = { 'url = "' .. url .. '"', 'user-agent = "coder-neovim/0.2.2"' }
  for key, value in pairs(opts.headers or {}) do
    if type(key) ~= 'string' or type(value) ~= 'string' then
      error('Refusing to send that header.', 0)
    end
    local header = key .. ': ' .. value
    if header:find('[\r\n%z"]') then error('Refusing to send that header.', 0) end
    lines[#lines + 1] = 'header = "' .. header .. '"'
  end
  if opts.token then
    if opts.token:find('[\r\n%z"]') then
      error('The session token contains a character the plugin will not send.', 0)
    end
    lines[#lines + 1] = 'header = "Coder-Session-Token: ' .. opts.token .. '"'
  end
  if opts.method and opts.method ~= '' and opts.method ~= 'GET' then
    if not opts.method:match('^[A-Z]+$') then error('Refusing to send that method.', 0) end
    lines[#lines + 1] = 'request = "' .. opts.method .. '"'
  end
  return table.concat(lines, '\n') .. '\n'
end

local function status_and_location(raw)
  local status, location
  for line in ((raw or '') .. '\n'):gmatch('(.-)\n') do
    local code = line:match('^HTTP/%d%.%d%s+(%d%d%d)')
    if code then
      status = tonumber(code)
      location = nil
    end
    local found = line:match('^[Ll]ocation:%s*(.-)%s*$')
    if found and found ~= '' then location = found end
  end
  return status, location
end

local function once(url, opts, lock, hop)
  if hop >= 5 then error('Coder redirected too many times.', 0) end
  local dir = fs.mktmp('coder-nvim-http-')
  fs.mkdir_p(dir, 448)
  local body_path = dir .. '/body'
  local header_path = dir .. '/headers'
  local data_path
  local argv = {
    'curl', '-q', '--silent', '--show-error',
    '--proto', '-all,https,http',
    '--max-redirs', '0',
    '--output', body_path,
    '--dump-header', header_path,
    '--config', '-',
  }
  if opts.max_time then
    argv[#argv + 1] = '--max-time'
    argv[#argv + 1] = tostring(opts.max_time)
  end
  if opts.max_bytes then
    argv[#argv + 1] = '--max-filesize'
    argv[#argv + 1] = tostring(opts.max_bytes)
  end
  if opts.body then
    data_path = dir .. '/data'
    fs.write_private(data_path, opts.body)
    argv[#argv + 1] = '--data-binary'
    argv[#argv + 1] = '@' .. data_path
  end
  local config = curl_config(url, opts)
  local code, _, err = fs.capture(argv, { stdin = config })
  local body = fs.read(body_path) or ''
  local headers = fs.read(header_path) or ''
  fs.rm_rf(dir)
  if code ~= 0 then
    local secret = opts.token or ''
    -- curl exit 28: --max-time ran out.
    if code == 28 then error('timeout', 0) end
    error(redact.redact_truncate('Could not reach the Coder deployment. ' .. (err or ''), secret, 400), 0)
  end
  local status, location = status_and_location(headers)
  if not status then error('Could not reach the Coder deployment.', 0) end
  if status >= 300 and status < 400 then
    if not location then error('Coder redirected without a location.', 0) end
    local next_url = M.resolve(url, location)
    local next_token = nil
    if opts.token and M.same_origin(next_url, lock) then next_token = opts.token end
    return once(next_url, {
      token = next_token,
      headers = opts.headers,
      max_bytes = opts.max_bytes,
    }, lock, hop + 1)
  end
  return { status = status, body = body }
end

function M.fetch(url, opts)
  opts = opts or {}
  local lock = opts.origin or M.origin_of(url)
  return once(url, opts, lock, 0)
end

return M
