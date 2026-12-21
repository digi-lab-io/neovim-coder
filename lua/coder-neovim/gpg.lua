local fs = require('coder-neovim.fs')

local M = {}

-- A pure-Lua OpenPGP verifier would be a new dependency. gpg checks the bytes.
function M.release_key_path()
  local source = debug.getinfo(1, 'S').source
  if source:sub(1, 1) == '@' then source = source:sub(2) end
  local root = source:match('^(.*)[/\\]lua[/\\]coder%-neovim[/\\]gpg%.lua$')
  if not root or root == '' then
    error('Could not read the Coder release signing key.', 0)
  end
  local sep = source:find('\\', 1, true) and '\\' or '/'
  return root .. sep .. 'keys' .. sep .. 'coder-release.asc'
end

--- GnuPG's agent socket must fit in a Unix sockaddr. macOS TMPDIR is too long.
local function gpg_home()
  local base = fs.is_windows() and (os.getenv('TEMP') or 'C:/Temp') or '/tmp'
  base = base:gsub('[/\\]+$', '')
  local dir = base .. '/cng-' .. fs.random_hex(6)
  if #dir + #'/S.gpg-agent.browser' > 100 then
    error('Could not create a GnuPG home for the CLI signature check.', 0)
  end
  fs.mkdir_p(dir, 448)
  return dir
end

function M.verify_bytes(bytes, armored, key_file)
  key_file = key_file or M.release_key_path()
  if not fs.exists(key_file) then
    error('Could not read the Coder release signing key.', 0)
  end
  local dir = gpg_home()
  local gnupg = dir
  local payload = dir .. '/payload'
  local signature = dir .. '/payload.asc'
  fs.write(payload, bytes)
  fs.write(signature, armored)
  local function finish()
    fs.capture({ 'gpgconf', '--homedir', gnupg, '--kill', 'gpg-agent' })
    fs.rm_rf(dir)
  end
  local gpg_call = { env = { GNUPGHOME = gnupg }, unset = { 'GPG_AGENT_INFO' } }
  local code, out, err = fs.capture({
    'gpg', '--batch', '--yes', '--no-tty', '--no-default-keyring',
    '--homedir', gnupg, '--import', key_file,
  }, gpg_call)
  if code ~= 0 then
    finish()
    error('Could not read the Coder release signing key.', 0)
  end
  -- A fresh homedir does not trust the imported key. trust-model always
  -- accepts that key while GOODSIG or VALIDSIG still has to be present.
  code, out, err = fs.capture({
    'gpg', '--batch', '--no-tty', '--no-default-keyring', '--trust-model', 'always',
    '--status-fd', '1', '--homedir', gnupg,
    '--verify', signature, payload,
  }, gpg_call)
  finish()
  local status = (out or '') .. '\n' .. (err or '')
  if code == 0 and (status:find('[GNUPG:] GOODSIG ', 1, true) or status:find('[GNUPG:] VALIDSIG ', 1, true)) then
    return
  end
  error('The CLI signature does not match the Coder release key. The binary was not kept.', 0)
end

return M
