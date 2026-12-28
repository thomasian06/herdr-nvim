-- The Core control plane is newline-delimited JSON-RPC. Attachment is a separate
-- hc process, so the plugin never handles stream frames or remote PTYs.
local M = {}
local job, watch, next_id
local pending = {}
local epoch = 0

function M.command(...)
    return { require("herdr.config").options.hc_bin, ... }
end

function M.online()
    return job ~= nil
end

function M.close(reason)
    local old, old_watch = job, watch
    job, watch = nil, nil
    epoch = epoch + 1
    if old then
        pcall(vim.fn.jobstop, old)
    end
    if old_watch then
        pcall(vim.fn.jobstop, old_watch)
    end
    local requests = pending
    pending = {}
    for _, cb in pairs(requests) do
        cb(reason or "Core connection closed")
    end
end

function M.start(on_event, on_exit)
    if job then
        return true
    end
    local generation = epoch
    local partial, stderr = "", ""
    local ok, id = pcall(vim.fn.jobstart, M.command("connect"), {
        on_stdout = function(_, chunks)
            if generation ~= epoch then
                return
            end
            chunks[1] = partial .. (chunks[1] or "")
            partial = table.remove(chunks) or ""
            for _, line in ipairs(chunks) do
                if generation ~= epoch then
                    return
                end
                local decoded, msg = pcall(vim.json.decode, line)
                if decoded and type(msg) == "table" then
                    local cb = pending[msg.id]
                    if cb then
                        pending[msg.id] = nil
                        cb(msg.error and msg.error.message, msg.result)
                    elseif msg.method == "event" then
                        on_event(msg.params or {})
                    end
                end
            end
        end,
        on_stderr = function(_, chunks)
            stderr = (stderr .. table.concat(chunks, "\n")):sub(-4000)
        end,
        on_exit = function(_, code)
            if generation ~= epoch then
                return
            end
            local reason = vim.trim(stderr)
            if reason == "" then
                reason = "hc connect exited (" .. code .. ")"
            end
            M.close(reason)
            on_exit(reason)
        end,
    })
    if not ok or id <= 0 then
        return false, "Cannot start hc; install Herdr Core or set hc_bin"
    end
    job = id
    -- An events.subscribe request owns its stdio connection in Core 0.1.23.
    -- Keep ordinary RPC on a different connection so the event stream never
    -- blocks inventory or actions.
    local fragment = ""
    local watch_ok, watch_id = pcall(vim.fn.jobstart, M.command("connect"), {
        on_stdout = function(_, chunks)
            if generation ~= epoch then
                return
            end
            chunks[1] = fragment .. (chunks[1] or "")
            fragment = table.remove(chunks) or ""
            for _, line in ipairs(chunks) do
                local decoded, msg = pcall(vim.json.decode, line)
                if decoded and type(msg) == "table" and msg.method == "event" then
                    on_event(msg.params or {})
                end
            end
        end,
        on_exit = function()
            if generation ~= epoch then
                return
            end
            watch = nil
            vim.notify("Herdr: live events disconnected; using periodic refresh", vim.log.levels.WARN)
        end,
    })
    if watch_ok and watch_id > 0 then
        watch = watch_id
        vim.fn.chansend(watch_id, '{"jsonrpc":"2.0","id":1,"method":"events.subscribe"}\n')
    end
    return true
end

function M.request(method, params, cb)
    if not job then
        return cb("Not connected to Core")
    end
    next_id = (next_id or 0) + 1
    local id = next_id
    pending[id] = cb
    local ok, bytes = pcall(vim.fn.chansend, job, vim.json.encode({
        jsonrpc = "2.0",
        id = id,
        method = method,
        params = params or vim.empty_dict(),
    }) .. "\n")
    if not ok or bytes == 0 then
        pending[id] = nil
        return cb("Cannot write to hc connect")
    end
    vim.defer_fn(function()
        local finish = pending[id]
        pending[id] = nil
        if finish then
            finish(method .. " timed out; check Core before retrying")
        end
    end, method == "terminal.send" and 120000 or 15000)
end

return M
