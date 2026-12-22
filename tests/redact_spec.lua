local api = require('coder-neovim.api')
local redact = require('coder-neovim.redact')

test('redacts a session token', function()
  assert_eq(redact.redact('token=pasted-token failed', 'pasted-token'), 'token=[redacted] failed')
end)

test('leaves text unchanged when the secret is empty', function()
  assert_eq(redact.redact('token=pasted-token failed', ''), 'token=pasted-token failed')
end)

test('redacts a token whose characters are Lua pattern magic', function()
  assert_eq(redact.redact('seen a+b.token end', 'a+b.token'), 'seen [redacted] end')
end)

test('redacts a session token that starts after the first 300 error characters', function()
  local token = 'pasted-token'
  local body = string.rep('x', 295) .. token .. '-tail'
  local ok, err = pcall(api.json, 'https://dev.coder.com', '/api/v2/users/me', token, {
    fetch = function()
      return { status = 500, body = body }
    end,
  })
  assert_true(not ok)
  local message = tostring(err)
  assert_absent(message, token)
  assert_absent(message, token:sub(1, 5))
  assert_find(message, 'Coder returned 500 for /api/v2/users/me.')
end)

test('sends the session token only to the deployment origin', function()
  local seen = {}
  local function fetch(url, opts)
    seen[#seen + 1] = { url = url, token = opts.token, agent = opts.headers['User-Agent'] }
    return { status = 200, body = '' }
  end
  api.request('https://dev.coder.com/bin/coder-darwin-arm64', {
    origin = 'https://dev.coder.com',
    token = 'pasted-token',
    fetch = fetch,
  })
  api.request('https://releases.coder.com/cli', {
    origin = 'https://dev.coder.com',
    token = 'pasted-token',
    fetch = fetch,
  })
  assert_eq(seen[1].token, 'pasted-token')
  assert_eq(seen[1].agent, 'coder-neovim/0.2.0')
  assert_eq(seen[2].token, nil)
  assert_absent(seen[2].url, 'pasted-token')
end)
