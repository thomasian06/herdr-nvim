local M = {}

function M.open(motion)
    local win, live = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    local address = vim.b[live].herdr_address
    if not address then
        return
    end
    local config = require("herdr.config").options.history
    require("herdr.api").read(address, config.limit, function(err, text)
        if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= live then
            return
        end
        if err then
            return vim.notify("Herdr history: " .. err, vim.log.levels.WARN)
        end
        local buf = vim.api.nvim_create_buf(false, true)
        vim.bo[buf].bufhidden = "wipe"
        vim.b[buf].herdr_address, vim.b[buf].herdr_history = address, true
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n", { plain = true }))
        vim.bo[buf].modifiable = false
        local terminal = require("herdr.terminal")
        local actions = terminal.actions()
        local function back(insert)
            if not vim.api.nvim_buf_is_valid(live) then
                return terminal.open(address, { enter = insert })
            end
            vim.api.nvim_win_set_buf(0, live)
            if insert then
                vim.cmd("startinsert")
            else
                vim.cmd("stopinsert")
            end
        end
        require("herdr.keys").apply(buf, config.keys, {
            live_insert = {
                desc = "Return to terminal (insert)",
                fn = function()
                    back(true)
                end,
            },
            live = {
                desc = "Return to terminal",
                fn = function()
                    back(false)
                end,
            },
            compose = actions.compose,
            open_link = actions.open_link,
        })
        vim.api.nvim_win_set_buf(win, buf)
        terminal.decorate(win)
        vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
        if motion and vim.api.nvim_get_current_win() == win then
            if motion == "/" or motion == "?" then
                vim.api.nvim_feedkeys(motion, "n", false)
            elseif motion ~= "" then
                vim.cmd.normal({ vim.keycode(motion), bang = true })
            end
        end
    end)
end

return M
