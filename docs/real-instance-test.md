# Real-instance test

Run on 2026-12-22 against Coder **v2.40.2+24dc518**. The Coder server ran locally from
`dev/coder-podman` in [orca-coder](https://github.com/digi-lab-io/orca-coder) at
http://localhost:3000, on macOS arm64, NVIM v0.13.0, gpg and curl from the system. All
credentials are test-only.

Since this run, the `Host` name is short (`coder-test`); `HostName` and the ProxyCommand still use the long `coder-nvim.…` name shown below. The same stack has since been copied to [`dev/coder-podman`](../dev/coder-podman) in this repo; the run did not use that copy. To repeat this by hand, start the stack from there and see [try-it.md](try-it.md) or run `scripts/try-local.sh`.

## Install from the tag

`vim.pack.add` at tag **v0.1.0** (rev `5548aa3`) installed cleanly in a clean temp XDG dir,
into `$XDG_DATA_HOME/nvim/site/pack/core/opt/neovim-coder`. The commands were registered
(`:CoderSignIn` exists).

v0.1.0 cannot add this deployment. `:CoderAddDeployment` with `http://localhost:3000` fails
with "This deployment URL cannot be used as an SSH host." The safe host is
`scheme_host_port` (`http_localhost_3000`), but the character checks in `url.lua`, `ssh.lua`
and `store.lua` did not allow `_`. That ruled out every `http://` URL, every URL with a port,
and every hostname with `_`. The fix on `main` adds `_` to those patterns, plus three tests
(http, port, underscore). The run below used the fixed `main` checkout, loaded with
`set rtp^=<checkout>`.

## Result (main with the fix)

| Step | Result |
| --- | --- |
| `lua tests/run.lua` and `nvim --headless -u NONE -l tests/run.lua` | 27 passed, 0 failed |
| `:CoderAddDeployment` with `http://localhost:3000` | Passed, "Added http://localhost:3000." |
| `:CoderSignIn` | Passed, "Signed in as admin." |
| `:CoderWorkspaces` | Passed, `admin/test is stopped.` |
| `:CoderStartWorkspace` | Passed, `test is running.` after 18.5 s |
| `:CoderRegisterHost` | Passed: downloads the CLI, gpg signature check, writes `coder-nvim.http_localhost_3000--admin--test` |
| `ssh -F <test config> coder-nvim.http_localhost_3000--admin--test 'echo SSH_OK $(hostname) $(whoami)'` | Passed: `SSH_OK test coder` |

No `coder` CLI was installed on the machine (`which coder` found nothing). The plugin used
only the binary it downloaded (`v2.40.2`). Workspace `test` was stopped again afterwards.

## Not tested

- Interactive prompts. `vim.ui.input`, `vim.ui.select`, `vim.fn.inputsecret` and
  `vim.fn.confirm` were stubbed, and `vim.ui.open` did not open a browser.
- The real `~/.ssh/config` and the real Neovim data dir. The test used temp XDG dirs and
  `CODER_NVIM_SSH_CONFIG`.
- `:CoderSignOut`, `:CoderRemoveDeployment`, Linux, Windows, HTTPS deployments.
- The fix through `vim.pack`, which needs a new tag.

## Reproduce

Driver `nvim-rit.lua` (outside the repo). It stubs the prompts and runs the real commands:

```lua
local pick = os.getenv('RIT_WORKSPACE')
vim.ui.open = function() return nil, 'headless' end
vim.ui.input = function(_, cb) cb(os.getenv('RIT_URL')) end
vim.fn.inputsecret = function() return os.getenv('RIT_TOKEN') end
vim.fn.confirm = function() return 1 end
vim.ui.select = function(items, _, cb)
  for _, it in ipairs(items) do
    if it.name == pick or #items == 1 then return cb(it) end
  end
  cb(nil)
end
vim.notify = function(m) print('notify: ' .. m) end
for _, c in ipairs(vim.split(os.getenv('RIT_CMDS'), ',')) do
  print('== :' .. c); vim.cmd(c)
end
```

Start the stack first ([dev/coder-podman/README.md](../dev/coder-podman/README.md)), then run from the repo root:

```sh
T=/tmp/nvim-rit; mkdir -p $T/config $T/data $T/state $T/cache
export XDG_CONFIG_HOME=$T/config XDG_DATA_HOME=$T/data XDG_STATE_HOME=$T/state XDG_CACHE_HOME=$T/cache
export CODER_NVIM_SSH_CONFIG=$T/ssh_config RIT_URL=http://localhost:3000 RIT_WORKSPACE=test
export RIT_TOKEN=$(curl -s http://localhost:3000/api/v2/users/login -H 'Content-Type: application/json' \
  -d '{"email":"admin@example.test","password":"TestOnly-Passw0rd!"}' | python3 -c 'import json,sys;print(json.load(sys.stdin)["session_token"])')
run() {
  RIT_CMDS="$1" nvim --headless -u NONE --cmd "set rtp^=$PWD" --cmd 'set loadplugins' \
    -c 'luafile nvim-rit.lua' -c 'qa!'
}
run CoderAddDeployment,CoderSignIn,CoderWorkspaces,CoderStartWorkspace
run CoderRegisterHost      # once :CoderWorkspaces shows "admin/test is running."
ssh -F $T/ssh_config coder-nvim.http_localhost_3000--admin--test 'echo SSH_OK'
```

To test the tag instead of the checkout, replace `--cmd "set rtp^=$PWD"` with
`-c "lua vim.pack.add({ { src = 'https://github.com/digi-lab-io/neovim-coder', version = 'v0.1.0' } }, { confirm = false })"`
(placed before `luafile`).
