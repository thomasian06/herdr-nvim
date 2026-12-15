local M = {}

M.defaults = {
    hc_bin = "hc",
    profiles = {}, -- { name = "work", remote = "work.dev", projects_dir = "/home/coder/projects" }
    projects_dir = nil, -- default launch directory for the local machine
    keymaps = {
        toggle = "<leader>aa",
        pick = "<leader>ap",
        connect = "<leader>ac",
        launch = "<leader>an",
        compose = "<leader>ai",
    },
    tree = {
        path_style = "short", -- "short" or "full" (toggle with p)
        scrolloff = 4,
        keys = {
            ["<CR>"] = "open",
            ["o"] = "open",
            ["p"] = "paths",
            ["O"] = "open_all",
            ["<2-LeftMouse>"] = "open",
            ["l"] = "expand",
            ["h"] = "collapse",
            ["z"] = "collapse_all",
            ["Z"] = "collapse_all",
            ["s"] = "vsplit",
            ["<C-v>"] = "vsplit",
            ["S"] = "split",
            ["<C-s>"] = "split",
            ["t"] = "tab",
            ["<C-t>"] = "tab",
            ["a"] = "shell",
            ["A"] = "launch",
            ["d"] = "stop",
            ["C"] = "connect",
            ["R"] = "refresh",
            ["u"] = "refresh",
            ["<C-d>"] = "scroll_down",
            ["<C-u>"] = "scroll_up",
            ["q"] = "close",
            ["?"] = "help",
            ["g?"] = "help",
        },
    },
    picker = { keys = { ["<c-v>"] = "vsplit", ["<c-s>"] = "split", ["<c-t>"] = "tab" } },
    -- Herdr terminal buffers.
    terminal = {
        -- Enter terminal mode when entering a herdr terminal window.
        auto_insert = true,
        -- Show agent, name, status and project in each terminal window's winbar.
        winbar = true,
        -- Keys in herdr terminal buffers: lhs = action (false disables a
        -- default; { "action", mode = ... } sets the modes). Actions:
        --   normal_mode (t)            leave terminal mode; the key is not sent
        --                              to the agent (give agents that interrupt
        --                              on <Esc> another key, see the README)
        --   nav_left/down/up/right (t) move to the neighboring window (through
        --                              vim-tmux-navigator / smart-splits.nvim)
        --   history_wheel (n), history_half_page, history_page, history_line,
        --   history_up, history_top, history_search, history_search_back (n)
        --                              open Core history and scroll/search
        --   compose (n)                compose input (also global <leader>ai)
        --   open_link (n)              open an http(s) URL under the cursor (`gx` / double-click)
        keys = {
            ["<Esc>"] = "normal_mode",
            ["<C-h>"] = "nav_left",
            ["<C-j>"] = "nav_down",
            ["<C-k>"] = "nav_up",
            ["<C-l>"] = "nav_right",
            ["<ScrollWheelUp>"] = "history_wheel",
            ["<C-u>"] = "history_half_page",
            ["<C-b>"] = "history_page",
            ["<PageUp>"] = "history_page",
            ["<C-y>"] = "history_line",
            ["k"] = "history_up",
            ["gg"] = "history_top",
            ["/"] = "history_search",
            ["?"] = "history_search_back",
            ["gx"] = "open_link",
            ["<2-LeftMouse>"] = "open_link",
        },
    },
    -- Terminal history from Core (opened by the history_* terminal keys).
    history = {
        enabled = true,
        -- Most lines kept per terminal.
        limit = 5000,
        -- Keys in the history view. Actions: live_insert (back to the live
        -- terminal, typing), live (back to it), compose, open_link.
        keys = {
            ["i"] = "live_insert",
            ["a"] = "live_insert",
            ["I"] = "live_insert",
            ["A"] = "live_insert",
            ["q"] = "live",
            ["<Esc>"] = "live",
            ["gx"] = "open_link",
            ["<2-LeftMouse>"] = "open_link",
        },
    },
    -- Compose split (<leader>ai): edit an agent's input with full Neovim editing.
    compose = {
        height = 8,
        -- Actions: send (as a prompt), close (keep the draft).
        keys = {
            ["<CR>"] = "send",
            ["<C-s>"] = { "send", mode = { "n", "i" } },
            ["q"] = "close",
        },
    },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
    M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

return M
