# coder-neovim

Open a Coder workspace from Neovim. The plugin downloads the CLI binary that matches your Coder deployment and keeps it in Neovim's data directory.

The repository is https://github.com/digi-lab-io/coder-neovim.

## Install

Neovim 0.12 or newer. `curl` and `gpg` on your `PATH`. Coder 2.29.0 or newer. macOS, Linux, and Windows.

```lua
vim.pack.add({
  { src = 'https://github.com/digi-lab-io/coder-neovim', version = 'v0.1.0' },
})
```

The plugin registers its commands when Neovim starts. It does not contact a deployment until you run a command.

## Commands

When you have saved more than one deployment, a command asks you to pick one with `vim.ui.select`.

- `:CoderAddDeployment` adds a deployment URL, such as `https://coder.example.com`.
- `:CoderSignIn` opens `{deployment}/cli-auth` and asks you to paste the session token. The prompt does not echo.
- `:CoderSignOut` deletes the saved token and that deployment's CLI config directory. It still deletes the directory when the binary is already gone, and when logout fails.
- `:CoderWorkspaces` lists your workspaces.
- `:CoderStartWorkspace` starts a stopped workspace.
- `:CoderRegisterHost` registers one running workspace as an SSH host. A stopped workspace stays stopped, and the command tells you to start it first.
- `:CoderRemoveDeployment` removes the deployment, its token, its CLI files, and its SSH host block.

## Session token

The plugin stores the token in `stdpath('data')/coder-neovim/tokens/<host>` with file mode `0600`.

Changing the selected deployment clears a token you have typed and not saved, so a token from one deployment cannot be saved onto another.

The SSH config, logs, and error text leave the token out. This repository does not contain one.

## One SSH host

Registration writes one `Host` block. The name is one concrete host, for example `coder-nvim.dev.coder.com--ada--my-workspace`. It contains no `*`, `?`, or `!`.

| System | Config file |
| --- | --- |
| macOS and Linux | `~/.ssh/config` |
| Windows | `%USERPROFILE%\.ssh\config` |

`ProxyCommand` runs the downloaded binary with the same `coder ssh --stdio` flags as the [Coder extension for VS Code](https://github.com/coder/vscode-coder). The app name is `neovim`:

```
"<binary>" --global-config "<cli-config>" ssh --stdio --usage-app=neovim --disable-autostart --network-info-dir "<network-dir>" --ssh-host-prefix <prefix> %h
```

The block sets `StrictHostKeyChecking` to `no`, matching that extension, because the session goes through the Coder CLI.

Connect with `ssh` and the host name the command prints.

## CLI download and signature

The binary is stored under `stdpath('data')/coder-neovim/bin/<host>/`. Neovim waits while the download and the check run.

Before the plugin runs the binary, it checks the bytes with `gpg` against Coder's release key in `keys/coder-release.asc`. A saved version stamp is not proof that those bytes are the release from your deployment. When the check fails, the plugin deletes that binary and its marker.

A pure-Lua OpenPGP verifier would be a new dependency. This plugin uses the `gpg` program on your `PATH`, in a temporary GnuPG home, and leaves your own GnuPG home alone.

## Not in this version

This version does not create a workspace from a template, does not add a module to the Coder server, and does not install agent CLIs inside the workspace.

## Tests

```sh
lua tests/run.lua
```

## License

MIT. See [LICENSE](LICENSE).
