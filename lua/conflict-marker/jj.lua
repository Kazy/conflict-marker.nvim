local utils = require("conflict-marker.utils")

local M = {}

local CONFLICT_START = utils.CONFLICT_START
local CONFLICT_END = utils.CONFLICT_END
local JJ_DIFF_MARKER = "^%%%%%%%"
local JJ_SNAPSHOT_MARKER = "^+++++++"
local JJ_BASE_MARKER = "^-------"

local HL_START_MARKER = "ConflictJjStartMarker"
local HL_END_MARKER = "ConflictJjEndMarker"
local HL_DIFF_MARKER = "ConflictJjDiffMarker"
local HL_DIFF_CONTEXT = "ConflictJjDiffContext"
local HL_DIFF_REMOVED = "ConflictJjDiffRemoved"
local HL_DIFF_ADDED = "ConflictJjDiffAdded"
local HL_SNAPSHOT_MARKER = "ConflictJjSnapshotMarker"
local HL_SNAPSHOT = "ConflictJjSnapshot"
local HL_BASE_MARKER = "ConflictJjBaseMarker"
local HL_BASE = "ConflictJjBase"

local NS_HL = vim.api.nvim_create_namespace("conflict-marker.nvim/jj-hl")

---@class conflict-marker.JjConflict
---@field bufnr integer
local JjConflict = {}
M.JjConflict = JjConflict

---@param bufnr integer
---@return conflict-marker.JjConflict
function JjConflict:new(bufnr)
    ---@type conflict-marker.JjConflict
    local obj = {
        bufnr = bufnr,
    }
    setmetatable(obj, { __index = self })

    return obj
end

---@param fn fun()
function JjConflict:in_buf(fn)
    utils.in_buf(self.bufnr, fn)
end

---@param start integer 0-indexed start row
---@param ending integer 0-indexed end row (exclusive)
---@param group string highlight group name
function JjConflict:apply_line_highlight(start, ending, group)
    vim.api.nvim_buf_set_extmark(self.bufnr, NS_HL, start, 0, {
        end_row = ending,
        end_col = 0,
        hl_eol = true,
        hl_group = group,
        priority = vim.highlight.priorities.user - 1,
    })
end

function JjConflict:refresh_hl_all()
    vim.api.nvim_buf_clear_namespace(self.bufnr, NS_HL, 0, -1)

    local cursor = vim.fn.getpos(".")
    vim.fn.cursor(1, 1)

    while true do
        local conflict_start = 0
        self:in_buf(function()
            conflict_start = vim.fn.search(CONFLICT_START, "cW")
        end)
        if conflict_start == 0 then
            break
        end

        local conflict_end = 0
        self:in_buf(function()
            conflict_end = vim.fn.search(CONFLICT_END, "W")
        end)
        if conflict_end == 0 then
            break
        end

        -- Apply highlights for start/end markers (convert to 0-indexed)
        self:apply_line_highlight(conflict_start - 1, conflict_start, HL_START_MARKER)
        self:apply_line_highlight(conflict_end - 1, conflict_end, HL_END_MARKER)

        -- Get all lines within the conflict
        local lines = vim.api.nvim_buf_get_lines(self.bufnr, conflict_start, conflict_end - 1, false)

        -- Track current section type: nil, "diff", or "snapshot"
        local current_section = nil

        for i, line in ipairs(lines) do
            local row = conflict_start + i - 1 -- 0-indexed

            -- Check for section markers
            if line:match("^%%%%%%%%%%%%%%") then -- 7 percent signs (each escaped as %%)
                self:apply_line_highlight(row, row + 1, HL_DIFF_MARKER)
                current_section = "diff"
            elseif line:match("^\\\\\\\\\\\\\\") then -- 7 backslashes
                -- Label continuation line - treat as part of marker
                self:apply_line_highlight(row, row + 1, HL_DIFF_MARKER)
                -- current_section stays the same (still "diff")
            elseif line:match("^%+%+%+%+%+%+%+") then -- 7 plus signs
                self:apply_line_highlight(row, row + 1, HL_SNAPSHOT_MARKER)
                current_section = "snapshot"
            elseif line:match("^%-%-%-%-%-%-%-") then -- 7 dashes (base marker)
                self:apply_line_highlight(row, row + 1, HL_BASE_MARKER)
                current_section = "base"
            elseif current_section == "diff" then
                -- In diff section: highlight based on first character
                local first_char = line:sub(1, 1)
                if first_char == "-" then
                    self:apply_line_highlight(row, row + 1, HL_DIFF_REMOVED)
                elseif first_char == "+" then
                    self:apply_line_highlight(row, row + 1, HL_DIFF_ADDED)
                elseif first_char == " " then
                    self:apply_line_highlight(row, row + 1, HL_DIFF_CONTEXT)
                end
            elseif current_section == "snapshot" then
                -- In snapshot section: all lines are snapshot content
                self:apply_line_highlight(row, row + 1, HL_SNAPSHOT)
            elseif current_section == "base" then
                -- In base section: all lines are base content
                self:apply_line_highlight(row, row + 1, HL_BASE)
            end
        end
    end

    vim.fn.setpos(".", cursor)
end

function JjConflict:init()
    self:refresh_hl_all()

    local choice_map = {
        both = function()
            self:choose_both()
        end,
        none = function()
            self:choose_none()
        end,
        current = function()
            self:choose_current()
        end,
    }

    vim.api.nvim_buf_create_user_command(self.bufnr, "Conflict", function(ev)
        local arg = ev.fargs[1]

        -- Check for sideN pattern
        local side_num = arg:match("^side(%d+)$")
        if side_num then
            local n = tonumber(side_num)
            if n then
                self:choose_side_n(n)
            end
            return
        end

        -- Check static commands
        local choice = choice_map[arg]
        if not choice then
            vim.notify(
                string.format("Unknown command: %s (available: side1, side2, sideN, both, none, current)", arg),
                vim.log.levels.ERROR
            )
            return
        end

        choice()
    end, {
        nargs = 1,
        complete = function(query)
            -- Get static commands
            local completions = vim.iter(vim.tbl_keys(choice_map))
                :filter(function(x)
                    return x:sub(1, #query) == query
                end)
                :totable()

            -- Add dynamic sideN completions
            local snapshots = self:find_all_snapshots()
            for i = 1, math.max(#snapshots, 2) do
                local side_cmd = "side" .. i
                if side_cmd:sub(1, #query) == query then
                    table.insert(completions, side_cmd)
                end
            end

            table.sort(completions)
            return completions
        end,
    })
end

---@return integer? conflict_start 1-indexed
---@return integer? conflict_end 1-indexed
---@return integer? diff_marker 1-indexed
---@return integer? snapshot_marker 1-indexed
function JjConflict:find_conflict_markers()
    local conflict_start, conflict_end, diff_marker, snapshot_marker

    self:in_buf(function()
        conflict_start = vim.fn.search(CONFLICT_START, "bcnW")
        if conflict_start == 0 then
            conflict_start = nil
            return
        end

        conflict_end = vim.fn.search(CONFLICT_END, "cnW")
        if conflict_end == 0 then
            conflict_end = nil
            return
        end

        vim.fn.cursor(conflict_start, 1)
        diff_marker = vim.fn.search(JJ_DIFF_MARKER, "cnW", conflict_end)
        if diff_marker == 0 then
            diff_marker = nil
            return
        end

        snapshot_marker = vim.fn.search(JJ_SNAPSHOT_MARKER, "cnW", conflict_end)
        if snapshot_marker == 0 then
            snapshot_marker = nil
        end
    end)

    return conflict_start, conflict_end, diff_marker, snapshot_marker
end

--- Find all snapshot sections in the current conflict
--- Returns a list of {start_line, end_line} for each snapshot (1-indexed, end is exclusive)
---@return {start_line: integer, end_line: integer}[] snapshots
---@return integer? conflict_start
---@return integer? conflict_end
---@return boolean is_snapshot_style
function JjConflict:find_all_snapshots()
    local snapshots = {}
    local conflict_start, conflict_end
    local is_snapshot_style = false

    self:in_buf(function()
        conflict_start = vim.fn.search(CONFLICT_START, "bcnW")
        if conflict_start == 0 then
            return
        end

        conflict_end = vim.fn.search(CONFLICT_END, "cnW")
        if conflict_end == 0 then
            return
        end

        -- Check if this is a snapshot-style conflict (has ------- base marker)
        vim.fn.cursor(conflict_start, 1)
        if vim.fn.search(JJ_BASE_MARKER, "cnW", conflict_end) ~= 0 then
            is_snapshot_style = true
        end

        -- Find all snapshot markers
        vim.fn.cursor(conflict_start, 1)
        while true do
            local snapshot_start = vim.fn.search(JJ_SNAPSHOT_MARKER, "W", conflict_end)
            if snapshot_start == 0 then
                break
            end

            -- Find the end of this snapshot (next marker or conflict end)
            local snapshot_end = conflict_end
            local next_snapshot = vim.fn.search(JJ_SNAPSHOT_MARKER, "nW", conflict_end)
            local next_diff = vim.fn.search(JJ_DIFF_MARKER, "nW", conflict_end)
            local next_base = vim.fn.search(JJ_BASE_MARKER, "nW", conflict_end)

            if next_snapshot > 0 and next_snapshot < snapshot_end then
                snapshot_end = next_snapshot
            end
            if next_diff > 0 and next_diff < snapshot_end then
                snapshot_end = next_diff
            end
            if next_base > 0 and next_base < snapshot_end then
                snapshot_end = next_base
            end

            table.insert(snapshots, {
                start_line = snapshot_start + 1, -- Content starts after marker
                end_line = snapshot_end, -- Exclusive end
            })
        end
    end)

    return snapshots, conflict_start, conflict_end, is_snapshot_style
end

--- Choose the Nth snapshot section in the conflict
---@param n integer The snapshot number (1-indexed)
---@return boolean success
function JjConflict:choose_side_n(n)
    local snapshots, conflict_start, conflict_end, is_snapshot_style = self:find_all_snapshots()

    if not conflict_start or not conflict_end then
        vim.notify("No conflict found under cursor", vim.log.levels.WARN)
        return false
    end

    -- For snapshot-style conflicts (has ------- base), directly select the Nth snapshot
    if is_snapshot_style then
        if n < 1 or n > #snapshots then
            vim.notify(string.format("Invalid side number: %d (available: 1-%d)", n, #snapshots), vim.log.levels.WARN)
            return false
        end

        local snapshot = snapshots[n]
        local content = vim.api.nvim_buf_get_lines(self.bufnr, snapshot.start_line - 1, snapshot.end_line - 1, false)
        vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, content)
        return true
    end

    local _, _, diff_marker, snapshot_marker = self:find_conflict_markers()
    if not diff_marker or not snapshot_marker then
        vim.notify("Malformed conflict: missing diff or snapshot marker", vim.log.levels.WARN)
        return false
    end

    local snapshot_content, diff_content = self:get_both_contents(snapshot_marker, diff_marker, conflict_end)

    -- Determine which content is side1 vs side2 based on marker order
    local result
    if (snapshot_marker < diff_marker and n == 1) or (snapshot_marker >= diff_marker and n == 2) then
        result = snapshot_content
    else
        result = diff_content
    end

    vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, result)
    return true
end

function JjConflict:choose_side1()
    self:choose_side_n(1)
end

function JjConflict:choose_side2()
    self:choose_side_n(2)
end

---@param diff_marker integer
---@param diff_end integer
---@return string[] result
function JjConflict:get_diff_content(diff_marker, diff_end)
    local result = {}

    local diff_lines = vim.api.nvim_buf_get_lines(self.bufnr, diff_marker, diff_end, false)
    for _, line in ipairs(diff_lines) do
        local first_char = line:sub(1, 1)
        if first_char == " " then
            table.insert(result, line:sub(2))
        elseif first_char == "+" and not line:match("^%+%+%+%+%+%+%+") then
            table.insert(result, line:sub(2))
        end
    end

    return result
end

--- Get both snapshot and diff content from a diff-style conflict
---@param snapshot_marker integer
---@param diff_marker integer
---@param conflict_end integer
---@return string[] snapshot_content
---@return string[] diff_content
function JjConflict:get_both_contents(snapshot_marker, diff_marker, conflict_end)
    local snapshot_end, diff_end
    if snapshot_marker < diff_marker then
        snapshot_end = diff_marker - 1
        diff_end = conflict_end - 1
    else
        snapshot_end = conflict_end - 1
        diff_end = snapshot_marker - 1
    end

    local snapshot_content = vim.api.nvim_buf_get_lines(self.bufnr, snapshot_marker, snapshot_end, false)
    local diff_content = self:get_diff_content(diff_marker, diff_end)

    return snapshot_content, diff_content
end

---@return boolean success
function JjConflict:choose_both()
    local snapshots, conflict_start, conflict_end, is_snapshot_style = self:find_all_snapshots()

    if not conflict_start or not conflict_end then
        vim.notify("No conflict found under cursor", vim.log.levels.WARN)
        return false
    end

    -- For snapshot-style conflicts (has ------- base), combine all snapshots
    if is_snapshot_style then
        local result = {}
        for _, snapshot in ipairs(snapshots) do
            local content =
                vim.api.nvim_buf_get_lines(self.bufnr, snapshot.start_line - 1, snapshot.end_line - 1, false)
            vim.list_extend(result, content)
        end
        vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, result)
        return true
    end

    -- For diff-style conflicts
    local _, _, diff_marker, snapshot_marker = self:find_conflict_markers()
    if not diff_marker or not snapshot_marker then
        vim.notify("Malformed conflict: missing diff or snapshot marker", vim.log.levels.WARN)
        return false
    end

    local snapshot_content, diff_content = self:get_both_contents(snapshot_marker, diff_marker, conflict_end)

    -- Combine in correct order (side1 first, side2 second)
    local side1, side2
    if snapshot_marker < diff_marker then
        side1, side2 = snapshot_content, diff_content
    else
        side1, side2 = diff_content, snapshot_content
    end

    -- Combine both sides
    local result = vim.list_extend(side1, side2)

    -- Replace the entire conflict block
    vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, result)
    return true
end

---@return boolean success
function JjConflict:choose_none()
    local conflict_start, conflict_end = self:find_conflict_markers()
    if not conflict_start or not conflict_end then
        vim.notify("No conflict found under cursor", vim.log.levels.WARN)
        return false
    end

    -- Remove the entire conflict block
    vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, {})
    return true
end

---@return boolean success
function JjConflict:choose_current()
    -- Save cursor position before find_conflict_markers() modifies it
    local cursor_row = vim.fn.line(".")

    local conflict_start, conflict_end, diff_marker, snapshot_marker = self:find_conflict_markers()
    if not conflict_start or not conflict_end then
        vim.notify("No conflict found under cursor", vim.log.levels.WARN)
        return false
    end

    if not diff_marker or not snapshot_marker then
        vim.notify("Malformed conflict: missing diff or snapshot marker", vim.log.levels.WARN)
        return false
    end

    -- Determine which section cursor is in
    if cursor_row >= diff_marker and cursor_row < snapshot_marker then
        -- Cursor is in diff section -> choose side1
        self:choose_side1()
        return true
    elseif cursor_row >= snapshot_marker and cursor_row < conflict_end then
        -- Cursor is in snapshot section -> choose side2
        self:choose_side2()
        return true
    end

    -- If cursor is on start marker or end marker, inform user
    vim.notify("Cursor is not in a resolvable section (move to diff or snapshot content)", vim.log.levels.INFO)
    return false
end

--- Check if the buffer contains a Jujutsu conflict
--- Detects both diff-style (has %%%%%%%) and snapshot-style (has -------)
---@param bufnr integer
---@return boolean
function M.is_jj_conflict(bufnr)
    local found = false
    vim.api.nvim_buf_call(bufnr, function()
        -- Check for diff-style marker (%%%%%%%)
        if vim.fn.search(JJ_DIFF_MARKER, "ncw") ~= 0 then
            found = true
            return
        end
        -- Check for snapshot-style base marker (-------)
        if vim.fn.search(JJ_BASE_MARKER, "ncw") ~= 0 then
            found = true
            return
        end
    end)
    return found
end

return M
