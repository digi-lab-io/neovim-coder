local M = {}

local counter = 0

local function uv()
  local v = rawget(_G, 'vim')
  if v and v.uv then return v.uv end
  return nil
end

function M.is_windows()
  if package.config:sub(1, 1) == '\\' then return true end
  local lib = uv()
  if lib and lib.os_uname then
    local info = lib.os_uname()
    local name = info and info.sysname or ''
    return name:lower():find('windows', 1, true) ~= nil
  end
  return false
end

function M.quote(value)
  if value:find('\0', 1, true) then error('A path contains a NUL byte.', 0) end
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

function M.dirname(path)
  local dir = path:match('^(.*)[/\\][^/\\]+$')
  if dir == '' then return path:sub(1, 1) == '\\' and '\\' or '/' end
  return dir or '.'
end

function M.random_hex(nbytes)
  local handle = io.open('/dev/urandom', 'rb')
  if handle then
    local data = handle:read(nbytes)
    handle:close()
    if data and #data == nbytes then
      return (data:gsub('.', function(char)
        return string.format('%02x', string.byte(char))
      end))
    end
  end
  counter = counter + 1
  math.randomseed(os.time() % 2147483647 + counter)
  local parts = {}
  for i = 1, nbytes do
    parts[i] = string.format('%02x', math.random(0, 255))
  end
  return table.concat(parts)
end

function M.mktmp(prefix)
  local base = os.getenv('TMPDIR')
  if not base or base == '' then
    base = M.is_windows() and (os.getenv('TEMP') or 'C:/Temp') or '/tmp'
  end
  base = base:gsub('[/\\]+$', '')
  return base .. '/' .. (prefix or 'coder-nvim-') .. M.random_hex(8)
end

local function command_ok(ok)
  return ok == true or ok == 0
end

function M.exec(argv)
  local lib = uv()
  local v = rawget(_G, 'vim')
  if v and v.system then
    local result = v.system(argv, { text = true }):wait()
    return result.code == 0
  end
  local quoted = {}
  for i = 1, #argv do quoted[i] = M.quote(argv[i]) end
  return command_ok(os.execute(table.concat(quoted, ' ')))
end

local function merged_env(opts, current)
  if not opts.env and not opts.unset then return nil end
  local env = {}
  for key, value in pairs(current or {}) do env[key] = value end
  for i = 1, #(opts.unset or {}) do env[opts.unset[i]] = nil end
  for key, value in pairs(opts.env or {}) do env[key] = value end
  return env
end

function M.capture(argv, opts)
  opts = opts or {}
  local v = rawget(_G, 'vim')
  if v and v.system then
    local env
    if v.fn and v.fn.environ then env = merged_env(opts, v.fn.environ()) end
    local result = v.system(argv, {
      text = true,
      stdin = opts.stdin,
      env = env or opts.env,
      cwd = opts.cwd,
    }):wait()
    return result.code or 1, result.stdout or '', result.stderr or ''
  end
  local quoted = {}
  for i = 1, #argv do quoted[i] = M.quote(argv[i]) end
  local prefix = {}
  for i = 1, #(opts.unset or {}) do
    prefix[#prefix + 1] = '-u'
    prefix[#prefix + 1] = M.quote(opts.unset[i])
  end
  for key, value in pairs(opts.env or {}) do
    prefix[#prefix + 1] = M.quote(key) .. '=' .. M.quote(value)
  end
  local env_prefix = #prefix > 0 and ('env ' .. table.concat(prefix, ' ') .. ' ') or ''
  local stdin_path
  if opts.stdin then
    stdin_path = M.mktmp('coder-nvim-in-')
    local handle = assert(io.open(stdin_path, 'wb'))
    assert(handle:write(opts.stdin))
    handle:close()
    M.chmod(stdin_path, 384)
  end
  local out_path = M.mktmp('coder-nvim-out-')
  local err_path = M.mktmp('coder-nvim-err-')
  local command = env_prefix .. table.concat(quoted, ' ')
  if stdin_path then command = command .. ' < ' .. M.quote(stdin_path) end
  command = command .. ' > ' .. M.quote(out_path) .. ' 2> ' .. M.quote(err_path)
  local ok, _, code = os.execute(command)
  local out = M.read(out_path) or ''
  local err = M.read(err_path) or ''
  os.remove(out_path)
  os.remove(err_path)
  if stdin_path then os.remove(stdin_path) end
  local status = 1
  if command_ok(ok) then
    status = 0
  elseif type(code) == 'number' then
    status = code
  end
  return status, out, err
end

function M.read(path)
  local handle, err = io.open(path, 'rb')
  if not handle then return nil, err end
  local data = handle:read('*a')
  handle:close()
  return data
end

function M.write(path, data, mode)
  local handle, err = io.open(path, 'wb')
  if not handle then error(err or 'Could not write a file.', 0) end
  local ok, write_err = handle:write(data)
  handle:close()
  if not ok then error(write_err or 'Could not write a file.', 0) end
  if mode then M.chmod(path, mode) end
end

function M.write_private(path, data)
  M.mkdir_p(M.dirname(path), 448)
  local tmp = path .. '.tmp-' .. M.random_hex(8)
  M.write(tmp, data, 384)
  M.rename(tmp, path)
  M.chmod(path, 384)
end

function M.rename(from, to)
  local lib = uv()
  if lib then
    local ok, err = lib.fs_rename(from, to)
    if ok then return end
    os.remove(to)
    ok, err = lib.fs_rename(from, to)
    if not ok then error(err or 'Could not replace a file.', 0) end
    return
  end
  local ok, err = os.rename(from, to)
  if ok then return end
  os.remove(to)
  ok, err = os.rename(from, to)
  if not ok then error(err or 'Could not replace a file.', 0) end
end

function M.chmod(path, mode)
  local lib = uv()
  if lib and lib.fs_chmod then
    lib.fs_chmod(path, mode)
  elseif not M.is_windows() then
    os.execute('chmod ' .. string.format('%o', mode) .. ' ' .. M.quote(path))
  end
end

function M.mkdir_p(path, mode)
  if path == '' or path == '.' then return end
  local lib = uv()
  if lib and lib.fs_mkdir then
    local acc = ''
    local absolute = path:sub(1, 1) == '/' or path:sub(1, 1) == '\\'
    local parts = {}
    for part in path:gmatch('[^/\\]+') do parts[#parts + 1] = part end
    for i = 1, #parts do
      if i == 1 and not absolute then
        acc = parts[i]
      elseif acc == '' then
        acc = '/' .. parts[i]
      else
        acc = acc .. '/' .. parts[i]
      end
      lib.fs_mkdir(acc, mode or 448)
    end
  else
    M.exec({ 'mkdir', '-p', path })
  end
  if mode then M.chmod(path, mode) end
end

function M.exists(path)
  local lib = uv()
  if lib and lib.fs_stat then return lib.fs_stat(path) ~= nil end
  return command_ok(os.execute('test -e ' .. M.quote(path)))
end

function M.rm(path)
  os.remove(path)
end

function M.rm_rf(path)
  if type(path) ~= 'string' or #path < 2 then return false end
  if path == '/' or path == '\\' or path == '.' or path == '..' then return false end
  local home = os.getenv('HOME')
  if home and path == home then return false end
  if not M.exists(path) then return true end
  local v = rawget(_G, 'vim')
  if v and v.fs and v.fs.rm then
    return (pcall(v.fs.rm, path, { recursive = true, force = true }))
  end
  if M.is_windows() then
    return command_ok(os.execute('rmdir /s /q ' .. M.quote(path)))
  end
  return command_ok(os.execute('rm -rf ' .. M.quote(path)))
end

function M.list(path)
  local names = {}
  local lib = uv()
  if lib and lib.fs_scandir then
    local handle = lib.fs_scandir(path)
    if not handle then return names end
    while true do
      local name = lib.fs_scandir_next(handle)
      if not name then break end
      names[#names + 1] = name
    end
    return names
  end
  -- CLICOLOR_FORCE makes macOS ls wrap names in color codes even through a pipe.
  local handle = io.popen('env -u CLICOLOR -u CLICOLOR_FORCE -u LS_COLORS -u LSCOLORS ls -1A ' .. M.quote(path))
  if not handle then return names end
  for line in handle:lines() do
    if line ~= '' then names[#names + 1] = line end
  end
  handle:close()
  return names
end

function M.mode(path)
  local lib = uv()
  if lib and lib.fs_stat then
    local stat = lib.fs_stat(path)
    if not stat or not stat.mode then return nil end
    return stat.mode % 512
  end
  local code, out = M.capture({ 'stat', '-f', '%Lp', path })
  if code ~= 0 then code, out = M.capture({ 'stat', '-c', '%a', path }) end
  if code ~= 0 then return nil end
  local digits = out:match('(%d+)')
  if not digits then return nil end
  return tonumber(digits, 8)
end

return M
