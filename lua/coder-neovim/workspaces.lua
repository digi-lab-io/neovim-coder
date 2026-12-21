local api = require('coder-neovim.api')

local M = {}

local ID = '^[%w%-]+$'

local function text(value)
  if type(value) == 'string' and value ~= '' then return value end
  return nil
end

local function record(value)
  if type(value) ~= 'table' then return nil end
  local id = text(value.id)
  local name = text(value.name)
  local owner = text(value.owner_name)
  if not id or not id:match(ID) or not name or not owner then return nil end
  local build = type(value.latest_build) == 'table' and value.latest_build or {}
  local template = text(build.template_version_id) or ''
  if template ~= '' and not template:match(ID) then template = '' end
  return {
    id = id,
    name = name,
    owner = owner,
    status = (text(build.status) or 'unknown'):lower(),
    template_version_id = template,
  }
end

function M.build_version(origin, token, opts)
  local info = api.json(origin, '/api/v2/buildinfo', token, opts)
  local version = text(info.version)
  if not version then error('Coder did not report a version.', 0) end
  return version
end

function M.current_user(origin, token, opts)
  local me = api.json(origin, '/api/v2/users/me', token, opts)
  local username = text(me.username)
  if not username then error('Coder did not report a username.', 0) end
  return username
end

function M.list(origin, token, opts)
  local body = api.json(origin, '/api/v2/workspaces?q=owner:me&limit=100', token, opts)
  local items
  local meta = type(body) == 'table' and getmetatable(body)
  if meta and meta.__is_array then
    items = body
  elseif type(body) == 'table' and type(body.workspaces) == 'table' then
    items = body.workspaces
  else
    error('Coder returned a workspace list the plugin could not read.', 0)
  end
  local list = {}
  for i = 1, #items do
    local item = record(items[i])
    if item then list[#list + 1] = item end
  end
  return list
end

function M.one(origin, token, workspace_id, opts)
  if type(workspace_id) ~= 'string' or not workspace_id:match(ID) then
    error('That workspace id is not valid.', 0)
  end
  local item = record(api.json(origin, '/api/v2/workspaces/' .. workspace_id, token, opts))
  if not item then error('Coder returned a workspace the plugin could not read.', 0) end
  return item
end

local function default_sleep(ms)
  local v = rawget(_G, 'vim')
  if v and v.wait then
    v.wait(ms)
    return
  end
  error('Neovim is required to wait for a workspace.', 0)
end

function M.start(origin, token, workspace_id, opts)
  opts = opts or {}
  local current = M.one(origin, token, workspace_id, opts)
  if current.status == 'running' then return current.status end
  if current.template_version_id == '' then
    error('This workspace has no template version to start.', 0)
  end
  api.json(origin, '/api/v2/workspaces/' .. workspace_id .. '/builds', token, {
    method = 'POST',
    body = { transition = 'start', template_version_id = current.template_version_id },
    fetch = opts.fetch,
  })
  local pause = opts.sleep or default_sleep
  local status = 'starting'
  for _ = 1, 15 do
    pause(2000)
    status = M.one(origin, token, workspace_id, opts).status
    if status == 'running' or status == 'stopped' or status == 'failed'
      or status == 'canceled' or status == 'cancelled' then
      return status
    end
  end
  return status
end

return M
