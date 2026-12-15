local core = require("herdr.core")
local state = require("herdr.state")
local M = {}

function M.request(method, params, cb)
    state.when_snapshot(function(snapshot, err)
        if not snapshot then
            return cb(err)
        end
        core.request(method, params, cb)
    end)
end

function M.read(address, lines, cb)
    M.request("terminal.read", { terminal = address, lines = lines }, function(err, result)
        cb(err, result and result.text)
    end)
end

return M
