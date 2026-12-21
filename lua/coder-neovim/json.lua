local M = {}

M.null = {}

local function is_array(value)
  local meta = getmetatable(value)
  if meta and meta.__is_array then return true end
  local count = 0
  for key in pairs(value) do
    if type(key) ~= 'number' or key < 1 or key % 1 ~= 0 then return false end
    count = count + 1
  end
  return count == #value
end

local function encode_string(value)
  return '"' .. value:gsub('[%z\1-\31\\"]', function(char)
    if char == '\\' then return '\\\\' end
    if char == '"' then return '\\"' end
    if char == '\n' then return '\\n' end
    if char == '\r' then return '\\r' end
    if char == '\t' then return '\\t' end
    return string.format('\\u%04x', string.byte(char))
  end) .. '"'
end

function M.encode(value)
  if value == M.null or value == nil then return 'null' end
  local kind = type(value)
  if kind == 'boolean' then return value and 'true' or 'false' end
  if kind == 'number' then
    if value ~= value or value == math.huge or value == -math.huge then
      error('Cannot encode that number as JSON.', 0)
    end
    return string.format('%.16g', value)
  end
  if kind == 'string' then return encode_string(value) end
  if kind ~= 'table' then error('Cannot encode that value as JSON.', 0) end
  if is_array(value) then
    local parts = {}
    for i = 1, #value do parts[i] = M.encode(value[i]) end
    return '[' .. table.concat(parts, ',') .. ']'
  end
  local keys = {}
  for key in pairs(value) do
    if type(key) ~= 'string' then error('JSON object keys must be strings.', 0) end
    keys[#keys + 1] = key
  end
  table.sort(keys)
  local parts = {}
  for i = 1, #keys do
    parts[i] = encode_string(keys[i]) .. ':' .. M.encode(value[keys[i]])
  end
  return '{' .. table.concat(parts, ',') .. '}'
end

function M.array(list)
  return setmetatable(list, { __is_array = true })
end

local function utf8_char(code)
  if code < 0x80 then return string.char(code) end
  if code < 0x800 then
    return string.char(0xC0 + math.floor(code / 64), 0x80 + (code % 64))
  end
  if code < 0x10000 then
    return string.char(
      0xE0 + math.floor(code / 4096),
      0x80 + (math.floor(code / 64) % 64),
      0x80 + (code % 64)
    )
  end
  return string.char(
    0xF0 + math.floor(code / 262144),
    0x80 + (math.floor(code / 4096) % 64),
    0x80 + (math.floor(code / 64) % 64),
    0x80 + (code % 64)
  )
end

function M.decode(text)
  if type(text) ~= 'string' then error('Coder returned a response that was not JSON.', 0) end
  local i = 1
  local n = #text

  local function peek()
    return text:sub(i, i)
  end

  local function skip()
    while i <= n do
      local char = peek()
      if char ~= ' ' and char ~= '\n' and char ~= '\r' and char ~= '\t' then break end
      i = i + 1
    end
  end

  local parse

  local function parse_string()
    i = i + 1
    local parts = {}
    while i <= n do
      local char = peek()
      if char == '"' then
        i = i + 1
        return table.concat(parts)
      end
      if char == '\\' then
        local esc = text:sub(i + 1, i + 1)
        if esc == '"' or esc == '\\' or esc == '/' then
          parts[#parts + 1] = esc
          i = i + 2
        elseif esc == 'b' then
          parts[#parts + 1] = '\8'
          i = i + 2
        elseif esc == 'f' then
          parts[#parts + 1] = '\12'
          i = i + 2
        elseif esc == 'n' then
          parts[#parts + 1] = '\n'
          i = i + 2
        elseif esc == 'r' then
          parts[#parts + 1] = '\r'
          i = i + 2
        elseif esc == 't' then
          parts[#parts + 1] = '\t'
          i = i + 2
        elseif esc == 'u' then
          local hex = text:sub(i + 2, i + 5)
          if not hex:match('^%x%x%x%x$') then error('Coder returned JSON this plugin could not read.', 0) end
          local code = tonumber(hex, 16)
          i = i + 6
          if code >= 0xD800 and code <= 0xDBFF and text:sub(i, i + 1) == '\\u' then
            local low = text:sub(i + 2, i + 5)
            if low:match('^%x%x%x%x$') then
              local second = tonumber(low, 16)
              if second >= 0xDC00 and second <= 0xDFFF then
                code = 0x10000 + (code - 0xD800) * 0x400 + (second - 0xDC00)
                i = i + 6
              end
            end
          end
          parts[#parts + 1] = utf8_char(code)
        else
          error('Coder returned JSON this plugin could not read.', 0)
        end
      elseif char:byte() < 32 then
        error('Coder returned JSON this plugin could not read.', 0)
      else
        parts[#parts + 1] = char
        i = i + 1
      end
    end
    error('Coder returned JSON this plugin could not read.', 0)
  end

  local function parse_number()
    local start = i
    if peek() == '-' then i = i + 1 end
    if peek() == '0' then
      i = i + 1
    elseif peek():match('%d') then
      while peek():match('%d') do i = i + 1 end
    else
      error('Coder returned JSON this plugin could not read.', 0)
    end
    if peek() == '.' then
      i = i + 1
      if not peek():match('%d') then error('Coder returned JSON this plugin could not read.', 0) end
      while peek():match('%d') do i = i + 1 end
    end
    local exp = peek()
    if exp == 'e' or exp == 'E' then
      i = i + 1
      if peek() == '+' or peek() == '-' then i = i + 1 end
      if not peek():match('%d') then error('Coder returned JSON this plugin could not read.', 0) end
      while peek():match('%d') do i = i + 1 end
    end
    return tonumber(text:sub(start, i - 1))
  end

  local function parse_object()
    i = i + 1
    local object = {}
    skip()
    if peek() == '}' then
      i = i + 1
      return object
    end
    while true do
      skip()
      if peek() ~= '"' then error('Coder returned JSON this plugin could not read.', 0) end
      local key = parse_string()
      skip()
      if peek() ~= ':' then error('Coder returned JSON this plugin could not read.', 0) end
      i = i + 1
      object[key] = parse()
      skip()
      local char = peek()
      if char == ',' then
        i = i + 1
      elseif char == '}' then
        i = i + 1
        return object
      else
        error('Coder returned JSON this plugin could not read.', 0)
      end
    end
  end

  local function parse_array()
    i = i + 1
    local list = {}
    skip()
    if peek() == ']' then
      i = i + 1
      return setmetatable(list, { __is_array = true })
    end
    while true do
      list[#list + 1] = parse()
      skip()
      local char = peek()
      if char == ',' then
        i = i + 1
      elseif char == ']' then
        i = i + 1
        return setmetatable(list, { __is_array = true })
      else
        error('Coder returned JSON this plugin could not read.', 0)
      end
    end
  end

  function parse()
    skip()
    local char = peek()
    if char == '"' then return parse_string() end
    if char == '{' then return parse_object() end
    if char == '[' then return parse_array() end
    if char == 't' and text:sub(i, i + 3) == 'true' then
      i = i + 4
      return true
    end
    if char == 'f' and text:sub(i, i + 4) == 'false' then
      i = i + 5
      return false
    end
    if char == 'n' and text:sub(i, i + 3) == 'null' then
      i = i + 4
      return M.null
    end
    if char == '-' or char:match('%d') then return parse_number() end
    error('Coder returned JSON this plugin could not read.', 0)
  end

  local value = parse()
  skip()
  if i <= n then error('Coder returned JSON this plugin could not read.', 0) end
  return value
end

return M
