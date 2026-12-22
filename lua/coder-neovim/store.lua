local fs = require('coder-neovim.fs')
local json = require('coder-neovim.json')
local paths = require('coder-neovim.paths')

local M = {}

local state = { selected = '', draft = '', draft_host = nil }

local function assert_host(safe_host)
  if type(safe_host) ~= 'string' or not safe_host:match('^[%w_%.:%-]+$') or safe_host:find('%.%.', 1, true) then
    error('This deployment cannot be stored.', 0)
  end
end

function M.reset()
  state.selected = ''
  state.draft = ''
  state.draft_host = nil
end

function M.choose(root, safe_host)
  assert_host(safe_host)
  if safe_host ~= state.selected then
    state.draft = ''
    state.draft_host = nil
  end
  state.selected = safe_host
  if root then fs.write_private(root .. '/selected', safe_host .. '\n') end
end

function M.selected()
  return state.selected
end

function M.note(safe_host, token)
  assert_host(safe_host)
  if safe_host ~= state.selected then
    state.draft = ''
    state.draft_host = nil
    return
  end
  state.draft_host = safe_host
  state.draft = token or ''
end

function M.pending(safe_host)
  if state.draft_host ~= safe_host then return '' end
  return state.draft or ''
end

function M.clear_draft()
  state.draft = ''
  state.draft_host = nil
end

local function deployment_file(root)
  return root .. '/deployments.json'
end

local function public_deployment(item)
  return {
    url = item.url,
    safe_host = item.safe_host,
    username = item.username or '',
  }
end

function M.list(root)
  local raw = fs.read(deployment_file(root))
  if not raw or raw == '' then return {} end
  local ok, parsed = pcall(json.decode, raw)
  if not ok or type(parsed) ~= 'table' then
    error('Could not read the saved deployments.', 0)
  end
  local list = {}
  for i = 1, #parsed do
    local item = parsed[i]
    if type(item) == 'table' and type(item.url) == 'string' and type(item.safe_host) == 'string' then
      assert_host(item.safe_host)
      list[#list + 1] = public_deployment(item)
    end
  end
  return list
end

local function write_list(root, list)
  local clean = {}
  for i = 1, #list do clean[i] = public_deployment(list[i]) end
  fs.write_private(deployment_file(root), json.encode(json.array(clean)) .. '\n')
end

local function address_of(deployment)
  local address = deployment.url or deployment.origin
  if type(address) ~= 'string' or not address:match('^https?://') then
    error('This deployment cannot be stored.', 0)
  end
  return address
end

function M.add(root, deployment)
  assert_host(deployment.safe_host)
  local address = address_of(deployment)
  local list = M.list(root)
  local found = false
  for i = 1, #list do
    if list[i].safe_host == deployment.safe_host then
      list[i].url = address
      found = true
    end
  end
  if not found then
    list[#list + 1] = { url = address, safe_host = deployment.safe_host, username = '' }
  end
  write_list(root, list)
  return list
end

function M.set_username(root, safe_host, username)
  assert_host(safe_host)
  local list = M.list(root)
  for i = 1, #list do
    if list[i].safe_host == safe_host then list[i].username = username or '' end
  end
  write_list(root, list)
end

function M.remove(root, safe_host)
  assert_host(safe_host)
  local list = M.list(root)
  local kept = {}
  for i = 1, #list do
    if list[i].safe_host ~= safe_host then kept[#kept + 1] = list[i] end
  end
  write_list(root, kept)
  M.delete_token(root, safe_host)
  if state.selected == safe_host then
    state.selected = kept[1] and kept[1].safe_host or ''
    state.draft = ''
    state.draft_host = nil
    if root then
      if state.selected ~= '' then
        fs.write_private(root .. '/selected', state.selected .. '\n')
      else
        fs.rm(root .. '/selected')
      end
    end
  end
  return kept
end

function M.write_token(root, safe_host, token)
  assert_host(safe_host)
  if type(token) ~= 'string' or token == '' then error('Enter the session token for this deployment.', 0) end
  if token:find('[\r\n%z"]') then error('That session token cannot be stored.', 0) end
  fs.write_private(paths.token_file(root, safe_host), token)
end

function M.save_pending(root, safe_host)
  local token = M.pending(safe_host)
  if token == '' then
    error('The session token was cleared because the deployment changed.', 0)
  end
  M.write_token(root, safe_host, token)
  M.clear_draft()
  return token
end

function M.read_token(root, safe_host)
  assert_host(safe_host)
  local text = fs.read(paths.token_file(root, safe_host))
  if not text or text == '' then return nil end
  return text
end

function M.delete_token(root, safe_host)
  assert_host(safe_host)
  fs.rm(paths.token_file(root, safe_host))
  if state.draft_host == safe_host then M.clear_draft() end
end

return M
