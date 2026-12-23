# Try it against a local Coder

A throwaway Coder runs on your machine, and Neovim uses a temp data dir and a temp SSH
config, so your own setup stays untouched. Everything here is test-only.

**Short way:** `scripts/try-local.sh` does steps 2 to 4 and prints the token and the commands.
Pass `--tag v0.2.2` to install the plugin with `vim.pack` instead of using this checkout.
Pass `--real-ssh-config` to write to your real `~/.ssh/config`.

You need podman (with `podman machine` on macOS), Neovim 0.12 or newer, `curl` and `gpg`.

## 1. Start the Coder stack

From the root of this repo:

```sh
cd dev/coder-podman
podman machine start                 # macOS
podman compose up -d
podman compose logs -f coder-init    # ~3 min the first time; ends with a token
```

This gives a Coder at http://localhost:3000 with the test admin `admin@example.test` /
`TestOnly-Passw0rd!`, a `docker` template, and a stopped workspace `test`. See
[dev/coder-podman/README.md](../dev/coder-podman/README.md) for details.

## 2. Get a session token

```sh
curl -s http://localhost:3000/api/v2/users/login -H 'Content-Type: application/json' \
  -d '{"email":"admin@example.test","password":"TestOnly-Passw0rd!"}'
```

Copy the `session_token` value. Or open http://localhost:3000/cli-auth after logging in.

## 3. Start Neovim with a temp data dir

From the root of this repo (`cd ../..` if you are still in `dev/coder-podman`):

```sh
T=/tmp/nvim-try; mkdir -p $T/config $T/data $T/state $T/cache
export XDG_CONFIG_HOME=$T/config XDG_DATA_HOME=$T/data XDG_STATE_HOME=$T/state XDG_CACHE_HOME=$T/cache
export CODER_NVIM_SSH_CONFIG=$T/ssh_config
nvim -u NONE --cmd 'set loadplugins' --cmd "set rtp^=$PWD"
```

## 4. Run the commands in order

1. `:CoderAddDeployment`. Enter `http://localhost:3000`.
2. `:CoderSignIn`. Paste the token. The prompt does not echo.
3. `:CoderWorkspaces`. Pick `test`. It says `admin/test is stopped.`
4. `:CoderStartWorkspace`. Pick `test` and wait for `test is running.`
5. `:CoderRegisterHost`. Pick `test`. The first time, it downloads the Coder CLI and checks
   its signature. Then it prints the host name, `coder-test` (or `coder-admin-test` if another entry already uses `coder-test`).

## 5. Check with ssh

In another shell:

```sh
ssh -F /tmp/nvim-try/ssh_config coder-test 'echo ok $(hostname)'
```

It prints `ok test`.

## 6. Stop the workspace

Stop `test` in the Coder UI (http://localhost:3000, workspace `test`, Stop). The plugin has
no stop command.

## 7. Clean up

```sh
rm -rf /tmp/nvim-try
cd dev/coder-podman && podman compose down
```

`down` wipes Coder completely, including a stack started from an orca-coder checkout, which uses
the same compose project. The dev README also shows how to remove the workspace
containers and volumes that Coder created.

## Troubleshooting

- **"This deployment URL cannot be used as an SSH host."** You are on v0.1.0, which rejects
  `http://` URLs and URLs with a port. Use v0.1.1 or this checkout.
- **`podman pull` fails with `403 Forbidden` on ghcr.io.** A stale `ghcr.io` login is saved in
  podman's auth file. Pull once without it:
  `echo '{}' > /tmp/a.json && podman pull --authfile /tmp/a.json ghcr.io/coder/coder:v2.40.2`.
- **The workspace build fails with `permission denied` on `/var/run/docker.sock`.** Coder
  cannot reach the podman socket. Check the socket path with
  `podman info --format '{{.Host.RemoteSocket.Path}}'` and set `PODMAN_SOCKET` if your user ID
  is not 501 (see the dev README).
- **`:CoderStartWorkspace` says `test is starting.`** The command waits only about 30 seconds.
  Run `:CoderWorkspaces` again until it says `running`, then `:CoderRegisterHost`.
- **`coder-init` says `Coder is already set up`.** That is fine. It ran again on a server that
  was set up before and changed nothing. Get a token as in step 2.
- **`coder-init FAILED`.** Read the error above that line, then run `podman compose down` and
  `up -d` again. This wipes the local Coder.
