local M = {}

function M.check()
    local health = vim.health
    health.start("herdr-nvim: Herdr Core")
    if vim.fn.has("nvim-0.12") == 0 then
        health.error("Neovim 0.12 or newer is required")
    end
    local core = require("herdr.core")
    local bin = core.command("--version")[1]
    if vim.fn.executable(bin) ~= 1 then
        return health.error("Cannot find " .. bin, { "Install Herdr Core or set hc_bin." })
    end
    local result = vim.system(core.command("--version"), { text = true, timeout = 5000 }):wait()
    local version = vim.trim(result.stdout or "")
    local parsed = vim.version.parse(version)
    if result.code ~= 0 then
        health.error(vim.trim(result.stderr or "Could not run hc --version"))
    elseif not parsed or vim.version.lt(parsed, "0.1.23") then
        health.warn(version .. " (tested with hc 0.1.23)")
    else
        health.ok(version)
    end
    local state = require("herdr.state")
    if state.error then
        health.warn(state.error)
    end
    if not state.snapshot then
        return health.info("Run :Herdr connect or open the tree to check live machine status.")
    end
    for _, m in ipairs(state.snapshot.machines or {}) do
        local message = m.name .. " (" .. m.target .. "): " .. m.state
        if m.state == "connected" then
            health.ok(message)
        else
            health.warn(message)
        end
    end
end

return M
