local api = require('coder-neovim.api')
local cli = require('coder-neovim.cli')
local fs = require('coder-neovim.fs')
local gpg = require('coder-neovim.gpg')
local paths = require('coder-neovim.paths')
local platform = require('coder-neovim.platform')
local sha1 = require('coder-neovim.sha1')
local store = require('coder-neovim.store')
local url = require('coder-neovim.url')

local function with_dir(fn)
  local dir = fs.mktmp('coder-nvim-cli-')
  fs.mkdir_p(dir, 448)
  local ok, err = xpcall(function()
    fn(dir)
  end, debug.traceback)
  fs.rm_rf(dir)
  if not ok then error(err, 0) end
end

local function bin_name()
  return platform.binary_name()
end

test('login arguments never carry the session token', function()
  local args = cli.login_args('/tmp/cli/dev.coder.com', 'https://dev.coder.com')
  assert_eq(table.concat(args, '\n'), table.concat({
    '--global-config',
    '/tmp/cli/dev.coder.com',
    'login',
    '--use-token-as-session',
    'https://dev.coder.com',
  }, '\n'))
  assert_absent(table.concat(args, ' '), 'pasted-token')
end)

test('login puts the token in the child environment only', function()
  local seen_args, seen_env
  cli.login({
    bin = '/tmp/coder',
    config_dir = '/tmp/cli',
    url = 'https://dev.coder.com',
    token = 'pasted-token',
    environ = {
      CODER_SESSION_TOKEN = 'other-token',
      CODER_SESSION_TOKEN_FILE = '/tmp/inherited',
      PATH = '/usr/bin',
    },
    run = function(_, args, env)
      seen_args = args
      seen_env = env
      return { stdout = '', stderr = '' }
    end,
  })
  assert_absent(table.concat(seen_args, ' '), 'pasted-token')
  assert_absent(table.concat(seen_args, ' '), 'other-token')
  assert_eq(seen_env.CODER_SESSION_TOKEN, 'pasted-token')
  assert_eq(seen_env.CODER_SESSION_TOKEN_FILE, nil)
  assert_eq(seen_env.PATH, '/usr/bin')
end)

test('login errors redact the token before they are shortened', function()
  local token = 'pasted-token'
  local ok, err = pcall(cli.login, {
    bin = '/tmp/coder',
    config_dir = '/tmp/cli',
    url = 'https://dev.coder.com',
    token = token,
    environ = {},
    run = function()
      error({ stderr = string.rep('e', 390) .. token .. '-tail' })
    end,
  })
  assert_true(not ok)
  assert_absent(err, token)
  assert_absent(err, token:sub(1, 5))
  assert_find(err, 'Could not store the CLI session.')
end)

local function routing_fetch(routes)
  return function(request_url, opts)
    routes[#routes + 1] = { url = request_url, token = opts.token }
    local name = bin_name()
    if request_url:find('/api/v2/buildinfo', 1, true) then
      return { status = 200, body = '{"version":"v2.29.4"}' }
    end
    if request_url:find('/bin/' .. name .. '.v2.asc', 1, true) and request_url:find('releases.coder.com', 1, true) then
      return { status = 200, body = 'fallback-signature' }
    end
    if request_url:find('/bin/' .. name .. '.v2.asc', 1, true) then
      return routes.signature or { status = 200, body = 'signature' }
    end
    if request_url:find('/bin/' .. name, 1, true) then
      return routes.binary or { status = 200, body = '\1\2\3\4' }
    end
    return { status = 404, body = 'missing' }
  end
end

test('downloads the CLI, asks the deployment for a signature, and keeps a verified file', function()
  with_dir(function(data_dir)
    local name = bin_name()
    local requests = {}
    local verified = false
    local paths_out = cli.ensure({
      data_dir = data_dir,
      safe_host = 'dev.coder.com',
      origin = 'https://dev.coder.com',
      token = 'pasted-token',
      fetch = routing_fetch(requests),
      run = function()
        return { stdout = 'Coder v2.29.4', stderr = '' }
      end,
      verify = function(bytes, signature)
        verified = true
        assert_eq(bytes, '\1\2\3\4')
        assert_eq(signature, 'signature')
      end,
    })
    assert_true(verified)
    assert_eq(fs.read(paths_out.binary .. '.verified'), '2.29.4')
    assert_eq(fs.read(paths_out.binary), '\1\2\3\4')
    assert_eq(fs.mode(paths_out.binary), 493)
    for i = 1, #requests do
      assert_absent(requests[i].url, 'releases.coder.com')
      assert_true(requests[i].token == 'pasted-token' or requests[i].token == nil)
    end
    local binary_request
    for i = 1, #requests do
      if requests[i].url:sub(-#('/bin/' .. name)) == '/bin/' .. name then
        binary_request = requests[i]
      end
    end
    assert_eq(binary_request.token, 'pasted-token')
    assert_absent(fs.read(paths_out.binary .. '.v2.asc') or '', 'pasted-token')
  end)
end)

test('falls back to releases.coder.com without the session token', function()
  with_dir(function(data_dir)
    local name = bin_name()
    local requests = {}
    local function fetch(request_url, opts)
      requests[#requests + 1] = { url = request_url, token = opts.token }
      if request_url:find('/api/v2/buildinfo', 1, true) then
        return { status = 200, body = '{"version":"v2.30.0"}' }
      end
      if request_url == 'https://releases.coder.com/coder-cli/2.30.0/' .. name .. '.v2.asc' then
        return { status = 200, body = 'fallback-signature' }
      end
      if request_url:find('/bin/' .. name .. '.v2.asc', 1, true) then
        return { status = 404, body = 'missing' }
      end
      if request_url:find('/bin/' .. name, 1, true) then
        return { status = 200, body = '\9' }
      end
      return { status = 500, body = 'no' }
    end
    cli.ensure({
      data_dir = data_dir,
      safe_host = 'dev.coder.com',
      origin = 'https://dev.coder.com',
      token = 'pasted-token',
      fetch = fetch,
      run = function()
        return { stdout = 'v2.30.0', stderr = '' }
      end,
      verify = function(_, signature)
        assert_eq(signature, 'fallback-signature')
      end,
    })
    local fallback
    for i = 1, #requests do
      local item = requests[i]
      if type(item) == 'table' and type(item.url) == 'string' and item.url:find('https://releases.coder.com/', 1, true) then
        fallback = item
      end
    end
    assert_true(fallback ~= nil)
    assert_eq(fallback.token, nil)
    assert_absent(fallback.url, 'pasted-token')
  end)
end)

test('does not run an existing binary that only has a .verified stamp', function()
  with_dir(function(data_dir)
    local name = bin_name()
    local bin_paths = paths.deployment(data_dir, 'dev.coder.com', name)
    fs.mkdir_p(fs.dirname(bin_paths.binary), 448)
    fs.write(bin_paths.binary, '\7\7\7')
    fs.write(bin_paths.binary .. '.verified', '2.29.4')
    local fresh = '\1\2\3\4'
    local ran_without_signature = false
    local temps = {}
    cli.ensure({
      data_dir = data_dir,
      safe_host = 'dev.coder.com',
      origin = 'https://dev.coder.com',
      token = 'pasted-token',
      fetch = function(request_url)
        if request_url:find('/api/v2/buildinfo', 1, true) then
          return { status = 200, body = '{"version":"v2.29.4"}' }
        end
        if request_url:find('/bin/' .. name .. '.v2.asc', 1, true) then
          return { status = 200, body = 'signature' }
        end
        if request_url:find('/bin/' .. name, 1, true) then
          return { status = 200, body = fresh }
        end
        return { status = 404, body = 'missing' }
      end,
      run = function(bin)
        if not fs.read(bin .. '.v2.asc') then ran_without_signature = true end
        return { stdout = 'Coder v2.29.4', stderr = '' }
      end,
      verify = function(bytes, signature)
        assert_eq(signature, 'signature')
        assert_eq(bytes, fresh)
        temps = {}
        local dir = fs.dirname(bin_paths.binary)
        local names = fs.list(dir)
        for i = 1, #names do
          if names[i]:find('.download', 1, true) then temps[#temps + 1] = names[i] end
        end
        assert_eq(#temps, 1)
        assert_eq(fs.read(dir .. '/' .. temps[1]), bytes)
      end,
    })
    assert_true(not ran_without_signature)
    assert_eq(#temps, 1)
    local suffix = temps[1]:match('%.download%-([0-9a-f]+)$')
    assert_eq(suffix and #suffix or 0, 16)
    assert_eq(fs.read(bin_paths.binary), fresh)
    assert_true(not fs.exists(bin_paths.binary .. '.download-' .. suffix))
  end)
end)

test('deletes an existing binary and its .verified marker when the signature check fails', function()
  with_dir(function(data_dir)
    local name = bin_name()
    local bin_paths = paths.deployment(data_dir, 'dev.coder.com', name)
    fs.mkdir_p(fs.dirname(bin_paths.binary), 448)
    fs.write(bin_paths.binary, '\7\7\7')
    fs.write(bin_paths.binary .. '.verified', '2.29.4')
    fs.write(bin_paths.binary .. '.v2.asc', 'saved-signature')
    local runs = 0
    local ok, err = pcall(cli.ensure, {
      data_dir = data_dir,
      safe_host = 'dev.coder.com',
      origin = 'https://dev.coder.com',
      token = 'pasted-token',
      fetch = function(request_url)
        if request_url:find('/api/v2/buildinfo', 1, true) then
          return { status = 200, body = '{"version":"v2.29.4"}' }
        end
        if request_url:find('/bin/' .. name .. '.v2.asc', 1, true) then
          return { status = 200, body = 'network-signature' }
        end
        if request_url:find('/bin/' .. name, 1, true) then
          return { status = 200, body = '\1\2\3\4' }
        end
        return { status = 500, body = 'no' }
      end,
      run = function()
        runs = runs + 1
        return { stdout = 'Coder v2.29.4', stderr = '' }
      end,
      verify = function()
        error('bad signature')
      end,
    })
    assert_true(not ok)
    assert_true(tostring(err):find('signature', 1, true) ~= nil)
    assert_eq(runs, 0)
    assert_true(not fs.exists(bin_paths.binary))
    assert_true(not fs.exists(bin_paths.binary .. '.verified'))
    assert_absent(tostring(err), 'pasted-token')
  end)
end)

test('a trusted existing binary is checked and then reused', function()
  with_dir(function(data_dir)
    local name = bin_name()
    local bin_paths = paths.deployment(data_dir, 'dev.coder.com', name)
    fs.mkdir_p(fs.dirname(bin_paths.binary), 448)
    fs.write(bin_paths.binary, 'trusted-bytes')
    fs.write(bin_paths.binary .. '.v2.asc', 'saved-signature')
    fs.write(bin_paths.binary .. '.verified', 'stale')
    local downloads = 0
    local checks = 0
    cli.ensure({
      data_dir = data_dir,
      safe_host = 'dev.coder.com',
      origin = 'https://dev.coder.com',
      token = 'pasted-token',
      fetch = function(request_url)
        if request_url:find('/api/v2/buildinfo', 1, true) then
          return { status = 200, body = '{"version":"v2.29.4"}' }
        end
        downloads = downloads + 1
        return { status = 500, body = 'should-not-download' }
      end,
      run = function()
        return { stdout = 'Coder v2.29.4', stderr = '' }
      end,
      verify = function(bytes, signature)
        checks = checks + 1
        assert_eq(bytes, 'trusted-bytes')
        assert_eq(signature, 'saved-signature')
      end,
    })
    assert_eq(checks, 1)
    assert_eq(downloads, 0)
    assert_eq(fs.read(bin_paths.binary .. '.verified'), '2.29.4')
    assert_eq(fs.read(bin_paths.binary), 'trusted-bytes')
  end)
end)

test('stores the session token in a mode 0600 file and keeps it out of the deployment list', function()
  with_dir(function(root)
    store.reset()
    local parsed = url.parse('https://dev.coder.com')
    assert_eq(parsed.url, 'https://dev.coder.com')
    store.add(root, parsed)
    store.add(root, url.parse('https://other.example'))
    store.choose(root, 'dev.coder.com')
    store.note('dev.coder.com', 'pasted-token')
    store.choose(root, 'other.example')
    assert_eq(store.pending('dev.coder.com'), '')
    assert_eq(store.pending('other.example'), '')
    store.note('dev.coder.com', 'pasted-token')
    assert_eq(store.pending('dev.coder.com'), '')
    local saved, save_err = pcall(store.save_pending, root, 'dev.coder.com')
    assert_true(not saved)
    assert_find(save_err, 'deployment changed')
    assert_absent(save_err, 'pasted-token')

    store.choose(root, 'dev.coder.com')
    store.note('dev.coder.com', 'pasted-token')
    assert_eq(store.save_pending(root, 'dev.coder.com'), 'pasted-token')
    assert_eq(store.pending('dev.coder.com'), '')
    local token_path = paths.token_file(root, 'dev.coder.com')
    assert_eq(fs.read(token_path), 'pasted-token')
    assert_eq(fs.mode(token_path), 384)
    local listed = fs.read(root .. '/deployments.json')
    assert_absent(listed, 'pasted-token')
    assert_find(listed, 'https://dev.coder.com')
    assert_eq(fs.mode(root .. '/deployments.json'), 384)
    assert_eq(store.list(root)[1].url, 'https://dev.coder.com')
    store.reset()
  end)
end)

local function signed_in(root)
  store.reset()
  store.add(root, { url = 'https://dev.coder.com', safe_host = 'dev.coder.com' })
  store.set_username(root, 'dev.coder.com', 'ada')
  store.write_token(root, 'dev.coder.com', 'pasted-token')
  local bin_paths = paths.deployment(root, 'dev.coder.com', bin_name())
  fs.mkdir_p(bin_paths.config_dir, 448)
  fs.write(bin_paths.config_dir .. '/session', 'pasted-token')
  return bin_paths
end

--- A fetch that records each call and answers with `answer`: a status, 'unreachable' or 'timeout'.
local function logout_server(answer, calls)
  return function(url, opts)
    calls[#calls + 1] = { url = url, method = opts.method, token = opts.token, max_time = opts.max_time }
    if answer == 'unreachable' then error('Could not reach the Coder deployment. connection refused', 0) end
    if answer == 'timeout' then error('timeout', 0) end
    return { status = answer, body = '' }
  end
end

for _, case in ipairs({
  { answer = 200, ended = true },
  { answer = 401, ended = true },
  { answer = 'unreachable', ended = false, reason = 'it could not be reached' },
  { answer = 'timeout', ended = false, reason = 'no answer within 5 seconds' },
  { answer = 503, ended = false, reason = 'the server answered 503' },
}) do
  test('sign-out ends the session on the server first (' .. tostring(case.answer) .. ') and always clears local data', function()
    with_dir(function(root)
      local bin_paths = signed_in(root)
      -- No CLI binary: ending the session does not need it.
      assert_true(not fs.exists(bin_paths.binary))
      local calls = {}
      local warning = cli.forget({
        root = root,
        safe_host = 'dev.coder.com',
        url = 'https://dev.coder.com',
        fetch = logout_server(case.answer, calls),
      })
      assert_eq(#calls, 1)
      assert_eq(calls[1].url, 'https://dev.coder.com/api/v2/users/logout')
      assert_eq(calls[1].method, 'POST')
      assert_eq(calls[1].token, 'pasted-token')
      assert_eq(calls[1].max_time, 5)
      assert_true(not fs.exists(bin_paths.config_dir))
      assert_eq(store.read_token(root, 'dev.coder.com'), nil)
      if case.ended then
        assert_eq(warning, nil)
      else
        assert_find(warning, case.reason)
        assert_find(warning, 'stays valid on the server until it expires')
        assert_absent(warning, 'pasted-token')
      end
      store.reset()
    end)
  end)
end

test('ending a session sends the token only to the deployment origin and nothing without a token', function()
  with_dir(function(root)
    store.reset()
    store.add(root, { url = 'https://dev.coder.com', safe_host = 'dev.coder.com' })
    local calls = {}
    local warning = cli.end_server_session({
      root = root, safe_host = 'dev.coder.com', url = 'https://dev.coder.com', fetch = logout_server(200, calls),
    })
    assert_eq(warning, nil)
    assert_eq(#calls, 0)
    store.write_token(root, 'dev.coder.com', 'pasted-token')
    local api = require('coder-neovim.api')
    local seen = {}
    api.request('https://elsewhere.example/api/v2/users/logout', {
      origin = 'https://dev.coder.com', token = 'pasted-token', method = 'POST',
      fetch = function(url, opts) seen[#seen + 1] = opts.token; return { status = 200, body = '' } end,
    })
    assert_eq(seen[1], nil)
    store.reset()
  end)
end)

test('sha1 of abc matches the known vector', function()
  assert_eq(sha1.hex('abc'), 'a9993e364706816aba3e25717850c26c9cd0d89d')
end)

test('gpg accepts a signature from the supplied key and rejects a changed file', function()
  local dir = '/tmp/cng-' .. fs.random_hex(6)
  fs.mkdir_p(dir, 448)
  local ok, err = xpcall(function()
    local gnupg = dir
    fs.write(dir .. '/gen.key', table.concat({
      '%no-protection',
      'Key-Type: RSA',
      'Key-Length: 2048',
      'Key-Usage: sign',
      'Name-Real: coder nvim test',
      'Expire-Date: 0',
      '%commit',
      '',
    }, '\n'))
    local gpg_call = { env = { GNUPGHOME = gnupg }, unset = { 'GPG_AGENT_INFO' } }
    local code, out, err = fs.capture({
      'gpg', '--batch', '--pinentry-mode', 'loopback', '--homedir', gnupg, '--gen-key', dir .. '/gen.key',
    }, gpg_call)
    assert_eq(code, 0, (out or '') .. (err or ''))
    fs.write(dir .. '/payload', 'cli-bytes')
    code, out, err = fs.capture({
      'gpg', '--batch', '--homedir', gnupg, '--detach-sign', '--armor',
      '--output', dir .. '/payload.asc', dir .. '/payload',
    }, gpg_call)
    assert_eq(code, 0, (out or '') .. (err or ''))
    code, out, err = fs.capture({
      'gpg', '--batch', '--homedir', gnupg, '--export', '--armor',
    }, gpg_call)
    assert_eq(code, 0, (out or '') .. (err or ''))
    fs.write(dir .. '/key.asc', out)
    gpg.verify_bytes('cli-bytes', fs.read(dir .. '/payload.asc'), dir .. '/key.asc')
    local ok, verify_err = pcall(gpg.verify_bytes, 'cli-bytes-tampered', fs.read(dir .. '/payload.asc'), dir .. '/key.asc')
    assert_true(not ok)
    assert_find(verify_err, 'signature')
    local release_ok, release_err = pcall(gpg.verify_bytes, 'not-a-cli', 'not-a-signature', gpg.release_key_path())
    assert_true(not release_ok)
    assert_absent(release_err, 'Could not read the Coder release signing key.')
    assert_find(release_err, 'signature')
  end, debug.traceback)
  fs.capture({ 'gpgconf', '--homedir', dir, '--kill', 'gpg-agent' })
  fs.rm_rf(dir)
  if not ok then error(err, 0) end
end)

test('api responses from another origin do not receive the deployment token header', function()
  local seen
  api.request('https://releases.coder.com/coder-cli/2.30.0/coder-darwin-arm64.v2.asc', {
    origin = 'https://dev.coder.com',
    token = 'pasted-token',
    headers = { Accept = 'application/pgp-signature' },
    fetch = function(_, opts)
      seen = opts
      return { status = 200, body = 'sig' }
    end,
  })
  assert_eq(seen.token, nil)
  assert_eq(seen.headers['User-Agent'], 'coder-neovim/0.2.2')
end)

test('file modes and folder removal use no shell inside Neovim', function()
  if not (rawget(_G, 'vim') and vim.fs and vim.fs.rm) then return end
  local dir = fs.mktmp('coder-nvim-rm-')
  local outside = fs.mktmp('coder-nvim-keep-')
  local execute = os.execute
  local shell_calls = 0
  os.execute = function() shell_calls = shell_calls + 1 end
  local ok, err = xpcall(function()
    fs.write(outside, 'keep', 384)
    fs.mkdir_p(dir .. '/sub', 448)
    fs.write(dir .. '/sub/bin', 'x', 493)
    assert_eq(fs.mode(dir .. '/sub/bin'), 493)
    assert_eq(fs.mode(outside), 384)
    assert(vim.uv.fs_symlink(outside, dir .. '/link'))
    assert_true(fs.rm_rf(dir))
    assert_true(not fs.exists(dir))
    assert_eq(fs.read(outside), 'keep')
  end, debug.traceback)
  os.execute = execute
  fs.rm(outside)
  if not ok then error(err, 0) end
  assert_eq(shell_calls, 0)
end)
