local utils = require("conflict-marker.utils")

local M = {}

local CONFLICT_START = "^<<<<<<<"
local CONFLICT_END = "^>>>>>>>"
local JJ_DIFF_MARKER = "^%%%%%%%"
local JJ_SNAPSHOT_MARKER = "^+++++++"
local JJ_BASE_MARKER = "^-------"
local JJ_LABEL_CONTINUATION = "^%\\%\\%\\%\\%\\%\\%"  -- \\\\\\\ (7 backslashes)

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
    vim.api.nvim_buf_call(self.bufnr, fn)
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
            local row = conflict_start + i - 1  -- 0-indexed

            -- Check for section markers
            if line:match("^%%%%%%%%%%%%%%") then  -- 7 percent signs (each escaped as %%)
                self:apply_line_highlight(row, row + 1, HL_DIFF_MARKER)
                current_section = "diff"
            elseif line:match("^\\\\\\\\\\\\\\") then  -- 7 backslashes
                -- Label continuation line - treat as part of marker
                self:apply_line_highlight(row, row + 1, HL_DIFF_MARKER)
                -- current_section stays the same (still "diff")
            elseif line:match("^%+%+%+%+%+%+%+") then  -- 7 plus signs
                self:apply_line_highlight(row, row + 1, HL_SNAPSHOT_MARKER)
                current_section = "snapshot"
            elseif line:match("^%-%-%-%-%-%-%-") then  -- 7 dashes (base marker)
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
    local augroup = vim.api.nvim_create_augroup(string.format("conflict-marker.nvim/JjConflict:init%d", self.bufnr), {})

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
            self:choose_side_n(tonumber(side_num))
            return
        end

        -- Check static commands
        local choice = choice_map[arg]
        if not choice then
            print("unknown command")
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

---@return integer?, integer?, integer?, integer? conflict_start, conflict_end, diff_marker, snapshot_marker (1-indexed)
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
---@return table[] snapshots, integer? conflict_start, integer? conflict_end, boolean is_snapshot_style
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
                start_line = snapshot_start + 1,  -- Content starts after marker
                end_line = snapshot_end,           -- Exclusive end
            })
        end
    end)

    return snapshots, conflict_start, conflict_end, is_snapshot_style
end

--- Choose the Nth snapshot section in the conflict
---@param n integer The snapshot number (1-indexed)
function JjConflict:choose_side_n(n)
    local snapshots, conflict_start, conflict_end, is_snapshot_style = self:find_all_snapshots()

    if not conflict_start or not conflict_end then
        return
    end

    -- For snapshot-style conflicts (has ------- base), directly select the Nth snapshot
    if is_snapshot_style then
        if n > #snapshots or n < 1 then
            return  -- Invalid side number
        end

        local snapshot = snapshots[n]
        local content = vim.api.nvim_buf_get_lines(self.bufnr, snapshot.start_line - 1, snapshot.end_line - 1, false)
        vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, content)
        return
    end

    -- For diff-style conflicts
    local _, _, diff_marker, snapshot_marker = self:find_conflict_markers()
    if not diff_marker or not snapshot_marker then
        return
    end

    local result = {}

    -- Check if snapshot comes before diff (rebase case) or after (simple case)
    if snapshot_marker < diff_marker then
        -- Snapshot first, diff after (rebase case)
        if n == 1 then
            -- side1 = snapshot content
            result = vim.api.nvim_buf_get_lines(self.bufnr, snapshot_marker, diff_marker - 1, false)
        elseif n == 2 then
            -- side2 = reconstructed from diff (context + added, skip removed and markers)
            local diff_lines = vim.api.nvim_buf_get_lines(self.bufnr, diff_marker, conflict_end - 1, false)
            for _, line in ipairs(diff_lines) do
                local first_char = line:sub(1, 1)
                if first_char == " " then
                    table.insert(result, line:sub(2))
                elseif first_char == "+" and not line:match("^%+%+%+%+%+%+%+") then
                    table.insert(result, line:sub(2))
                end
            end
        end
    else
        -- Diff first, snapshot after (simple case)
        if n == 1 then
            -- side1 = reconstructed from diff
            local diff_lines = vim.api.nvim_buf_get_lines(self.bufnr, diff_marker, snapshot_marker - 1, false)
            for _, line in ipairs(diff_lines) do
                local first_char = line:sub(1, 1)
                if first_char == " " then
                    table.insert(result, line:sub(2))
                elseif first_char == "+" and not line:match("^%+%+%+%+%+%+%+") then
                    table.insert(result, line:sub(2))
                end
            end
        elseif n == 2 then
            -- side2 = snapshot content
            result = vim.api.nvim_buf_get_lines(self.bufnr, snapshot_marker, conflict_end - 1, false)
        end
    end

    vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, result)
end

function JjConflict:choose_side1()
    self:choose_side_n(1)
end

function JjConflict:choose_side2()
    self:choose_side_n(2)
end

function JjConflict:choose_both()
    local snapshots, conflict_start, conflict_end, is_snapshot_style = self:find_all_snapshots()

    if not conflict_start or not conflict_end then
        return
    end

    -- For snapshot-style conflicts (has ------- base), combine all snapshots
    if is_snapshot_style then
        local result = {}
        for _, snapshot in ipairs(snapshots) do
            local content = vim.api.nvim_buf_get_lines(self.bufnr, snapshot.start_line - 1, snapshot.end_line - 1, false)
            vim.list_extend(result, content)
        end
        vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, result)
        return
    end

    -- For diff-style conflicts
    local _, _, diff_marker, snapshot_marker = self:find_conflict_markers()
    if not diff_marker or not snapshot_marker then
        return
    end

    local side1 = {}
    local side2 = {}

    -- Check if snapshot comes before diff (rebase case) or after (simple case)
    if snapshot_marker < diff_marker then
        -- Snapshot first, diffs after (rebase case)
        -- side1 = snapshot content (from snapshot_marker to diff_marker)
        side1 = vim.api.nvim_buf_get_lines(self.bufnr, snapshot_marker, diff_marker - 1, false)

        -- side2 = reconstructed from all diffs (context + added lines, skip markers and removed)
        local all_lines = vim.api.nvim_buf_get_lines(self.bufnr, diff_marker, conflict_end - 1, false)
        for _, line in ipairs(all_lines) do
            local first_char = line:sub(1, 1)
            if first_char == " " then
                table.insert(side2, line:sub(2))
            elseif first_char == "+" and not line:match("^%+%+%+%+%+%+%+") then
                table.insert(side2, line:sub(2))
            end
            -- Skip: -, %, \ (markers and removed lines)
        end
    else
        -- Diff first, snapshot after (simple case)
        -- Reconstruct side 1 from diff
        local diff_lines = vim.api.nvim_buf_get_lines(self.bufnr, diff_marker, snapshot_marker - 1, false)
        for _, line in ipairs(diff_lines) do
            local first_char = line:sub(1, 1)
            if first_char == " " then
                table.insert(side1, line:sub(2))
            elseif first_char == "+" and not line:match("^%+%+%+%+%+%+%+") then
                table.insert(side1, line:sub(2))
            end
        end

        -- side2 = snapshot content
        side2 = vim.api.nvim_buf_get_lines(self.bufnr, snapshot_marker, conflict_end - 1, false)
    end

    -- Combine both sides
    local result = vim.list_extend(side1, side2)

    -- Replace the entire conflict block
    vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, result)
end

function JjConflict:choose_none()
    local conflict_start, conflict_end = self:find_conflict_markers()
    if not conflict_start or not conflict_end then
        return
    end

    -- Remove the entire conflict block
    vim.api.nvim_buf_set_lines(self.bufnr, conflict_start - 1, conflict_end, false, {})
end

function JjConflict:choose_current()
    -- Save cursor position before find_conflict_markers() modifies it
    local cursor_row = vim.fn.line(".")

    local conflict_start, conflict_end, diff_marker, snapshot_marker = self:find_conflict_markers()
    if not conflict_start or not conflict_end or not diff_marker or not snapshot_marker then
        return
    end

    -- Determine which section cursor is in
    if cursor_row >= diff_marker and cursor_row < snapshot_marker then
        -- Cursor is in diff section -> choose side1
        self:choose_side1()
    elseif cursor_row >= snapshot_marker and cursor_row < conflict_end then
        -- Cursor is in snapshot section -> choose side2
        self:choose_side2()
    end
    -- If cursor is on start marker or end marker, do nothing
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
