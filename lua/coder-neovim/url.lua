local M = {}

-- Percent-encoding is rejected on purpose. The host is later written into an SSH config path.
local URL_CHARS = '^[][%w_%-%.~:/@!*+,=]+$'
local HOST_CHARS = '^[%w_%.%-]+$'
local SAFE_CHARS = '^[%w_%.:%-]+$'

local WINDOWS_DEVICE = {
  con = true, prn = true, aux = true, nul = true,
}

local function fail(message)
  error(message, 0)
end

local function windows_reserved(hostname)
  local stem = hostname:match('^([^%.]+)') or hostname
  stem = stem:lower()
  if WINDOWS_DEVICE[stem] then return true end
  if stem:match('^com[1-9]$') or stem:match('^lpt[1-9]$') then return true end
  return false
end

function M.to_safe_host(scheme, hostname, port)
  if scheme == 'https' and port == '' and not hostname:find('_', 1, true) then
    return hostname
  end
  return scheme .. '_' .. hostname .. '_' .. port
end

function M.parse(value, windows)
  if type(value) ~= 'string' then fail('Enter a valid deployment URL.') end
  local raw = value:match('^%s*(.-)%s*$')
  if raw == '' or not raw:match(URL_CHARS) then
    fail('Enter an http or https URL without spaces, percent-encoding, or extra characters.')
  end
  local scheme, rest = raw:match('^(https?)://(.+)$')
  if not scheme then fail('The deployment URL must use http or https.') end
  if rest:find('[?#]', 1) then
    fail('The deployment URL cannot include a username, password, query, or fragment.')
  end
  local slash = rest:find('/', 1, true)
  local authority = slash and rest:sub(1, slash - 1) or rest
  local path = slash and rest:sub(slash) or ''
  if path ~= '' and path ~= '/' then
    fail('The deployment URL cannot include a path.')
  end
  if authority == '' or authority:find('@', 1, true) then
    fail('The deployment URL cannot include a username, password, query, or fragment.')
  end
  if authority:sub(1, 1) == '[' then
    fail('This hostname cannot be used in an SSH host name.')
  end
  local hostname, port = authority, ''
  local host_part, port_part = authority:match('^([^:]+):(%d+)$')
  if host_part then
    hostname, port = host_part, port_part
  elseif authority:find(':', 1, true) then
    fail('Enter a valid deployment URL.')
  end
  if hostname == '' or hostname:find('%.%.', 1, true) or not hostname:match(HOST_CHARS) then
    fail('This hostname cannot be used in an SSH host name.')
  end
  if windows == nil then
    windows = package.config:sub(1, 1) == '\\'
  end
  local function windows_bad_char(name)
    return name:find('<', 1, true)
      or name:find('>', 1, true)
      or name:find(':', 1, true)
      or name:find('"', 1, true)
      or name:find('|', 1, true)
      or name:find('?', 1, true)
      or name:find('*', 1, true)
  end

  if windows and (windows_bad_char(hostname) or hostname:match('[%. ]$') or windows_reserved(hostname)) then
    fail('This hostname cannot be a folder name on Windows.')
  end
  if (scheme == 'https' and port == '443') or (scheme == 'http' and port == '80') then
    port = ''
  end
  local safe = M.to_safe_host(scheme, hostname, port)
  if not safe:match(SAFE_CHARS) then
    fail('This deployment URL cannot be used as an SSH host.')
  end
  local origin = scheme .. '://' .. hostname
  if port ~= '' then origin = origin .. ':' .. port end
  return { url = origin, origin = origin, safe_host = safe }
end

local function word_byte(char)
  return (char >= 48 and char <= 57)
    or (char >= 65 and char <= 90)
    or (char >= 97 and char <= 122)
    or char == 95
end

--- Owner and workspace labels are words separated by single hyphens.
--- A quantified capture is not used here: Lua 5.5 rejects `(%-%w+)*`.
function M.label(value, kind)
  if type(value) ~= 'string' or value == '' then
    error('The ' .. kind .. ' cannot be used in an SSH host name.', 0)
  end
  local i = 1
  local n = #value
  while i <= n and word_byte(value:byte(i)) do i = i + 1 end
  if i == 1 then error('The ' .. kind .. ' cannot be used in an SSH host name.', 0) end
  while i <= n do
    if value:byte(i) ~= 45 then error('The ' .. kind .. ' cannot be used in an SSH host name.', 0) end
    local start = i + 1
    i = start
    while i <= n and word_byte(value:byte(i)) do i = i + 1 end
    if i == start then error('The ' .. kind .. ' cannot be used in an SSH host name.', 0) end
  end
  return value
end

return M
