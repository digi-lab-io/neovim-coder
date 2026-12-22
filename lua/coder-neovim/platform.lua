local M = {}

local MIN = { 2, 29, 0 }

local function uname()
  local v = rawget(_G, 'vim')
  if v and v.uv and v.uv.os_uname then
    local info = v.uv.os_uname()
    return info.sysname or '', info.machine or ''
  end
  local function read(flag)
    local handle = io.popen('uname ' .. flag)
    if not handle then return '' end
    local line = handle:read('*l') or ''
    handle:close()
    return line
  end
  return read('-s'), read('-m')
end

function M.goos(system)
  system = (system or ''):lower()
  if system:find('windows', 1, true) then return 'windows' end
  if system == 'darwin' or system == 'macos' then return 'darwin' end
  return system
end

function M.goarch(machine)
  machine = (machine or ''):lower()
  if machine == 'x86_64' or machine == 'amd64' or machine == 'x64' then return 'amd64' end
  if machine == 'aarch64' or machine == 'arm64' then return 'arm64' end
  if machine == 'arm' or machine:find('armv7', 1, true) then return 'armv7' end
  return machine
end

function M.binary_name(system, machine)
  if not system or not machine then
    local sys, arch = uname()
    system = system or sys
    machine = machine or arch
  end
  local os_name = M.goos(system)
  local arch_name = M.goarch(machine)
  local suffix = os_name == 'windows' and '.exe' or ''
  return 'coder-' .. os_name .. '-' .. arch_name .. suffix
end

function M.triple(raw)
  if type(raw) ~= 'string' then return nil end
  local major, minor, patch = raw:match('v?(%d+)%.(%d+)%.(%d+)')
  if not major then return nil end
  return { tonumber(major), tonumber(minor), tonumber(patch) }
end

function M.triple_text(raw)
  local version = M.triple(raw)
  if not version then return nil end
  return version[1] .. '.' .. version[2] .. '.' .. version[3]
end

function M.same_triple(left, right)
  local a = M.triple(left)
  local b = M.triple(right)
  return a ~= nil and b ~= nil and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end

function M.version_at_least(raw, minimum)
  minimum = minimum or MIN
  local version = M.triple(raw)
  if not version then return false end
  for i = 1, 3 do
    if version[i] > minimum[i] then return true end
    if version[i] < minimum[i] then return false end
  end
  return true
end

return M
