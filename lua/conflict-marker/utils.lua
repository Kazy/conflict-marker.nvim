local M = {}

-- Shared conflict marker patterns
M.CONFLICT_START = "^<<<<<<<"
M.CONFLICT_END = "^>>>>>>>"

---returns first target which is in range [from, to]
---@param from integer
---@param to integer
---@param ... integer
---@return integer?
function M.target_in_range(from, to, ...)
    local arg = { ... }
    for _, v in ipairs(arg) do
        if v >= from and v <= to then
            return v
        end
    end

    return nil
end

---Execute a function in the context of a specific buffer
---@param bufnr integer
---@param fn fun()
function M.in_buf(bufnr, fn)
    vim.api.nvim_buf_call(bufnr, fn)
end

return M
