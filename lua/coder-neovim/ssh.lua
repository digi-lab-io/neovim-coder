local fs = require('coder-neovim.fs')
local url = require('coder-neovim.url')

local M = {}

local ALIAS = '^[%w_%.:%-]+$'

local function fail(message)
  error(message, 0)
end

function M.quote_arg(value)
  local normalized = value:gsub('\\', '/')
  if normalized:find('[\r\n%z"]') then
    fail('A path contains a character SSH cannot quote.')
  end
  return '"' .. normalized .. '"'
end

function M.known_hosts_file(windows)
  if windows == nil then windows = fs.is_windows() end
  return windows and 'NUL' or '/dev/null'
end

function M.host_names(safe_host, username, workspace)
  if not safe_host:match(ALIAS) then
    fail('This deployment cannot be used as an SSH host.')
  end
  local owner = url.label(username, 'owner name')
  local name = url.label(workspace, 'workspace name')
  local prefix = 'coder-nvim.' .. safe_host .. '--'
  local alias = prefix .. owner .. '--' .. name
  if not alias:match(ALIAS) or alias:find('[%*%?!]') then
    fail('The SSH host name contains a character OpenSSH would treat as a pattern.')
  end
  return { alias = alias, prefix = prefix }
end

--- Same coder ssh --stdio flags as the VS Code extension. The app name is neovim.
function M.proxy_command(input)
  if not input.host_prefix:match(ALIAS) then
    fail('The SSH host prefix is not safe to write.')
  end
  return table.concat({
    M.quote_arg(input.binary_path),
    '--global-config',
    M.quote_arg(input.config_dir),
    'ssh',
    '--stdio',
    '--usage-app=neovim',
    '--disable-autostart',
    '--network-info-dir',
    M.quote_arg(input.network_dir),
    '--ssh-host-prefix',
    input.host_prefix,
    '%h',
  }, ' ')
end

local function check_name(name)
  if type(name) ~= 'string' or not name:match(ALIAS) or name:find('[%*%?!]') then
    fail('The SSH host name contains a character OpenSSH would treat as a pattern.')
  end
end

--- `aliases` go on the Host line (what Orca and ssh show). `host_name` is the long
--- coder-nvim.<deployment>--<owner>--<workspace> name the Coder CLI resolves through %h.
function M.host_block(input)
  if #input.aliases == 0 then fail('The SSH host has no name.') end
  for i = 1, #input.aliases do check_name(input.aliases[i]) end
  check_name(input.host_name)
  if input.proxy:find('[\r\n%z]') then
    fail('The ProxyCommand contains a newline.')
  end
  local options = {
    ConnectTimeout = '0',
    HostName = input.host_name,
    LogLevel = 'ERROR',
    PermitLocalCommand = 'no',
    ProxyCommand = input.proxy,
    SendEnv = 'CODER_SSH_SESSION_TYPE',
    ServerAliveCountMax = '3',
    ServerAliveInterval = '10',
    StrictHostKeyChecking = 'no',
    UserKnownHostsFile = M.known_hosts_file(input.windows),
  }
  local keys = {}
  for key in pairs(options) do keys[#keys + 1] = key end
  table.sort(keys)
  local lines = { 'Host ' .. table.concat(input.aliases, ' ') }
  for i = 1, #keys do
    lines[#lines + 1] = '  ' .. keys[i] .. ' ' .. options[keys[i]]
  end
  return table.concat(lines, '\n')
end

function M.markers(alias)
  if not alias:match(ALIAS) then fail('The SSH host name is not safe to mark.') end
  return {
    start = '# --- START CODER NVIM ' .. alias .. ' ---',
    finish = '# --- END CODER NVIM ' .. alias .. ' ---',
  }
end

local function lines_of(raw)
  local lines = {}
  local text = raw:gsub('\r\n', '\n'):gsub('\r', '\n')
  if text == '' then return lines end
  for line in (text .. '\n'):gmatch('(.-)\n') do
    lines[#lines + 1] = line
  end
  if lines[#lines] == '' then lines[#lines] = nil end
  return lines
end

function M.upsert(raw, alias, block)
  local markers = M.markers(alias)
  local wrapped = markers.start .. '\n' .. block .. '\n' .. markers.finish
  local lines = lines_of(raw or '')
  local start_at
  for i = 1, #lines do
    if lines[i] == markers.start then
      start_at = i
      break
    end
  end
  if not start_at then
    local trimmed = (raw or ''):gsub('%s*$', '')
    if trimmed == '' then return wrapped .. '\n' end
    return trimmed .. '\n\n' .. wrapped .. '\n'
  end
  local end_at = #lines
  for i = start_at + 1, #lines do
    if lines[i] == markers.finish then
      end_at = i
      break
    end
  end
  local next_lines = {}
  for i = 1, start_at - 1 do next_lines[#next_lines + 1] = lines[i] end
  for line in (wrapped .. '\n'):gmatch('(.-)\n') do
    next_lines[#next_lines + 1] = line
  end
  for i = end_at + 1, #lines do next_lines[#next_lines + 1] = lines[i] end
  return table.concat(next_lines, '\n'):gsub('%s*$', '') .. '\n'
end

function M.remove_prefix(raw, host_prefix)
  if not host_prefix:match(ALIAS) then return raw or '' end
  local start_prefix = '# --- START CODER NVIM ' .. host_prefix
  local lines = lines_of(raw or '')
  local kept = {}
  local skipping = false
  for i = 1, #lines do
    local line = lines[i]
    if not skipping and line:sub(1, #start_prefix) == start_prefix then
      skipping = true
    elseif skipping then
      if line:sub(1, #'# --- END CODER NVIM ') == '# --- END CODER NVIM ' then
        skipping = false
      end
    else
      kept[#kept + 1] = line
    end
  end
  return table.concat(kept, '\n'):gsub('\n\n\n+', '\n\n')
end

--- Host line names of the marked block for host_name, and every other Host name (lowercased).
function M.host_line_names(raw, host_name)
  local markers = M.markers(host_name)
  local own, taken, inside = {}, {}, false
  for _, line in ipairs(lines_of(raw or '')) do
    if line == markers.start then inside = true elseif line == markers.finish then inside = false end
    local rest = line:match('^%s*[Hh][Oo][Ss][Tt]%s+(.+)$')
    if rest then
      for name in rest:gmatch('%S+') do
        if inside then own[#own + 1] = name else taken[name:lower()] = true end
      end
    end
  end
  return own, taken
end

--- A short Host name: coder-<workspace>, then coder-<owner>-<workspace>, then with the
--- deployment added, and the long name only if all of those are taken by other entries.
--- A block written before short names existed keeps its long name as a second name, so
--- Orca SSH targets imported under it keep connecting.
function M.choose_aliases(raw, input)
  local own, taken = M.host_line_names(raw, input.host_name)
  local deployment = input.safe_host:gsub('[_:]+', '-'):gsub('%-+$', '')
  local candidates = {
    'coder-' .. input.workspace,
    'coder-' .. input.owner .. '-' .. input.workspace,
    'coder-' .. input.owner .. '-' .. input.workspace .. '-' .. deployment,
  }
  local function candidate(name)
    for i = 1, #candidates do if candidates[i] == name then return true end end
    return false
  end
  local short, keep_long = nil, false
  for i = 1, #own do
    if own[i] == input.host_name then keep_long = true
    elseif not short and candidate(own[i]) and not taken[own[i]:lower()] then short = own[i] end
  end
  if not short then
    for i = 1, #candidates do
      if candidates[i]:match(ALIAS) and not taken[candidates[i]:lower()] then
        short = candidates[i]
        break
      end
    end
  end
  if not short then return { input.host_name } end
  if keep_long then return { short, input.host_name } end
  return { short }
end

local function file_mode(path)
  return fs.mode(path) or 384
end

function M.write_host(config_path, alias, block)
  local raw = fs.read(config_path) or ''
  local next_text = M.upsert(raw, alias, block)
  fs.mkdir_p(fs.dirname(config_path), 448)
  local mode = fs.exists(config_path) and file_mode(config_path) or 384
  local tmp = config_path .. '.coder-nvim-tmp-' .. fs.random_hex(4)
  fs.write(tmp, next_text, mode)
  local ok, err = pcall(fs.rename, tmp, config_path)
  if not ok then
    fs.rm(tmp)
    error(err, 0)
  end
  fs.chmod(config_path, mode)
end

function M.strip_hosts(config_path, host_prefix)
  local raw = fs.read(config_path)
  if not raw then return end
  local next_text = M.remove_prefix(raw, host_prefix)
  if next_text == raw then return end
  fs.mkdir_p(fs.dirname(config_path), 448)
  local mode = file_mode(config_path)
  local tmp = config_path .. '.coder-nvim-tmp-' .. fs.random_hex(4)
  fs.write(tmp, next_text, mode)
  local ok, err = pcall(fs.rename, tmp, config_path)
  if not ok then
    fs.rm(tmp)
    error(err, 0)
  end
  fs.chmod(config_path, mode)
end

return M
