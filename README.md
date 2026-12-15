<p align="center">
  <img src="assets/logo.svg" alt="herdr-nvim logo" width="128" height="128">
</p>

# herdr-nvim

Browse, preview, and attach to [Herdr Core](https://herdr.dev) terminals from Neovim.
The tree groups terminals automatically by machine and then by their launch working directory.
Directory rows are just groups, not saved spaces or workspaces.
The tree shows directory names by default and keeps full paths for same-name directories on a machine.
Press `p` in the tree or run `:Herdr paths` to toggle short and full paths.
Set `tree.path_style = "full"` if you prefer full paths on startup.
It borrows styling from Snacks Explorer or neo-tree.
The Snacks picker shows a screen preview; without Snacks it falls back to `vim.ui.select`.

Neovim reads inventory and live status through `hc connect`, and runs `hc attach` in ordinary Neovim terminal buffers.
Core owns SSH, the terminal processes, and the streaming protocol.
Deleting a buffer with `:bdelete!` or quitting Neovim detaches the client without stopping the remote process.
Only an explicit stop from the plugin ends the process.

## Setup

Use Neovim 0.12+ and Herdr Core 0.1.23 or newer, with `hc` on the laptop's `PATH`.
If needed, set `hc_bin` to an absolute path.
For a remote workspace, install the native Herdr Core release on the workspace first and make `herdr-core` discoverable on its noninteractive SSH `PATH` or at `~/.local/bin/herdr-core`.
Core 0.1.23's SSH bootstrap looks for `herdr-core`, even if `hc` already works interactively.
If your official binary is already installed as `~/.local/bin/hc`, a `herdr-core` symlink to it in the same directory is sufficient.
The SSH alias must work from the laptop with noninteractive authentication.

```lua
{
  "thomasian06/herdr-nvim",
  opts = {
    profiles = {
      { name = "work", remote = "work.dev", projects_dir = "~/projects" },
    },
  },
}
```

Use `:Herdr init work` once to register and bootstrap the existing workspace through `hc machine add work.dev --name work`.
The plugin does not request `--install`; provision the platform-native binary separately rather than relying on cross-platform install or upgrade.
Use `:Herdr connect work` thereafter to select it as the default launch machine without registering, installing, or upgrading anything.
A trusted `.nvim.lua` can set `vim.g.herdr_connection = "work"` to select the profile at startup.
Use `core_session` only for a deliberately named Core session; the old TUI `session = "main"` does not select a Core session.
The tree shows all machines registered in the current local Core, not just the default launch machine.

## Everyday use

| Command / key | Action |
| --- | --- |
| `:Herdr tree` / `<leader>aa` | Toggle with `<leader>aa`, or open the tree explicitly. |
| `:Herdr pick` / `<leader>ap` | Find a terminal; Snacks previews the selected screen. |
| `:Herdr connect [profile]` / `<leader>ac` | Select the default launch profile. |
| `:Herdr launch [command]` / `<leader>an` | Launch on the selected machine; the prompt defaults to `pi`. |
| `:Herdr attach <address>` | Attach to an address such as `work/t7`. |
| `:Herdr preview <address>` | Read a terminal's screen without attaching. |
| `:Herdr compose [address]` / `<leader>ai` | Edit a draft and submit it with Core's native send operation. |
| `:Herdr reconnect` | Reopen the Core connection and reattach visible terminals once Core can see them. |
| `:Herdr stop [address]` | End the current or named terminal's process after confirmation. |

In the tree, `a` opens a shell immediately in the selected machine or project's context, `d` confirms a stop, and `?` lists the keys.
Use `A`, `:Herdr launch`, or `<leader>an` when you want to choose a program instead.
From the tree, these actions use the selected machine and working directory rather than the default profile.
Select the `local` row to launch on your laptop even when `work` is your default.
Use Enter to open a terminal, or `s`, `S`, and `t` for a vertical split, horizontal split, or Neovim tab.
The Snacks picker also supports `<C-v>`, `<C-s>`, and `<C-t>` for those opening modes.
In a terminal, Esc returns to Normal mode, `gx` or double-click opens an HTTP(S) link under the cursor, and scrolling up or searching opens Core's history view when enabled.
Press `i` in history to return to the live terminal.
In the compose split, Enter in Normal mode or `<C-s>` submits; `q` hides the split and keeps the draft.
Keymaps can be changed with `keymaps`, `tree.keys`, `picker.keys`, `terminal.keys`, `history.keys`, and `compose.keys`; set a mapping to `false` to disable it.
Use `:checkhealth herdr` to check the local binary and current machine status.

## Moving existing Pi conversations

Core does not import TUI panes.
Verify the new runtime with a separate `pi --no-session` first: launch it, quit Neovim, and attach again in a new Neovim instance.
The standalone `hc` terminal picker can also attach to the same Core terminal.
For each conversation you choose to move, let the current turn finish, identify the exact saved Pi session, and exit the old Pi before launching `pi --session <path-or-id>` under Core in the original project directory.
Never open the same writable Pi session in both runtimes.
The Neovim cutover does not require stopping `herdr-main.service` or changing the Aimee bridge or drovr hook; drain those and any remaining panes separately.

## Development

Run `make check` with Neovim, `hc`, StyLua, Selene, and Lua Language Server installed.
The integration tests use an isolated Core session and temporary configuration, not your running terminals.

herdr-nvim is an independent plugin and is not affiliated with the Herdr or Neovim projects.
