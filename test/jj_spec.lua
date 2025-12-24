describe("jujutsu", function()
    local nvim
    local lines

    local exec_lua = function(fn, ...)
        return vim.fn.rpcrequest(nvim, "nvim_exec_lua", fn, { ... })
    end

    before_each(function()
        nvim = vim.fn.jobstart({ "nvim", "--embed", "--headless" }, { rpc = true })
        exec_lua([[require("conflict-marker").setup()]])
    end)

    after_each(function()
        vim.fn.jobstop(nvim)
    end)

    describe("detection", function()
        it("detects jujutsu conflict markers", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local has_conflict = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    -- Check if the Conflict command exists (indicates conflict was detected)
                    local commands = vim.api.nvim_buf_get_commands(0, {})
                    return commands["Conflict"] ~= nil
                ]],
                lines
            )

            assert.is_true(has_conflict)
        end)

        it("does not detect conflict in normal file", function()
            lines = {
                [[local foo = 1]],
                [[local bar = 2]],
                [[print(foo + bar)]],
            }

            local has_conflict = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    local commands = vim.api.nvim_buf_get_commands(0, {})
                    return commands["Conflict"] ~= nil
                ]],
                lines
            )

            assert.is_false(has_conflict)
        end)
    end)

    describe("highlighting", function()
        it("highlights start and end markers", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    -- Get extmarks from the highlight namespace
                    local ns = vim.api.nvim_get_namespaces()["conflict-marker.nvim/jj-hl"]
                    if not ns then
                        return { has_ns = false }
                    end

                    local extmarks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
                    local highlights = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights[row + 1] = details.hl_group
                        end
                    end

                    return {
                        has_ns = true,
                        start_hl = highlights[1],
                        end_hl = highlights[11],
                    }
                ]],
                lines
            )

            assert.is_true(result.has_ns, "Highlight namespace should exist")
            assert.equals("ConflictJjStartMarker", result.start_hl, "Start marker should be highlighted")
            assert.equals("ConflictJjEndMarker", result.end_hl, "End marker should be highlighted")
        end)

        it("highlights diff section (marker and +/- lines)", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    local ns = vim.api.nvim_get_namespaces()["conflict-marker.nvim/jj-hl"]
                    local extmarks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })

                    -- Group highlights by row, collecting all highlight groups
                    local highlights_by_row = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights_by_row[row + 1] = highlights_by_row[row + 1] or {}
                            table.insert(highlights_by_row[row + 1], details.hl_group)
                        end
                    end

                    -- Helper to check if a row has a specific highlight
                    local function has_hl(row, hl)
                        local hls = highlights_by_row[row] or {}
                        for _, h in ipairs(hls) do
                            if h == hl then return true end
                        end
                        return false
                    end

                    return {
                        diff_marker_hl = has_hl(2, "ConflictJjDiffMarker"),
                        context_has_prefix = has_hl(3, "ConflictJjPrefix"),
                        context_has_side1 = has_hl(3, "ConflictJjSide1"),
                        removed_is_excluded = has_hl(4, "ConflictJjExcluded"),
                        added_has_prefix = has_hl(5, "ConflictJjPrefix"),
                        added_has_side1 = has_hl(5, "ConflictJjSide1"),
                        context2_has_side1 = has_hl(6, "ConflictJjSide1"),
                    }
                ]],
                lines
            )

            assert.is_true(result.diff_marker_hl, "Diff marker should be highlighted")
            assert.is_true(result.context_has_prefix, "Context prefix should be dimmed")
            assert.is_true(result.context_has_side1, "Context content should be Side1")
            assert.is_true(result.removed_is_excluded, "Removed line should be excluded")
            assert.is_true(result.added_has_prefix, "Added prefix should be dimmed")
            assert.is_true(result.added_has_side1, "Added content should be Side1")
            assert.is_true(result.context2_has_side1, "Context content should be Side1")
        end)

        it("highlights snapshot section (marker and content)", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    local ns = vim.api.nvim_get_namespaces()["conflict-marker.nvim/jj-hl"]
                    local extmarks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })

                    local highlights_by_row = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights_by_row[row + 1] = highlights_by_row[row + 1] or {}
                            table.insert(highlights_by_row[row + 1], details.hl_group)
                        end
                    end

                    local function has_hl(row, hl)
                        local hls = highlights_by_row[row] or {}
                        for _, h in ipairs(hls) do
                            if h == hl then return true end
                        end
                        return false
                    end

                    return {
                        snapshot_marker_hl = has_hl(4, "ConflictJjSnapshotMarker"),
                        -- Snapshot content is Side2 (diff is Side1 since it comes first)
                        snapshot_hl_1 = has_hl(5, "ConflictJjSide2"),
                        snapshot_hl_2 = has_hl(6, "ConflictJjSide2"),
                        snapshot_hl_3 = has_hl(7, "ConflictJjSide2"),
                    }
                ]],
                lines
            )

            assert.is_true(result.snapshot_marker_hl, "Snapshot marker should be highlighted")
            assert.is_true(result.snapshot_hl_1, "Snapshot content should be Side2")
            assert.is_true(result.snapshot_hl_2, "Snapshot content should be Side2")
            assert.is_true(result.snapshot_hl_3, "Snapshot content should be Side2")
        end)

        it("highlights snapshot-style conflict with multiple sides and base", function()
            lines = {
                [[<<<<<<< conflict 1 of 1]],
                [[+++++++ side A]],
                [[content from A]],
                [[more A content]],
                [[------- base]],
                [[base content]],
                [[+++++++ side B]],
                [[content from B]],
                [[more B content]],
                [[>>>>>>> conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    local ns = vim.api.nvim_get_namespaces()["conflict-marker.nvim/jj-hl"]
                    local extmarks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })

                    local highlights_by_row = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights_by_row[row + 1] = highlights_by_row[row + 1] or {}
                            table.insert(highlights_by_row[row + 1], details.hl_group)
                        end
                    end

                    local function has_hl(row, hl)
                        local hls = highlights_by_row[row] or {}
                        for _, h in ipairs(hls) do
                            if h == hl then return true end
                        end
                        return false
                    end

                    return {
                        start_hl = has_hl(1, "ConflictJjStartMarker"),
                        snapshot_a_marker = has_hl(2, "ConflictJjSnapshotMarker"),
                        snapshot_a_content1 = has_hl(3, "ConflictJjSide1"),
                        snapshot_a_content2 = has_hl(4, "ConflictJjSide1"),
                        base_marker = has_hl(5, "ConflictJjBaseMarker"),
                        base_content = has_hl(6, "ConflictJjBase"),
                        snapshot_b_marker = has_hl(7, "ConflictJjSnapshotMarker"),
                        snapshot_b_content1 = has_hl(8, "ConflictJjSide2"),
                        snapshot_b_content2 = has_hl(9, "ConflictJjSide2"),
                        end_hl = has_hl(10, "ConflictJjEndMarker"),
                    }
                ]],
                lines
            )

            assert.is_true(result.start_hl)
            assert.is_true(result.snapshot_a_marker)
            assert.is_true(result.snapshot_a_content1, "First snapshot content should be Side1")
            assert.is_true(result.snapshot_a_content2, "First snapshot content should be Side1")
            assert.is_true(result.base_marker)
            assert.is_true(result.base_content)
            assert.is_true(result.snapshot_b_marker)
            assert.is_true(result.snapshot_b_content1, "Second snapshot content should be Side2")
            assert.is_true(result.snapshot_b_content2, "Second snapshot content should be Side2")
            assert.is_true(result.end_hl)
        end)

        it("highlights complex conflict with snapshot first and multiple diff sections", function()
            -- Snapshot comes first, so snapshot = Side1, diff = Side2
            lines = {
                [[<<<<<<< conflict 1 of 1]],
                [[+++++++ abc123 "first commit" (rebased)]],
                [[    line one]],
                [[    line two]],
                [[%%%%%%% diff from: def456 "parent commit"]],
                [[\\\\\\\\        to: ghi789 "second commit"]],
                [[     line one]],
                [[+    line three]],
                [[%%%%%%% diff from: jkl012 "another parent"]],
                [[\\\\\\\\        to: mno345 "third commit"]],
                [[     line one]],
                [[-    line two]],
                [[+    line four]],
                [[>>>>>>> conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")

                    local ns = vim.api.nvim_get_namespaces()["conflict-marker.nvim/jj-hl"]
                    local extmarks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })

                    local highlights_by_row = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights_by_row[row + 1] = highlights_by_row[row + 1] or {}
                            table.insert(highlights_by_row[row + 1], details.hl_group)
                        end
                    end

                    local function has_hl(row, hl)
                        local hls = highlights_by_row[row] or {}
                        for _, h in ipairs(hls) do
                            if h == hl then return true end
                        end
                        return false
                    end

                    return {
                        start_hl = has_hl(1, "ConflictJjStartMarker"),
                        snapshot_marker_hl = has_hl(2, "ConflictJjSnapshotMarker"),
                        snapshot_content_1 = has_hl(3, "ConflictJjSide1"),
                        snapshot_content_2 = has_hl(4, "ConflictJjSide1"),
                        diff1_marker_hl = has_hl(5, "ConflictJjDiffMarker"),
                        diff1_continuation_hl = has_hl(6, "ConflictJjDiffMarker"),
                        diff1_context_has_prefix = has_hl(7, "ConflictJjPrefix"),
                        diff1_context_has_side2 = has_hl(7, "ConflictJjSide2"),
                        diff1_added_has_side2 = has_hl(8, "ConflictJjSide2"),
                        diff2_marker_hl = has_hl(9, "ConflictJjDiffMarker"),
                        diff2_continuation_hl = has_hl(10, "ConflictJjDiffMarker"),
                        diff2_context_has_side2 = has_hl(11, "ConflictJjSide2"),
                        diff2_removed_excluded = has_hl(12, "ConflictJjExcluded"),
                        diff2_added_has_side2 = has_hl(13, "ConflictJjSide2"),
                        end_hl = has_hl(14, "ConflictJjEndMarker"),
                    }
                ]],
                lines
            )

            assert.is_true(result.start_hl)
            assert.is_true(result.snapshot_marker_hl)
            assert.is_true(result.snapshot_content_1, "Snapshot content should be Side1")
            assert.is_true(result.snapshot_content_2, "Snapshot content should be Side1")
            assert.is_true(result.diff1_marker_hl)
            assert.is_true(result.diff1_continuation_hl)
            assert.is_true(result.diff1_context_has_prefix, "Diff context should have prefix")
            assert.is_true(result.diff1_context_has_side2, "Diff context should be Side2")
            assert.is_true(result.diff1_added_has_side2, "Diff added should be Side2")
            assert.is_true(result.diff2_marker_hl)
            assert.is_true(result.diff2_continuation_hl)
            assert.is_true(result.diff2_context_has_side2, "Diff context should be Side2")
            assert.is_true(result.diff2_removed_excluded, "Removed lines should be excluded")
            assert.is_true(result.diff2_added_has_side2, "Diff added should be Side2")
            assert.is_true(result.end_hl)
        end)
    end)

    describe("commands", function()
        it("Conflict side1 reconstructs from diff (context + added lines)", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict side1")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({
                "apple",
                "grapefruit",
                "orange",
            }, result)
        end)

        it("Conflict side2 keeps snapshot content", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict side2")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({
                "APPLE",
                "GRAPE",
                "ORANGE",
            }, result)
        end)

        it("Conflict both keeps side1 followed by side2", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict both")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({
                "apple",
                "grapefruit",
                "orange",
                "APPLE",
                "GRAPE",
                "ORANGE",
            }, result)
        end)

        it("Conflict both with snapshot first and multiple diffs excludes marker lines", function()
            lines = {
                [[<<<<<<< conflict 1 of 1]],
                [[+++++++ abc123 "rebased commit"]],
                [[    content line 1]],
                [[    content line 2]],
                [[%%%%%%% diff from: parent1]],
                [[\\\\\\\\        to: child1]],
                [[     context line]],
                [[+    added line]],
                [[%%%%%%% diff from: parent2]],
                [[\\\\\\\\        to: child2]],
                [[     another context]],
                [[-    removed line]],
                [[+    another added]],
                [[>>>>>>> conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict both")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            -- Should NOT contain %%%%%%% or \\\\\\\\ marker lines
            for _, line in ipairs(result) do
                assert.is_false(line:match("^%%%%%%%%%%%%%%") ~= nil, "Should not contain %%%%%%% marker")
                assert.is_false(line:match("^\\\\\\\\\\\\\\") ~= nil, "Should not contain \\\\\\\\ marker")
            end
        end)

        it("Conflict none removes entire conflict block", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict none")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({ "" }, result)
        end)

        it("selects conflict under cursor when multiple conflicts exist", function()
            lines = {
                [[<<<<<<< Conflict 1 of 2]],
                [[%%%%%%% Changes from base to side #1]],
                [[ first]],
                [[+++++++ Contents of side #2]],
                [[FIRST]],
                [[>>>>>>> Conflict 1 of 2 ends]],
                [[<<<<<<< Conflict 2 of 2]],
                [[%%%%%%% Changes from base to side #1]],
                [[ second]],
                [[+++++++ Contents of side #2]],
                [[SECOND]],
                [[>>>>>>> Conflict 2 of 2 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    -- Position cursor in the second conflict
                    vim.api.nvim_win_set_cursor(0, { 9, 0 })
                    vim.cmd("Conflict side1")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            -- First conflict should remain, second should be resolved
            assert.is_same({
                [[<<<<<<< Conflict 1 of 2]],
                [[%%%%%%% Changes from base to side #1]],
                [[ first]],
                [[+++++++ Contents of side #2]],
                [[FIRST]],
                [[>>>>>>> Conflict 1 of 2 ends]],
                "second",
            }, result)
        end)

        it("Conflict current chooses side1 when cursor is in diff section", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    -- Position cursor in the diff section (line 4: -grape)
                    vim.api.nvim_win_set_cursor(0, { 4, 0 })
                    vim.cmd("Conflict current")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            -- Should resolve to side1 (diff reconstruction)
            assert.is_same({
                "apple",
                "grapefruit",
                "orange",
            }, result)
        end)

        it("Conflict side1 chooses first snapshot in snapshot-style conflict", function()
            lines = {
                [[<<<<<<< conflict 1 of 1]],
                [[+++++++ side A]],
                [[content from A]],
                [[------- base]],
                [[base content]],
                [[+++++++ side B]],
                [[content from B]],
                [[>>>>>>> conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict side1")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({ "content from A" }, result)
        end)

        it("Conflict side2 chooses second snapshot in snapshot-style conflict", function()
            lines = {
                [[<<<<<<< conflict 1 of 1]],
                [[+++++++ side A]],
                [[content from A]],
                [[------- base]],
                [[base content]],
                [[+++++++ side B]],
                [[content from B]],
                [[>>>>>>> conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict side2")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({ "content from B" }, result)
        end)

        it("Conflict side3 chooses third snapshot in 3-way conflict", function()
            lines = {
                [[<<<<<<< conflict 1 of 1]],
                [[+++++++ side A]],
                [[content A]],
                [[------- base]],
                [[base content]],
                [[+++++++ side B]],
                [[content B]],
                [[+++++++ side C]],
                [[content C]],
                [[>>>>>>> conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    vim.cmd("Conflict side3")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            assert.is_same({ "content C" }, result)
        end)

        it("Conflict current chooses side2 when cursor is in snapshot section", function()
            lines = {
                [[<<<<<<< Conflict 1 of 1]],
                [[%%%%%%% Changes from base to side #1]],
                [[ apple]],
                [[-grape]],
                [[+grapefruit]],
                [[ orange]],
                [[+++++++ Contents of side #2]],
                [[APPLE]],
                [[GRAPE]],
                [[ORANGE]],
                [[>>>>>>> Conflict 1 of 1 ends]],
            }

            local result = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    -- Position cursor in the snapshot section (line 9: GRAPE)
                    vim.api.nvim_win_set_cursor(0, { 9, 0 })
                    vim.cmd("Conflict current")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            -- Should resolve to side2 (snapshot content)
            assert.is_same({
                "APPLE",
                "GRAPE",
                "ORANGE",
            }, result)
        end)

        it("Conflict side1 and side2 work when snapshot comes before diff (rebase case)", function()
            -- This is the "snapshot first, diff after" case seen in some rebases
            lines = {
                [[fn main() {]],
                [[<<<<<<<]],
                [[+++++++]],
                [[    print("Hello, world!");]],
                [[    print("Goodbye, world!");]],
                [[%%%%%%%]],
                [[     print_hello();]],
                [[-    print_goodbye();]],
                [[>>>>>>>]],
                [[}]],
            }

            local result_side1 = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    -- Position cursor inside the conflict
                    vim.api.nvim_win_set_cursor(0, { 4, 0 })
                    vim.cmd("Conflict side1")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            -- side1 = snapshot content
            assert.is_same({
                [[fn main() {]],
                [[    print("Hello, world!");]],
                [[    print("Goodbye, world!");]],
                [[}]],
            }, result_side1)

            local result_side2 = exec_lua(
                [[
                    local lines = ({...})[1]
                    vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
                    vim.cmd("doautocmd BufReadPost")
                    -- Position cursor inside the conflict
                    vim.api.nvim_win_set_cursor(0, { 4, 0 })
                    vim.cmd("Conflict side2")
                    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
                ]],
                lines
            )

            -- side2 = reconstructed from diff (context lines only, no - lines)
            -- The diff line " print_hello();" becomes "print_hello();" after stripping leading space marker
            assert.is_same({
                [[fn main() {]],
                [[    print_hello();]],
                [[}]],
            }, result_side2)
        end)
    end)
end)
