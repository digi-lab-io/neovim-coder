local fs = require('coder-neovim.fs')

local M = {}

function M.data_root()
  local override = os.getenv('CODER_NVIM_DATA_DIR')
  if override and override ~= '' then return override end
  local v = rawget(_G, 'vim')
  if not v or not v.fn or not v.fn.stdpath then
    error('Neovim did not provide a data directory.', 0)
  end
  return v.fn.stdpath('data') .. '/coder-neovim'
end

function M.deployment(root, safe_host, bin_name)
  return {
    binary = root .. '/bin/' .. safe_host .. '/' .. bin_name,
    config_dir = root .. '/cli/' .. safe_host,
    network_dir = root .. '/net',
  }
end

function M.token_file(root, safe_host)
  return root .. '/tokens/' .. safe_host
end

function M.ssh_config_path()
  local override = os.getenv('CODER_NVIM_SSH_CONFIG')
  if override and override ~= '' then return override end
  if fs.is_windows() then
    local home = os.getenv('USERPROFILE')
    if not home or home == '' then error('USERPROFILE is not set.', 0) end
    return home .. '\\.ssh\\config'
  end
  local home = os.getenv('HOME')
  if not home or home == '' then error('HOME is not set.', 0) end
  return home .. '/.ssh/config'
end

return M
