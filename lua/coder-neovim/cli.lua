local api = require('coder-neovim.api')
local fs = require('coder-neovim.fs')
local gpg = require('coder-neovim.gpg')
local paths = require('coder-neovim.paths')
local platform = require('coder-neovim.platform')
local redact = require('coder-neovim.redact')
local sha1 = require('coder-neovim.sha1')
local workspaces = require('coder-neovim.workspaces')

local M = {}

local MAX_BYTES = 200 * 1024 * 1024

function M.login_args(config_dir, deployment_url)
  return {
    '--global-config', config_dir,
    'login', '--use-token-as-session', deployment_url,
  }
end

function M.base_env(source, extra)
  local env = {}
  for key, value in pairs(source or {}) do
    if type(key) == 'string' and type(value) == 'string'
      and key ~= 'CODER_SESSION_TOKEN' and key ~= 'CODER_SESSION_TOKEN_FILE' then
      env[key] = value
    end
  end
  for key, value in pairs(extra or {}) do
    if type(key) == 'string' and type(value) == 'string' then env[key] = value end
  end
  return env
end

function M.current_env()
  local v = rawget(_G, 'vim')
  if v and v.fn and v.fn.environ then return v.fn.environ() end
  return {}
end

local function detail_of(err)
  if type(err) == 'table' then return err.stderr or err.stdout or '' end
  if type(err) == 'string' then return err end
  return ''
end

local function default_run(bin, args, env)
  local v = rawget(_G, 'vim')
  if not v or not v.system then error('Neovim is required to run the Coder CLI.', 0) end
  local argv = { bin }
  for i = 1, #args do argv[#argv + 1] = args[i] end
  local result = v.system(argv, { text = true, env = env }):wait()
  if result.code ~= 0 then
    error({ stdout = result.stdout or '', stderr = result.stderr or '' })
  end
  return { stdout = result.stdout or '', stderr = result.stderr or '' }
end

local function default_verify(bytes, signature)
  gpg.verify_bytes(bytes, signature, gpg.release_key_path())
end

function M.login(opts)
  local run = opts.run or default_run
  local env = M.base_env(opts.environ or M.current_env(), { CODER_SESSION_TOKEN = opts.token })
  local ok, result = pcall(run, opts.bin, M.login_args(opts.config_dir, opts.url), env)
  if not ok then
    local detail = redact.redact_truncate(detail_of(result), opts.token, 400)
    error(('Could not store the CLI session. %s'):format(detail), 0)
  end
end

function M.etag(bytes)
  local hex = sha1.hex(bytes)
  if not hex then return nil end
  return '"' .. hex .. '"'
end

local function read_cli_version(bin, run)
  local dir = fs.mktmp('coder-nvim-version-')
  fs.mkdir_p(dir, 448)
  local ok, result = pcall(run, bin, { '--global-config', dir, 'version' }, M.base_env(M.current_env()))
  fs.rm_rf(dir)
  if not ok then error(result, 0) end
  return (result.stdout or '') .. '\n' .. (result.stderr or '')
end

local function fetch_signature(opts, name, server_version)
  local accept = { Accept = 'application/pgp-signature, text/plain;q=0.9, */*;q=0.1' }
  local first = api.request(opts.origin .. '/bin/' .. name .. '.v2.asc', {
    origin = opts.origin,
    token = opts.token,
    headers = accept,
    fetch = opts.fetch,
    max_bytes = 1024 * 1024,
  })
  if first.status == 200 then return first.body or '' end
  if first.status ~= 404 then
    error('Could not download the CLI signature (' .. tostring(first.status) .. '). The binary was not kept.', 0)
  end
  local triple = platform.triple_text(server_version)
  if not triple then error('Coder did not report a numeric version.', 0) end
  local fallback = 'https://releases.coder.com/coder-cli/' .. triple .. '/' .. name .. '.v2.asc'
  local second = api.request(fallback, {
    origin = opts.origin,
    token = opts.token,
    headers = accept,
    fetch = opts.fetch,
    max_bytes = 1024 * 1024,
  })
  if second.status ~= 200 then
    error('Coder did not publish a signature for this CLI (' .. tostring(second.status) .. '). The binary was not kept.', 0)
  end
  return second.body or ''
end

local function install_verified(binary_path, bytes, signature, verify)
  fs.mkdir_p(fs.dirname(binary_path), 448)
  local tmp = binary_path .. '.download-' .. fs.random_hex(8)
  fs.write(tmp, bytes, 493)
  local ok, err = pcall(verify, bytes, signature)
  if not ok then
    fs.rm(tmp)
    local message = detail_of(err)
    if message == '' or (not message:find('signature', 1, true) and not message:find('verified CLI', 1, true)) then
      message = 'The CLI signature does not match the Coder release key. The binary was not kept.'
    end
    error(message, 0)
  end
  local renamed, rename_err = pcall(fs.rename, tmp, binary_path)
  if not renamed then
    fs.rm(tmp)
    error(rename_err or 'Could not save the verified CLI binary.', 0)
  end
  fs.chmod(binary_path, 493)
  fs.write(binary_path .. '.v2.asc', signature, 420)
end

--- A `.verified` version stamp is not proof. The bytes have to match a signature.
function M.ensure(opts)
  local name = platform.binary_name()
  local bin_paths = paths.deployment(opts.data_dir, opts.safe_host, name)
  fs.mkdir_p(fs.dirname(bin_paths.binary), 448)
  fs.mkdir_p(bin_paths.config_dir, 448)
  fs.mkdir_p(bin_paths.network_dir, 448)

  local server_version = workspaces.build_version(opts.origin, opts.token, { fetch = opts.fetch })
  if not platform.version_at_least(server_version) then
    error(redact.redact(
      'This plugin needs Coder 2.29.0 or newer. The deployment reported ' .. server_version .. '.',
      opts.token
    ), 0)
  end
  local wanted = platform.triple_text(server_version)
  if not wanted then error('Coder did not report a numeric version.', 0) end

  local run = opts.run or default_run
  local verify = opts.verify or default_verify
  local marker = bin_paths.binary .. '.verified'
  local function drop()
    fs.rm(bin_paths.binary)
    fs.rm(marker)
    fs.rm(bin_paths.binary .. '.v2.asc')
  end

  local existing = fs.read(bin_paths.binary)
  if existing then
    local saved = fs.read(bin_paths.binary .. '.v2.asc')
    local trusted = false
    if saved and saved ~= '' then trusted = pcall(verify, existing, saved) end
    if not trusted then
      drop()
      existing = nil
    end
  end

  local local_version = ''
  if existing then
    local ok, reported = pcall(read_cli_version, bin_paths.binary, run)
    if ok then local_version = reported end
  end
  if existing and platform.same_triple(local_version, server_version) then
    fs.write(marker, wanted, 420)
    return bin_paths
  end

  local function accept(bytes)
    if opts.on_progress then opts.on_progress('verify') end
    local signature = fetch_signature(opts, name, server_version)
    install_verified(bin_paths.binary, bytes, signature, verify)
  end

  if opts.on_progress then opts.on_progress('download') end
  local headers = { Accept = 'application/octet-stream' }
  if existing then
    local tag = M.etag(existing)
    if tag then headers['If-None-Match'] = tag end
  end
  local response = api.request(opts.origin .. '/bin/' .. name, {
    origin = opts.origin,
    token = opts.token,
    headers = headers,
    fetch = opts.fetch,
    max_bytes = MAX_BYTES,
  })
  if response.status == 304 then
    if not existing then error('Coder said the CLI was unchanged, but no copy is stored.', 0) end
    local ok, err = pcall(accept, existing)
    if not ok then
      drop()
      error(err, 0)
    end
  elseif response.status == 404 then
    error('Coder has no CLI binary named ' .. name .. ' for this computer.', 0)
  elseif response.status ~= 200 then
    error('Could not download the Coder CLI (' .. tostring(response.status) .. ').', 0)
  else
    local bytes = response.body or ''
    if #bytes == 0 or #bytes > MAX_BYTES then
      error('The Coder CLI download was empty or larger than 200 MiB.', 0)
    end
    accept(bytes)
  end

  local ok, reported = pcall(read_cli_version, bin_paths.binary, run)
  if not ok then
    drop()
    error('The downloaded file does not run as the Coder CLI.', 0)
  end
  if not platform.same_triple(reported, server_version) then
    drop()
    error('The downloaded CLI version does not match the deployment.', 0)
  end
  fs.write(marker, wanted, 420)
  return bin_paths
end

--- Ends the stored session on the server, if there is one. Returns a warning, or nil when it
--- ended or was already invalid. `opts`: root, safe_host, url, and fetch for tests.
function M.end_server_session(opts)
  local store = require('coder-neovim.store')
  local token = store.read_token(opts.root, opts.safe_host)
  if not token then return nil end
  local ended, reason = api.end_session(opts.url, token, { fetch = opts.fetch })
  token = nil
  if ended then return nil end
  local host = opts.url:match('^https?://([^/]+)') or opts.safe_host
  return api.session_left_open(host, reason)
end

--- Sign out: end the session on the server first, then always delete the saved token and the
--- CLI config directory with the CLI's copy, even when the server could not be reached.
function M.forget(opts)
  local store = require('coder-neovim.store')
  local warning = M.end_server_session(opts)
  store.delete_token(opts.root, opts.safe_host)
  store.set_username(opts.root, opts.safe_host, '')
  local bin_paths = paths.deployment(opts.root, opts.safe_host, platform.binary_name())
  if not fs.rm_rf(bin_paths.config_dir) then
    warning = warning or 'Signed out, but the CLI config directory with its copy of the token could not be removed.'
  end
  return warning
end

return M
