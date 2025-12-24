local M = {}

---@class conflict-marker.PreviewOption
---@field name string "side1", "side2", "both", "none"
---@field content string[] Lines that replace conflict
---@field description string Parsed from marker

---@class conflict-marker.PreviewState
---@field bufnr integer
---@field conflict_start integer 1-indexed
---@field conflict_end integer 1-indexed
---@field original_lines string[] For restore on cancel
---@field options conflict-marker.PreviewOption[]
---@field current_index integer
---@field jj_conflict conflict-marker.JjConflict
---@field extmark_id integer|nil The extmark ID for virtual lines
---@field first_change boolean Whether first change has been applied
---@field was_modified boolean Buffer modified state before preview started
local PreviewState = {}
M.PreviewState = PreviewState

local NS = vim.api.nvim_create_namespace("conflict-marker.nvim/preview")

local HL_SELECTED = "ConflictPreviewSelected"
local HL_OPTION = "ConflictPreviewOption"
local HL_DESCRIPTION = "ConflictPreviewDescription"
local HL_REGION = "ConflictPreviewRegion"

-- Keymap definitions for preview mode
-- Note: Navigation keymaps ([x, ]x, [c, ]c) are set up globally in jj.lua
local PREVIEW_KEYMAPS = {
    { key = "h", action = "prev" },
    { key = "l", action = "next" },
    { key = "<Left>", action = "prev" },
    { key = "<Right>", action = "next" },
    { key = "<CR>", action = "confirm" },
    { key = "<Esc>", action = "cancel" },
    { key = "q", action = "cancel" },
}

---Check if the buffer is still valid
---@return boolean
function PreviewState:is_valid()
    return self.bufnr and vim.api.nvim_buf_is_valid(self.bufnr)
end

---@param opts {bufnr: integer, conflict_start: integer, conflict_end: integer, original_lines: string[], options: conflict-marker.PreviewOption[], jj_conflict: conflict-marker.JjConflict}
---@return conflict-marker.PreviewState
function PreviewState:new(opts)
    local state = {
        bufnr = opts.bufnr,
        conflict_start = opts.conflict_start,
        conflict_end = opts.conflict_end,
        original_lines = opts.original_lines,
        options = opts.options,
        current_index = 1,
        jj_conflict = opts.jj_conflict,
        extmark_id = nil,
        first_change = false,
        was_modified = false,
    }
    setmetatable(state, { __index = self })
    return state
end

---Build the options line with highlights
---@return {[1]: string, [2]: string|nil}[] Virtual text chunks with highlights
function PreviewState:build_options_virt_text()
    local chunks = {}
    for i, opt in ipairs(self.options) do
        local text, hl
        if i == self.current_index then
            text = "[" .. opt.name .. "]"
            hl = HL_SELECTED
        else
            text = " " .. opt.name .. " "
            hl = HL_OPTION
        end
        table.insert(chunks, { text, hl })
        if i < #self.options then
            table.insert(chunks, { " ", nil })
        end
    end
    return chunks
end

---Build complete virtual lines structure
---@return {[1]: string, [2]: string|nil}[][] Virtual lines array
function PreviewState:build_virt_lines()
    local current_opt = self.options[self.current_index]
    return {
        { { current_opt.description, HL_DESCRIPTION } },
        self:build_options_virt_text(),
    }
end

---Set buffer lines with common parameters
---@param lines string[]
function PreviewState:set_conflict_lines(lines)
    vim.api.nvim_buf_set_lines(
        self.bufnr,
        self.conflict_start - 1,
        self.conflict_end,
        false,
        lines
    )
    self.conflict_end = self.conflict_start + #lines - 1
end

---Create or update virtual lines UI above the conflict
---@param update boolean? If true, update existing extmark instead of creating new
function PreviewState:refresh_virtual_lines(update)
    if not self:is_valid() then
        return
    end

    local virt_lines = self:build_virt_lines()

    if update and self.extmark_id then
        -- Update existing extmark
        vim.api.nvim_buf_set_extmark(self.bufnr, NS, self.conflict_start - 1, 0, {
            id = self.extmark_id,
            virt_lines = virt_lines,
            virt_lines_above = true,
        })
    else
        -- Create new extmark
        self.extmark_id = vim.api.nvim_buf_set_extmark(self.bufnr, NS, self.conflict_start - 1, 0, {
            virt_lines = virt_lines,
            virt_lines_above = true,
        })
    end
end

---Apply highlight to the modified region
function PreviewState:highlight_region()
    if not self:is_valid() then
        return
    end

    -- Clear previous region highlights
    vim.api.nvim_buf_clear_namespace(self.bufnr, NS, 0, -1)
    self.extmark_id = nil

    -- Re-create virtual lines
    self:refresh_virtual_lines(false)

    -- Highlight each line in the preview region
    for row = self.conflict_start - 1, self.conflict_end - 1 do
        if row >= 0 then
            vim.api.nvim_buf_set_extmark(self.bufnr, NS, row, 0, {
                end_row = row + 1,
                end_col = 0,
                hl_eol = true,
                hl_group = HL_REGION,
                priority = vim.highlight.priorities.user,
            })
        end
    end
end

---Navigate to next/previous option
---@param delta integer +1 for next, -1 for previous
function PreviewState:navigate(delta)
    if not self:is_valid() then
        return
    end

    local new_index = self.current_index + delta
    local num_options = #self.options

    -- Wrap around
    if new_index < 1 then
        new_index = num_options
    elseif new_index > num_options then
        new_index = 1
    end

    self.current_index = new_index
    self:apply_preview()
    self:highlight_region()
end

---Apply current option's content to buffer preview (using undo-safe method)
---On first call, this applies the preview. On subsequent calls, we first
---restore to original, then apply the new preview. This ensures only one
---undo step is created (the final confirmation).
function PreviewState:apply_preview()
    if not self:is_valid() then
        return
    end

    local opt = self.options[self.current_index]
    if not opt then
        vim.notify("Invalid preview option index", vim.log.levels.ERROR)
        return
    end

    if self.first_change then
        -- Restore original content first (join with previous undo block)
        pcall(vim.cmd, "undojoin")
        self:set_conflict_lines(self.original_lines)
        -- Join the next change too
        pcall(vim.cmd, "undojoin")
    end

    -- Replace conflict region with preview content
    self:set_conflict_lines(opt.content)

    -- Mark that we've made the first change
    self.first_change = true
end

---Start preview mode - called once at the beginning
function PreviewState:start()
    if not self:is_valid() then
        vim.notify("Invalid buffer for preview", vim.log.levels.ERROR)
        return
    end

    -- Save buffer modified state before making changes
    self.was_modified = vim.bo[self.bufnr].modified

    -- Force a new undo block before we start making changes
    -- This separates our preview changes from any prior changes
    local ul = vim.o.undolevels
    vim.o.undolevels = ul

    -- Apply first preview (this creates the undo point we'll join to)
    self:apply_preview()

    -- Create virtual lines UI and highlight region
    self:highlight_region()

    -- Setup keymaps
    self:setup_keymaps()
end

---Setup preview keymaps
function PreviewState:setup_keymaps()
    if not self:is_valid() then
        return
    end

    local opts = { buffer = self.bufnr, nowait = true, silent = true }

    local action_callbacks = {
        prev = function()
            self:navigate(-1)
        end,
        next = function()
            self:navigate(1)
        end,
        confirm = function()
            self:confirm()
        end,
        cancel = function()
            self:cancel()
        end,
    }

    for _, keymap in ipairs(PREVIEW_KEYMAPS) do
        local callback = action_callbacks[keymap.action]
        if callback then
            vim.keymap.set("n", keymap.key, callback, opts)
        end
    end
end

---Remove preview keymaps
function PreviewState:cleanup_keymaps()
    if not self:is_valid() then
        return
    end

    for _, keymap in ipairs(PREVIEW_KEYMAPS) do
        pcall(vim.keymap.del, "n", keymap.key, { buffer = self.bufnr })
    end
end

---Clear all preview extmarks
function PreviewState:clear_extmarks()
    if not self:is_valid() then
        return
    end

    vim.api.nvim_buf_clear_namespace(self.bufnr, NS, 0, -1)
    self.extmark_id = nil
end

---Confirm selection and exit preview
function PreviewState:confirm()
    self:clear_extmarks()
    self:cleanup_keymaps()

    if not self:is_valid() then
        return
    end

    -- Buffer already has the selected content applied
    local opt = self.options[self.current_index]
    if opt then
        vim.notify("Applied: " .. opt.name, vim.log.levels.INFO)
    end
end

---Cancel preview and restore original content
function PreviewState:cancel()
    self:clear_extmarks()
    self:cleanup_keymaps()

    if not self:is_valid() then
        return
    end

    -- Use undojoin to merge restore with preview changes
    pcall(vim.cmd, "undojoin")

    -- Restore original content
    self:set_conflict_lines(self.original_lines)

    -- Restore buffer modified state
    vim.bo[self.bufnr].modified = self.was_modified

    -- Refresh JJ highlighting
    self.jj_conflict:refresh_hl_all()

    vim.notify("Preview cancelled", vim.log.levels.INFO)
end

return M
