<p align="center">
  <img src="assets/logo.svg" alt="herdr-nvim logo" width="128" height="128">
</p>

# herdr-nvim

Browse, preview, and attach to [Herdr Core](https://herdr.dev) terminals from Neovim.
The tree groups terminals automatically by machine and working directory.
It nests subfolders under visible parent directories and below each machine's configured `projects_dir`, even where no terminal is running in an intermediate folder.
Use an absolute `projects_dir` in a remote profile to enable that project-root grouping.
It follows the foreground process's directory, including shell `cd` changes, and falls back to the launch directory when Core can't report a current one.
Directory rows are just groups, not saved spaces or workspaces.
Press `r` on a terminal or registered machine row to rename it.
Use `:Herdr rename [address]` to prompt for a terminal's display name, or `:Herdr rename <address> <display name>` to set it directly.
The display name is stored in Core and does not change the terminal's address or CLI name.
Submitting an empty display name in the prompt restores the original.
Use `:Herdr rename-machine <machine> [new-name]` for a registered machine.
Detach its terminals first, then update any saved profiles or addresses that use the old machine name.
The sidebar defaults to 30 columns (`tree.width`) and remembers a manual resize while it stays open, even if you close the last editor split and then open a terminal.
The tree shows directory names by default and keeps full paths for same-name directories on a machine.
Press `p` in the tree or run `:Herdr paths` to toggle short and full paths.
Set `tree.path_style = "full"` if you prefer full paths on startup.
It borrows styling from Snacks Explorer or neo-tree.
The Snacks picker shows a screen preview; without Snacks it falls back to `vim.ui.select`.

Neovim reads inventory and live status through `hc connect`, and runs `hc attach` in ordinary Neovim terminal buffers.
Core owns SSH, the terminal processes, and the streaming protocol.
Use `:Herdr detach`, `:bdelete!`, or quit Neovim to detach without stopping the process.
An attached buffer closes when its Core terminal exits, including a nonzero exit code.
If you started a program from an interactive shell, quitting that program returns you to the same shell and keeps the buffer open.
`:Herdr stop` explicitly ends the whole Core terminal, including its shell if it has one.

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
| `:Herdr explore [directory]` | Find files and Core terminals in one Snacks picker. |
| `:Herdr connect [profile]` / `<leader>ac` | Select the default launch profile. |
| `:Herdr launch [command]` / `<leader>an` | Launch on the selected machine; the prompt defaults to `pi`. |
| `:Herdr attach <address>` | Attach to an address such as `work/t7`. |
| `:Herdr detach [address]` | Close the attachment buffer without stopping Core's terminal. |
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
In a terminal, Esc returns to Normal mode, where scrolling and searching use Neovim's native terminal scrollback and retain colors.
`gx` or double-click opens an HTTP(S) link under the cursor, and `i` returns to terminal input.
On attach, Herdr loads the scrollback Core still retains, up to Neovim's 100,000-line limit; output Core has already discarded cannot be recovered.
Set `history.limit` to keep fewer lines or `history.enabled = false` to skip loading existing scrollback on attach.
In the compose split, Enter in Normal mode or `<C-s>` submits; `q` hides the split and keeps the draft.
Keymaps can be changed with `keymaps`, `tree.keys`, `picker.keys`, `terminal.keys` and `compose.keys`; set a mapping to `false` to disable it.
Use `:checkhealth herdr` to check the local binary and current machine status.
For a status-line badge, enable `watch_on_startup` and use `require("herdr.state").attention()` to get the highest-priority blocked or errored live terminal and the total count.

### Files and processes picker

`:Herdr explore` searches files under Neovim's working directory and includes Core terminals from every machine.
Both pickers put terminals that need attention first, then working, then idle, then terminals without a reported status.
Viewing a completed terminal in a focused Neovim marks that turn seen here, so it displays as idle until a new completion.
A blocked terminal keeps its attention status until Core reports that it is no longer blocked.
Fuzzy match quality takes precedence when you type a search.
Use `Ctrl-g` to cycle between both, files only, and processes only.
Use `Ctrl-l` to show only files inside a directory with a live Core terminal on the machine running Neovim.
Core terminals are already live, so the filter doesn't hide remote terminals or idle Pi sessions.
Enter opens the selected file or attaches to the selected terminal, and the preview follows the result type.
The picker never reads remote files through your laptop's filesystem.
To bind it to `<leader><space>`, set `vim.keymap.set("n", "<leader><space>", "<cmd>Herdr explore<cr>")` in your Neovim config.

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
