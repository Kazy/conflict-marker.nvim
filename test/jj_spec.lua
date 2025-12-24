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
                    local highlights = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights[row + 1] = details.hl_group
                        end
                    end

                    return {
                        diff_marker_hl = highlights[2],    -- %%%%%%% line
                        context_hl = highlights[3],        -- " apple" (context)
                        removed_hl = highlights[4],        -- "-grape" (removed)
                        added_hl = highlights[5],          -- "+grapefruit" (added)
                        context2_hl = highlights[6],       -- " orange" (context)
                    }
                ]],
                lines
            )

            assert.equals("ConflictJjDiffMarker", result.diff_marker_hl, "Diff marker should be highlighted")
            assert.equals("ConflictJjDiffContext", result.context_hl, "Context line should be highlighted")
            assert.equals("ConflictJjDiffRemoved", result.removed_hl, "Removed line should be highlighted")
            assert.equals("ConflictJjDiffAdded", result.added_hl, "Added line should be highlighted")
            assert.equals("ConflictJjDiffContext", result.context2_hl, "Context line should be highlighted")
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
                    local highlights = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights[row + 1] = details.hl_group
                        end
                    end

                    return {
                        snapshot_marker_hl = highlights[4],  -- +++++++ line
                        snapshot_hl_1 = highlights[5],       -- APPLE
                        snapshot_hl_2 = highlights[6],       -- GRAPE
                        snapshot_hl_3 = highlights[7],       -- ORANGE
                    }
                ]],
                lines
            )

            assert.equals("ConflictJjSnapshotMarker", result.snapshot_marker_hl, "Snapshot marker should be highlighted")
            assert.equals("ConflictJjSnapshot", result.snapshot_hl_1, "Snapshot content should be highlighted")
            assert.equals("ConflictJjSnapshot", result.snapshot_hl_2, "Snapshot content should be highlighted")
            assert.equals("ConflictJjSnapshot", result.snapshot_hl_3, "Snapshot content should be highlighted")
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
                    local highlights = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights[row + 1] = details.hl_group
                        end
                    end

                    return {
                        start_hl = highlights[1],
                        snapshot_a_marker = highlights[2],
                        snapshot_a_content1 = highlights[3],
                        snapshot_a_content2 = highlights[4],
                        base_marker = highlights[5],
                        base_content = highlights[6],
                        snapshot_b_marker = highlights[7],
                        snapshot_b_content1 = highlights[8],
                        snapshot_b_content2 = highlights[9],
                        end_hl = highlights[10],
                    }
                ]],
                lines
            )

            assert.equals("ConflictJjStartMarker", result.start_hl)
            assert.equals("ConflictJjSnapshotMarker", result.snapshot_a_marker)
            assert.equals("ConflictJjSnapshot", result.snapshot_a_content1)
            assert.equals("ConflictJjSnapshot", result.snapshot_a_content2)
            assert.equals("ConflictJjBaseMarker", result.base_marker)
            assert.equals("ConflictJjBase", result.base_content)
            assert.equals("ConflictJjSnapshotMarker", result.snapshot_b_marker)
            assert.equals("ConflictJjSnapshot", result.snapshot_b_content1)
            assert.equals("ConflictJjSnapshot", result.snapshot_b_content2)
            assert.equals("ConflictJjEndMarker", result.end_hl)
        end)

        it("highlights complex conflict with snapshot first and multiple diff sections", function()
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
                    local highlights = {}
                    for _, mark in ipairs(extmarks) do
                        local row = mark[2]
                        local details = mark[4]
                        if details.hl_group then
                            highlights[row + 1] = details.hl_group
                        end
                    end

                    return {
                        start_hl = highlights[1],
                        snapshot_marker_hl = highlights[2],
                        snapshot_content_1 = highlights[3],
                        snapshot_content_2 = highlights[4],
                        diff1_marker_hl = highlights[5],
                        diff1_continuation_hl = highlights[6],
                        diff1_context = highlights[7],
                        diff1_added = highlights[8],
                        diff2_marker_hl = highlights[9],
                        diff2_continuation_hl = highlights[10],
                        diff2_context = highlights[11],
                        diff2_removed = highlights[12],
                        diff2_added = highlights[13],
                        end_hl = highlights[14],
                    }
                ]],
                lines
            )

            assert.equals("ConflictJjStartMarker", result.start_hl)
            assert.equals("ConflictJjSnapshotMarker", result.snapshot_marker_hl)
            assert.equals("ConflictJjSnapshot", result.snapshot_content_1)
            assert.equals("ConflictJjSnapshot", result.snapshot_content_2)
            assert.equals("ConflictJjDiffMarker", result.diff1_marker_hl)
            assert.equals("ConflictJjDiffMarker", result.diff1_continuation_hl)
            assert.equals("ConflictJjDiffContext", result.diff1_context)
            assert.equals("ConflictJjDiffAdded", result.diff1_added)
            assert.equals("ConflictJjDiffMarker", result.diff2_marker_hl)
            assert.equals("ConflictJjDiffMarker", result.diff2_continuation_hl)
            assert.equals("ConflictJjDiffContext", result.diff2_context)
            assert.equals("ConflictJjDiffRemoved", result.diff2_removed)
            assert.equals("ConflictJjDiffAdded", result.diff2_added)
            assert.equals("ConflictJjEndMarker", result.end_hl)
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
