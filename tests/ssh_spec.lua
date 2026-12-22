local fs = require('coder-neovim.fs')
local ssh = require('coder-neovim.ssh')
local store = require('coder-neovim.store')
local url = require('coder-neovim.url')

local token = 'super-secret-token'

local function with_dir(fn)
  local dir = fs.mktmp('coder-nvim-ssh-')
  fs.mkdir_p(dir, 448)
  local ok, err = xpcall(function()
    fn(dir)
  end, debug.traceback)
  fs.rm_rf(dir)
  if not ok then error(err, 0) end
end

test('writes one concrete host and the VS Code ProxyCommand flags', function()
  local names = ssh.host_names('dev.coder.com', 'ada', 'my-workspace')
  local proxy = ssh.proxy_command({
    binary_path = '/Users/ada/Application Support/Orca/coder',
    config_dir = '/Users/ada/Application Support/Orca/cli',
    network_dir = '/Users/ada/Application Support/Orca/net',
    host_prefix = names.prefix,
  })
  local block = ssh.host_block({ aliases = { 'coder-my-workspace' }, host_name = names.alias, proxy = proxy })
  assert_eq(block:match('^[^\n]+'), 'Host coder-my-workspace')
  assert_absent(block, '*')
  assert_absent(block, '?')
  assert_absent(block, '!')
  assert_absent(block, token)
  assert_eq(proxy, '"/Users/ada/Application Support/Orca/coder" --global-config "/Users/ada/Application Support/Orca/cli" ssh --stdio --usage-app=neovim --disable-autostart --network-info-dir "/Users/ada/Application Support/Orca/net" --ssh-host-prefix coder-nvim.dev.coder.com-- %h')
  for _, option in ipairs({
    'ConnectTimeout 0',
    'HostName coder-nvim.dev.coder.com--ada--my-workspace',
    'LogLevel ERROR',
    'PermitLocalCommand no',
    'SendEnv CODER_SSH_SESSION_TYPE',
    'ServerAliveCountMax 3',
    'ServerAliveInterval 10',
    'StrictHostKeyChecking no',
    'UserKnownHostsFile /dev/null',
  }) do
    assert_find(block, '  ' .. option, option)
  end
  local keys = {}
  local rest = block:match('\n(.*)$')
  for line in (rest .. '\n'):gmatch('(.-)\n') do
    keys[#keys + 1] = line:match('^%s*(%S+)')
  end
  local sorted = {}
  for i = 1, #keys do sorted[i] = keys[i] end
  table.sort(sorted)
  assert_eq(table.concat(keys, '\n'), table.concat(sorted, '\n'))
end)

test('turns Windows paths into quoted POSIX paths', function()
  assert_eq(ssh.quote_arg('C:\\Users\\ada\\coder.exe'), '"C:/Users/ada/coder.exe"')
end)

test('uses NUL for known hosts on Windows', function()
  local block = ssh.host_block({
    aliases = { 'coder-dev' },
    host_name = 'coder-nvim.dev.coder.com--ada--dev',
    proxy = '"C:/coder.exe" ssh --stdio %h',
    windows = true,
  })
  assert_find(block, 'UserKnownHostsFile NUL')
  assert_absent(block, token)
end)

test('rejects a host name OpenSSH would treat as a pattern', function()
  local ok = pcall(ssh.host_names, 'dev.coder.com', 'ada', 'bad*name')
  assert_true(not ok)
  ok = pcall(ssh.host_block, {
    aliases = { 'coder-dev!' },
    host_name = 'coder-nvim.dev.coder.com--ada--dev',
    proxy = 'coder',
  })
  assert_true(not ok)
end)

test('replaces one marked block and leaves another deployment alone', function()
  local alias = 'coder-nvim.dev.coder.com--ada--dev'
  local other = 'coder-nvim.other.example--ada--dev'
  local neighbor = 'coder-nvim.dev.coder.com.evil--ada--dev'
  local once = ssh.upsert('Host kept\n', alias, 'Host one')
  local twice = ssh.upsert(once, alias, 'Host two')
  assert_absent(twice, 'Host one')
  assert_find(twice, 'Host two')
  assert_eq(select(2, twice:gsub('START CODER NVIM', '')), 1)
  local both = ssh.upsert(twice, other, 'Host other')
  local with_neighbor = ssh.upsert(both, neighbor, 'Host neighbor')
  local stripped = ssh.remove_prefix(with_neighbor, 'coder-nvim.dev.coder.com--')
  assert_absent(stripped, 'Host two')
  assert_find(stripped, 'Host other')
  assert_find(stripped, 'Host neighbor')
  assert_find(stripped, 'Host kept')

  with_dir(function(dir)
    local config_path = dir .. '/config'
    assert_absent(config_path, '/.ssh/config')
    fs.write(config_path, 'Host kept\n', 384)
    ssh.write_host(config_path, alias, 'Host file')
    ssh.write_host(config_path, alias, 'Host file-2')
    local written = fs.read(config_path)
    assert_absent(written, 'Host file\n')
    assert_find(written, 'Host file-2')
    assert_find(written, 'Host kept')
    assert_absent(written, token)
    assert_eq(fs.mode(config_path), 384)

    fs.write(config_path, 'Host kept\n', 420)
    ssh.write_host(config_path, alias, 'Host mode')
    assert_eq(fs.mode(config_path), 420)
    assert_absent(fs.read(config_path), token)
  end)
end)

local function accepts(raw, origin, safe_host)
  local parsed = url.parse(raw, false)
  assert_eq(parsed.origin, origin)
  assert_eq(parsed.safe_host, safe_host)
  local names = ssh.host_names(parsed.safe_host, 'ada', 'my-workspace')
  assert_eq(names.alias, 'coder-nvim.' .. safe_host .. '--ada--my-workspace')
  with_dir(function(dir)
    store.add(dir, parsed)
    assert_eq(store.list(dir)[1].safe_host, safe_host)
  end)
end

test('accepts an http deployment URL', function()
  accepts('http://coder.internal', 'http://coder.internal', 'http_coder.internal_')
end)

test('accepts a deployment URL with a port', function()
  accepts('http://localhost:3000', 'http://localhost:3000', 'http_localhost_3000')
end)

test('accepts a hostname with an underscore', function()
  accepts('https://dev_box.example.com', 'https://dev_box.example.com', 'https_dev_box.example.com_')
end)

local long = 'coder-nvim.http_localhost_3000--ada--dev'
local input = { host_name = long, owner = 'ada', workspace = 'dev', safe_host = 'http_localhost_3000' }
local function names(raw) return table.concat(ssh.choose_aliases(raw, input), ' ') end

test('picks coder-<workspace> and widens it only on a collision', function()
  assert_eq(names(''), 'coder-dev')
  assert_eq(names('Host coder-dev\n  HostName elsewhere\n'), 'coder-ada-dev')
  assert_eq(names('Host other CODER-DEV coder-ada-dev\n'), 'coder-ada-dev-http-localhost-3000')
  assert_eq(names('Host coder-dev coder-ada-dev coder-ada-dev-http-localhost-3000\n'), long)
end)

test('keeps its own short name, and the long name of an old block, without duplicates', function()
  local own_short = ssh.upsert('Host coder-dev\n', long, 'Host coder-ada-dev\n  HostName x')
  assert_eq(names(own_short), 'coder-ada-dev')
  local old = ssh.upsert('Host kept\n', long, 'Host ' .. long .. '\n  HostName ' .. long)
  local aliases = ssh.choose_aliases(old, input)
  assert_eq(table.concat(aliases, ' '), 'coder-dev ' .. long)
  local block = ssh.host_block({ aliases = aliases, host_name = long, proxy = '"/tmp/coder" ssh --stdio %h' })
  local once = ssh.upsert(old, long, block)
  local twice = ssh.upsert(once, long, ssh.host_block({
    aliases = ssh.choose_aliases(once, input), host_name = long, proxy = '"/tmp/coder" ssh --stdio %h',
  }))
  assert_eq(twice, once)
  local _, starts = twice:gsub('START CODER NVIM', '')
  assert_eq(starts, 1)
  assert_find(twice, '\nHost coder-dev ' .. long .. '\n')
  assert_find(twice, '  HostName ' .. long .. '\n')
  assert_find(twice, 'Host kept')
end)
