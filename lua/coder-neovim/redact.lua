local M = {}

local MAGIC = '([%^%$%(%)%%%.%[%]%*%+%-%?])'

--- Replace every literal copy of a session token. An empty secret is left alone.
function M.redact(text, secret)
  if type(text) ~= 'string' then text = tostring(text or '') end
  if type(secret) ~= 'string' or secret == '' then return text end
  local pattern = secret:gsub(MAGIC, '%%%1')
  return (text:gsub(pattern, '[redacted]'))
end

--- Redact first, then keep the first `limit` characters. Slicing first can
--- leave the start of a token that began near the cut.
function M.redact_truncate(text, secret, limit)
  return M.redact(text, secret):sub(1, limit)
end

return M
