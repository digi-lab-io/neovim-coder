<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="neovim-coder. Sign in from Neovim. The plugin downloads the CLI and registers one SSH host.">
</p>

<p align="center">
  <img src="./assets/readme/workflow.svg" width="100%" alt="Four steps: add the deployment URL, paste the session token, register the host, then use the SSH host.">
</p>

## Start

Neovim 0.12 or newer. `curl` and `gpg` on your `PATH`. Coder 2.29.0 or newer. macOS, Linux, and Windows.

```lua
vim.pack.add({
  { src = 'https://github.com/digi-lab-io/neovim-coder', version = 'v0.2.1' },
})
```

The repository is https://github.com/digi-lab-io/neovim-coder. The plugin registers its commands when Neovim starts. It does not contact a deployment until you run a command.

1. Run `:CoderAddDeployment` and add the deployment URL, for example `https://coder.example.com`.
2. Run `:CoderSignIn`. It opens `{deployment}/cli-auth` and asks you to paste the session token. The prompt does not echo. Neovim stores it in `stdpath('data')/coder-neovim/tokens/<host>`. `:CoderRegisterHost` also signs the downloaded CLI in, which keeps a copy (see below).
3. Start the workspace with `:CoderStartWorkspace` if it is stopped, then run `:CoderRegisterHost`.
4. Connect with `ssh` and the host name the command prints.

To try it against a throwaway local Coder, run [`scripts/try-local.sh`](scripts/try-local.sh) or follow [docs/try-it.md](docs/try-it.md).

Add another URL when you use more than one deployment. Each deployment keeps its own session. With more than one saved deployment, a command asks you to pick one with `vim.ui.select`.

`:CoderWorkspaces` lists workspaces. `:CoderSignOut` and `:CoderRemoveDeployment` first end the session on the Coder server, then delete what is on this computer: `:CoderSignOut` the saved token and that deployment's CLI config directory with the CLI's copy of the token; `:CoderRemoveDeployment` the deployment, its token, its CLI files (the CLI's copy included), and its SSH host block.

Ending the session calls `POST /api/v2/users/logout` on your deployment, which deletes exactly this token on the server. It needs no CLI. An already invalid token counts as signed out. If the server cannot be reached within 5 seconds or refuses, the local data is still deleted and Neovim says that the token stays valid on the server until it expires (7 days with Coder's default token lifetime). Coder's Account → Tokens page does not list this kind of session, so it cannot be revoked there.

## The host

The plugin writes one `Host` block into your OpenSSH config. The `Host` name is short, for example `coder-my-workspace`. It becomes `coder-ada-my-workspace`, then gets the deployment added, only when another entry in the file already uses that name. `HostName` stays the long `coder-nvim.dev.coder.com--ada--my-workspace`, which the Coder CLI needs. No name contains `*`, `?`, or `!`.

A block from v0.1.1 or older, whose `Host` is the long name, is replaced in place the next time you run `:CoderRegisterHost`. It is never duplicated, and it keeps the long name as a second `Host` name so anything already using it, such as an imported Orca SSH target, still connects.

| System | Config file |
| --- | --- |
| macOS and Linux | `~/.ssh/config` |
| Windows | `%USERPROFILE%\.ssh\config` |

`ProxyCommand` runs the downloaded CLI with `coder ssh --stdio`, using the same flags as the [Coder extension for VS Code](https://github.com/coder/vscode-coder). The app name is `neovim`.

Connect with `ssh` and the host name `:CoderRegisterHost` prints.

The block sets `StrictHostKeyChecking` to `no`, matching the VS Code extension, because the session goes through the Coder CLI.

## Use with OpenIDEA

The host the plugin writes works the same way in [OpenIDEA](https://github.com/l0ng-ai/openidea), with no OpenIDEA plugin. It was tested with OpenIDEA 0.1.62 on macOS using the host orca-coder writes; neovim-coder itself was not tested with it, but its block has the same options and `ProxyCommand` flags apart from `--usage-app=neovim`.

1. **Tools → SSH Configurations**, **+**, Host `coder-<workspace>` (the name `:CoderRegisterHost` prints), Authentication type **OpenSSH config and authentication agent**, **Test Connection**.
2. **File → Remote Development**, choose that configuration, set **Project directory**, **Open**. The first connection installs `openidea-server` in the workspace.

The workspace must be running: the `ProxyCommand` uses `--disable-autostart`, so start it first with `:CoderStartWorkspace`. Other tools that read `~/.ssh/config`, including `ProxyCommand`, should work the same way (not tested).

## Not in this version

You can sign in, list workspaces, start a stopped workspace, and register one running workspace.

- Creating a workspace from a template
- A module on the Coder server
- Installing agent CLIs inside the workspace

## Signature check

The plugin downloads the CLI from your deployment and checks the detached signature with `gpg` against Coder's release key before it runs the binary. The session token is stored in two places, both with file mode `0600`:

- `stdpath('data')/coder-neovim/tokens/<host>`, written by `:CoderSignIn`.
- `stdpath('data')/coder-neovim/cli/<host>/session`, in a directory with mode `0700`. `:CoderRegisterHost` runs `coder login --use-token-as-session` so that the SSH `ProxyCommand` can use the CLI, and the CLI keeps this copy.

The SSH config does not contain the token.

The binary is kept under `stdpath('data')/coder-neovim/bin/<host>/`. The check uses the `gpg` program on your `PATH`, in a temporary GnuPG home, and leaves your own GnuPG home alone. A saved version stamp is not proof that those bytes are the release. Neovim waits while the download and the check run.

## License

Apache License 2.0, see [LICENSE](LICENSE). Copyright 2026 Digital Lab Austria GmbH. Copies and changed versions must keep the [NOTICE](NOTICE) file. Third-party code keeps its own license: OpenPGP.js code, if vendored, stays under LGPL-3.0-or-later. The current version vendors none; signatures are checked with the system `gpg`.
