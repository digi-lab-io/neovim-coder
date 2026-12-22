local cli = require('coder-neovim.cli')
local fs = require('coder-neovim.fs')
local paths = require('coder-neovim.paths')
local redact = require('coder-neovim.redact')
local ssh = require('coder-neovim.ssh')
local store = require('coder-neovim.store')
local url = require('coder-neovim.url')
local workspaces = require('coder-neovim.workspaces')

local M = {}

local function root()
  return paths.data_root()
end

local function notify(text, token, error_level)
  local v = rawget(_G, 'vim')
  local message = redact.redact(text or '', token or '')
  if token and token ~= '' and message:find(token, 1, true) then
    message = redact.redact(message, token)
  end
  local level = vim.log.levels.INFO
  if error_level then level = vim.log.levels.ERROR end
  v.notify(message, level)
end

local function fail(err, token)
  local text = type(err) == 'string' and err or 'Something went wrong.'
  notify(text, token, true)
end

local function with_deployment(continue)
  local ok, list = pcall(store.list, root())
  if not ok then
    fail(list)
    return
  end
  if #list == 0 then
    notify('Add a deployment with :CoderAddDeployment.')
    return
  end
  local function chosen(deployment)
    store.choose(root(), deployment.safe_host)
    continue(deployment)
  end
  if #list == 1 then
    chosen(list[1])
    return
  end
  vim.ui.select(list, {
    prompt = 'Coder deployment',
    format_item = function(item)
      local who = item.username ~= '' and item.username or 'signed out'
      return item.url .. ' (' .. who .. ')'
    end,
  }, function(deployment)
    if not deployment then return end
    chosen(deployment)
  end)
end

local function require_token(deployment)
  local token = store.read_token(root(), deployment.safe_host)
  if not token then
    notify('Sign in before continuing.')
    return nil
  end
  return token
end

function M.add_deployment()
  vim.ui.input({ prompt = 'Coder deployment URL: ' }, function(value)
    if not value or value == '' then return end
    local ok, parsed = pcall(url.parse, value)
    if not ok then
      fail(parsed)
      return
    end
    local saved, err = pcall(store.add, root(), parsed)
    if not saved then
      fail(err)
      return
    end
    store.choose(root(), parsed.safe_host)
    notify('Added ' .. parsed.origin .. '.')
  end)
end

function M.sign_in()
  with_deployment(function(deployment)
    local page = deployment.url .. '/cli-auth'
    local opened = false
    if vim.ui.open then opened = pcall(vim.ui.open, page) end
    if opened then
      notify('Paste the session token from the browser.')
    else
      notify('Open this page and paste the session token: ' .. page)
    end
    local typed = vim.fn.inputsecret('Session token: ')
    if not typed or typed == '' then return end
    store.note(deployment.safe_host, typed)
    local token, err = nil, nil
    local saved
    saved, err = pcall(store.save_pending, root(), deployment.safe_host)
    typed = nil
    if not saved then
      fail(err)
      return
    end
    token = err
    local user_ok, username = pcall(workspaces.current_user, deployment.url, token)
    if not user_ok then
      store.delete_token(root(), deployment.safe_host)
      fail(username, token)
      token = nil
      return
    end
    store.set_username(root(), deployment.safe_host, username)
    token = nil
    notify('Signed in as ' .. username .. '.')
  end)
end

function M.sign_out()
  with_deployment(function(deployment)
    local answer = vim.fn.confirm('Sign out of ' .. deployment.url .. '?', '&Yes\n&No', 2)
    if answer ~= 1 then return end
    local ok, warning = pcall(cli.forget, { root = root(), safe_host = deployment.safe_host, url = deployment.url })
    if not ok then
      fail(warning)
      return
    end
    if warning then notify(warning, nil, true) end
    notify('Signed out of ' .. deployment.url .. '.')
  end)
end

local function pick_workspace(deployment, token, prompt, continue)
  local ok, list = pcall(workspaces.list, deployment.url, token)
  if not ok then
    fail(list, token)
    return
  end
  if #list == 0 then
    notify('This deployment has no workspaces.')
    return
  end
  vim.ui.select(list, {
    prompt = prompt,
    format_item = function(item)
      return item.owner .. '/' .. item.name .. ' (' .. item.status .. ')'
    end,
  }, function(workspace)
    if not workspace then return end
    continue(workspace)
  end)
end

function M.workspaces()
  with_deployment(function(deployment)
    local token = require_token(deployment)
    if not token then return end
    pick_workspace(deployment, token, 'Workspaces', function(workspace)
      notify(workspace.owner .. '/' .. workspace.name .. ' is ' .. workspace.status .. '.')
    end)
  end)
end

function M.start_workspace()
  with_deployment(function(deployment)
    local token = require_token(deployment)
    if not token then return end
    pick_workspace(deployment, token, 'Start a workspace', function(workspace)
      notify('Starting ' .. workspace.name .. '.')
      local ok, status = pcall(workspaces.start, deployment.url, token, workspace.id)
      token = nil
      if not ok then
        fail(status)
        return
      end
      notify(workspace.name .. ' is ' .. status .. '.')
    end)
  end)
end

function M.register()
  with_deployment(function(deployment)
    local token = require_token(deployment)
    if not token then return end
    pick_workspace(deployment, token, 'Register an SSH host', function(workspace)
      if workspace.status ~= 'running' then
        notify('Start the workspace before registering an SSH host.', nil, true)
        return
      end
      local ok, bin_paths = pcall(cli.ensure, {
        data_dir = root(),
        safe_host = deployment.safe_host,
        origin = deployment.url,
        token = token,
        on_progress = function(phase)
          if phase == 'download' then notify('Downloading the Coder CLI.') end
          if phase == 'verify' then notify('Checking the Coder CLI signature.') end
        end,
      })
      if not ok then
        fail(bin_paths, token)
        return
      end
      local logged, login_err = pcall(cli.login, {
        bin = bin_paths.binary,
        config_dir = bin_paths.config_dir,
        url = deployment.url,
        token = token,
      })
      if not logged then
        fail(login_err, token)
        return
      end
      local names_ok, names = pcall(ssh.host_names, deployment.safe_host, workspace.owner, workspace.name)
      if not names_ok then
        fail(names, token)
        return
      end
      local proxy = ssh.proxy_command({
        binary_path = bin_paths.binary,
        config_dir = bin_paths.config_dir,
        network_dir = bin_paths.network_dir,
        host_prefix = names.prefix,
      })
      local config_path = paths.ssh_config_path()
      local aliases = ssh.choose_aliases(fs.read(config_path) or '', {
        host_name = names.alias,
        owner = workspace.owner,
        workspace = workspace.name,
        safe_host = deployment.safe_host,
      })
      local block = ssh.host_block({ aliases = aliases, host_name = names.alias, proxy = proxy })
      if block:find(token, 1, true) or proxy:find(token, 1, true) then
        fail('Refusing to write the session token into the SSH config.', token)
        return
      end
      local wrote, write_err = pcall(ssh.write_host, config_path, names.alias, block)
      token = nil
      if not wrote then
        fail(write_err)
        return
      end
      local written = fs.read(config_path) or ''
      if store.read_token(root(), deployment.safe_host)
        and written:find(store.read_token(root(), deployment.safe_host), 1, true) then
        fail('Refusing to leave the session token in the SSH config.')
        return
      end
      notify('Registered ' .. aliases[1] .. '. Connect with ssh ' .. aliases[1] .. '.')
    end)
  end)
end

function M.remove_deployment()
  with_deployment(function(deployment)
    local answer = vim.fn.confirm('Remove ' .. deployment.url .. '?', '&Yes\n&No', 2)
    if answer ~= 1 then return end
    -- End the session on the server first; local data goes either way.
    local _, warning = pcall(cli.end_server_session, { root = root(), safe_host = deployment.safe_host, url = deployment.url })
    local prefix = 'coder-nvim.' .. deployment.safe_host .. '--'
    local stripped = pcall(ssh.strip_hosts, paths.ssh_config_path(), prefix)
    local bin_paths = paths.deployment(root(), deployment.safe_host, require('coder-neovim.platform').binary_name())
    fs.rm_rf(fs.dirname(bin_paths.binary))
    fs.rm_rf(bin_paths.config_dir)
    local removed, err = pcall(store.remove, root(), deployment.safe_host)
    if not removed then
      fail(err)
      return
    end
    if type(warning) == 'string' then notify(warning, nil, true) end
    if not stripped then
      notify('The deployment was removed, but its SSH host block is still in the SSH config.', nil, true)
      return
    end
    notify('Removed ' .. deployment.url .. '.')
  end)
end

function M.register_commands()
  local commands = {
    { 'CoderAddDeployment', M.add_deployment, 'Add a Coder deployment URL' },
    { 'CoderSignIn', M.sign_in, 'Paste a session token for the selected deployment' },
    { 'CoderSignOut', M.sign_out, 'Sign out and delete that deployment CLI session' },
    { 'CoderWorkspaces', M.workspaces, 'List workspaces on the selected deployment' },
    { 'CoderStartWorkspace', M.start_workspace, 'Start a stopped workspace' },
    { 'CoderRegisterHost', M.register, 'Register one running workspace as an SSH host' },
    { 'CoderRemoveDeployment', M.remove_deployment, 'Remove a deployment, its token, and its SSH host' },
  }
  for i = 1, #commands do
    local name, run, desc = commands[i][1], commands[i][2], commands[i][3]
    vim.api.nvim_create_user_command(name, function()
      local ok, err = pcall(run)
      if not ok then fail(err) end
    end, { desc = desc })
  end
end

return M
