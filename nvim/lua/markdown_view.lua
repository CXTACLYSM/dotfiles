-- Markdown drawn for reading (render-markdown.nvim): headings, code blocks,
-- tables, lists, quotes and links are drawn over the text. Reading with
-- j / k keeps the cursor line drawn too: a line that turned raw under the
-- cursor unfolded its links into whole URLs and wrapped the paragraph
-- anew, so the text jumped at every step. Insert mode and a Visual
-- selection show the raw markdown of their lines, Space M the whole buffer
-- raw and back. A long line (an agent writes a paragraph on one line)
-- wraps between words, and the next screen line of a list item starts
-- under its text, not under the bullet.
--
-- Space m shows the file as a page (md-render.nvim): the markdown is
-- rendered into a read-only buffer of its own ("README.md [render]",
-- filetype md-render) that takes the window in place of the source —
-- paragraphs reflowed to the width of the window (up to M.page_width),
-- tables boxed with their cells wrapped and no column narrower than its
-- longest word (M.fit_columns), headings marked by level (Nerd
-- Font glyphs: the page is for the terminal of the iTerm profile), no
-- line numbers; `za` or Enter fold a callout. Space m again brings the
-- source back, the cursor on the same line. The source buffer is never
-- touched, so render-markdown stays for editing. No network: a remote
-- image or a mermaid picture would need a Kitty-graphics terminal, which
-- iTerm2 is not, so md-render draws neither and asks nothing.
--
-- A ```mermaid block is drawn as a box diagram over its source
-- (lua/markdown_diagrams.lua on the engine of ascii-mermaid: flowcharts,
-- sequence, state, class and ER diagrams, gantt, pie, timeline). The
-- cursor in a block reveals its source; `nvim -R` never does. Space m
-- clears the diagrams with the rest of the drawing.

local M = {}

-- Nerd Font icons live in the Unicode Private Use Areas and come out as
-- boxes in a regular terminal font. They are stripped from every default:
-- callout titles keep their words, links lose the site icons, and the few
-- marks that matter get plain Unicode in M.config.
function M.strip_icons(value)
    if type(value) == "table" then
        local out = {}
        for key, item in pairs(value) do
            out[key] = M.strip_icons(item)
        end
        return out
    end
    if type(value) ~= "string" then
        return value
    end
    local plain = value
        :gsub("\238[\128-\191][\128-\191]", "")         -- U+E000–U+EFFF
        :gsub("\239[\128-\163][\128-\191]", "")         -- U+F000–U+F8FF
        :gsub("\243[\176-\191][\128-\191][\128-\191]", "") -- U+F0000–U+FFFFF
        :gsub("\244[\128-\143][\128-\191][\128-\191]", "") -- U+100000–U+10FFFF
    return plain == value and value or vim.trim(plain)
end

function M.config(reader)
    local defaults = M.strip_icons(require("render-markdown").default)
    -- A callout title is drawn over `[!NOTE]` without hiding it: without
    -- the icon "Note" is shorter, so it is padded to cover the raw text.
    for _, callout in pairs(defaults.callout) do
        local gap = vim.fn.strdisplaywidth(callout.raw) - vim.fn.strdisplaywidth(callout.rendered)
        callout.rendered = callout.rendered .. string.rep(" ", math.max(gap, 0))
    end
    return vim.tbl_deep_extend("force", defaults, {
        -- The sign column belongs to git hunks and diagnostics.
        sign = { enabled = false },
        -- Formulas would run an external converter (utftex, latex2text).
        latex = { enabled = false },
        heading = {
            -- `#` marks are hidden and the level shows by colour; the first
            -- level gets a band above and below, like a title.
            position = "inline",
            icons = { "" },
            border = { true, false },
            -- A band under H1 only (its colour in init.lua); the last group
            -- serves every deeper level and has no ground.
            backgrounds = { "RenderMarkdownH1Bg", "MarkdownHeadingNoBand" },
            border_virtual = true,
            left_pad = 1,
        },
        code = {
            language_icon = false,
            width = "block",
            min_width = 60,
            left_pad = 2,
            right_pad = 2,
        },
        checkbox = {
            unchecked = { icon = "☐" },
            checked = { icon = "☑" },
            custom = { todo = { rendered = "◐" } },
        },
        -- Normal, operator-pending and the command line keep the cursor
        -- line drawn (see above): render-markdown's own marks stay
        -- (anti_conceal), and so does the concealing of Tree-sitter, which
        -- hides the URL of a link and the ** of bold (concealcursor, empty
        -- by default: every mode showed it raw). `nvim -R` never shows a
        -- raw line.
        anti_conceal = { enabled = not reader, disabled_modes = { "n", "no", "c" } },
        win_options = {
            concealcursor = { rendered = "nc" },
        },
        -- Floats (K, signature help, the docs of completion) are scratch
        -- buffers sized by their text: there a code block is drawn as wide
        -- as its text, without pads, a minimum width and the bar with the
        -- language over it, so the float holds exactly its content. The
        -- cursor in a float (K again) keeps the drawing: a raw fence
        -- under it would take a row of a float sized without it.
        overrides = {
            buftype = {
                nofile = {
                    code = {
                        language = false,
                        min_width = 0,
                        left_pad = 0,
                        right_pad = 0,
                    },
                    anti_conceal = { enabled = false },
                    win_options = {
                        concealcursor = { rendered = "nc" },
                    },
                },
            },
        },
    })
end

M.diagrams = false

-- Widest rendered line of a page; a narrower window wraps to its width.
M.page_width = 100

-- md-render narrows the columns of a table wider than the page in
-- proportion to their widest cells, so a short column beside a long one
-- comes out narrower than its longest word, and the word is cut into
-- syllables ("edi" / "tor"). Such a table gets other widths here: every
-- column keeps at least its longest word, the rest of the width is shared
-- in proportion. Any other table is left to md-render as it is: one that
-- fits, one where no column falls short, one whose longest words alone
-- overflow the page.
function M.fit_columns(parsed, indent, max_width)
    local widths = parsed.col_widths
    if not max_width or #widths == 0 then
        return parsed
    end
    local sep = vim.api.nvim_strwidth("│")
    -- The line of a row: indent, then "│ " cell " " per column, then "│".
    local budget = max_width - vim.api.nvim_strwidth(indent) - #widths * (sep + 2) - sep
    local words, natural, least, wants = {}, 0, 0, 0
    for col, width in ipairs(widths) do
        local longest = 0
        local cells = { parsed.headers[col] }
        for _, row in ipairs(parsed.rows) do
            table.insert(cells, row[col])
        end
        for _, cell in ipairs(cells) do
            for word in (cell.text or ""):gmatch("%S+") do
                longest = math.max(longest, vim.api.nvim_strwidth(word))
            end
        end
        words[col] = math.min(longest, width)
        natural = natural + width
        least = least + words[col]
        -- A column wider than the page wants the page.
        wants = wants + math.min(width, budget)
    end
    if natural <= budget or least > budget then
        return parsed
    end
    -- The share md-render gives a column (markdown_table.lua); the
    -- rounding after it only adds.
    local short = false
    for col, width in ipairs(widths) do
        short = short or math.floor(math.min(width, budget) / wants * budget) < words[col]
    end
    if not short then
        return parsed
    end
    -- Over the longest words, each column gets a share of what is left in
    -- proportion to what it wants beyond them.
    wants = wants - least
    local share = wants > 0 and (budget - least) / wants or 0
    local fitted, used = {}, 0
    for col, width in ipairs(widths) do
        fitted[col] = words[col] + math.floor(share * (math.min(width, budget) - words[col]))
        used = used + fitted[col]
    end
    -- What the rounding left, a cell at a time, to the column that lacks most.
    while used < budget do
        local best, lack = nil, 0
        for col, width in ipairs(widths) do
            if width - fitted[col] > lack then
                best, lack = col, width - fitted[col]
            end
        end
        if not best then
            break
        end
        fitted[best] = fitted[best] + 1
        used = used + 1
    end
    return vim.tbl_extend("force", {}, parsed, { col_widths = fitted })
end

-- md-render dresses the window of the page (no line numbers, no sign
-- column, no list chars) with nvim_set_option_value without
-- scope = "local", that is :set: the window's own default changes too, and
-- every file opened in that window afterwards (from the panel, :e, a
-- picker), or split from it, came without line numbers until a restart.
-- It does so on Space m, on Space m back (with the values of the source)
-- and each time the page is entered: the panel's Enter enters the page's
-- window and opens the file there in one go. So the window gets back the
-- defaults of the editor (init.lua, read at setup) after Space m and
-- whenever the page leaves it, before the next buffer takes its options;
-- the page keeps its look as values of its own buffer only.
local page_options = { "number", "relativenumber", "list", "signcolumn", "foldcolumn", "statuscolumn" }
local window_defaults = {}

function M.keep_window_defaults(win)
    if not vim.api.nvim_win_is_valid(win) then
        return
    end
    for name, value in pairs(window_defaults) do
        vim.api.nvim_set_option_value(name, value, { win = win, scope = "global" })
    end
end

function M.setup()
    for _, name in ipairs(page_options) do
        window_defaults[name] = vim.api.nvim_get_option_value(name, { scope = "global" })
    end
    vim.api.nvim_create_autocmd("BufLeave", {
        group = vim.api.nvim_create_augroup("markdown_page_window", { clear = true }),
        callback = function(event)
            if vim.b[event.buf].md_render then
                M.keep_window_defaults(vim.api.nvim_get_current_win())
            end
        end,
    })

    -- `nvim -R` is for reading: no raw cursor line there, and a diagram
    -- never gives way to its source.
    local reader = vim.tbl_contains(vim.v.argv, "-R")
    require("render-markdown").setup(M.config(reader))
    local diagrams = require("markdown_diagrams")
    if diagrams.available() then
        diagrams.setup({ reader = reader })
        M.diagrams = true
    end

    vim.g.md_render_max_width = M.page_width
    -- Scaled headings are a Kitty protocol found by querying the terminal;
    -- iTerm2 has none, so the query is not sent.
    require("md-render.text_size").setup({ enabled = false })
    -- A table is drawn with its cells wrapped, as a browser draws it.
    -- md-render's own default cuts a wide cell to "…" and waits for Enter
    -- on the table to wrap it; there is no setting for the default, so the
    -- renderer is asked for the wrapped form every time, with the widths of
    -- M.fit_columns (the version is pinned, nvim-pack-lock.json).
    local tables = require("md-render.markdown_table")
    local render = tables.render
    tables.render = function(parsed, indent, max_width, _, buf_dir)
        return M.close_table(indent, render(M.fit_columns(parsed, indent, max_width), indent, max_width, true, buf_dir))
    end
    -- Code on the page is shown whole (M.whole_code); every build of a page
    -- goes through build_content, the first one and each rebuild.
    local preview = require("md-render.preview")
    local build = preview.build_content
    preview.build_content = function(source_lines, opts)
        return M.page_palette(M.whole_code(build(source_lines, opts)))
    end
    local display = require("md-render.display_utils")
    local apply = display.apply_content_to_buffer
    display.apply_content_to_buffer = function(buf, ns, content, apply_opts)
        apply(buf, ns, content, apply_opts)
        M.code_ground(buf, ns, content)
    end

    -- Wrap only at a space: a path (internal/payment/client.go) or a word
    -- with a hyphen (HTTP-клиент) is not split at its / or -. 'breakat' is
    -- global and counts only where 'linebreak' is on, all of it prose: the
    -- markdown windows of M.reading_window, the docs of completion (sized
    -- by nvim_win_text_height, lua/completion_look.lua) and the commit
    -- message of gitsigns' diff panel.
    vim.o.breakat = " \t"
    local group = vim.api.nvim_create_augroup("markdown_reading", { clear = true })
    M.page_defaults()
    vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = M.page_defaults })
    vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
        group = group,
        callback = function(event)
            local win = vim.api.nvim_get_current_win()
            if vim.api.nvim_win_get_buf(win) == event.buf then
                if vim.b[event.buf].md_render then
                    M.page_window(win)
                else
                    M.reading_window(win)
                end
            end
        end,
    })
end

-- A long markdown line wraps between words (linebreak), and the screen
-- lines of a list item after the first start under its text
-- (breakindent, list:-1 by the 'formatlistpat' of the markdown
-- ftplugin). Only in a file window: a float (K, the docs of completion)
-- is sized by its text wrapped at any character, and wrapping between
-- words would push its last line out. Values of the window for this
-- buffer only (scope = "local"): the next file of the window keeps its
-- own.
function M.reading_window(win)
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype ~= "markdown" or vim.bo[buf].buftype ~= ""
        or vim.api.nvim_win_get_config(win).relative ~= "" then
        return
    end
    for name, value in pairs({ linebreak = true, breakindent = true, breakindentopt = "list:-1" }) do
        vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
    end
end

-- md-render cuts a code line wider than the page at "…": the code was not
-- seen whole, and Enter on the block, which shows it whole, turns wrapping
-- off in the window, so the rest ran off its right edge. The page keeps
-- code whole instead: a cut line is put back from the block's own source
-- lines (md-render keeps them to colour the code, at the same columns), the
-- "…" and its underline go, and a code block is no longer expandable. The
-- window wraps such a line (M.page_window); prose keeps the width of the
-- page, so only code longer than the window wraps.
function M.whole_code(content)
    local whole = {}
    local blocks = {}
    for _, block in ipairs(content.code_blocks or {}) do
        blocks[block.start_line] = true
        for i, text in ipairs(block.source_lines or {}) do
            local row = block.start_line + i - 1
            local line = content.lines[row + 1]
            local full = line and line:sub(1, block.prefix_len or 0) .. text
            if line and line ~= full and line:sub(-#"…") == "…" then
                content.lines[row + 1] = full
                whole[row] = true
            end
        end
    end
    for _, info in ipairs(content.highlights or {}) do
        if whole[info.line] then
            local kept = {}
            for _, group in ipairs(info.groups) do
                if group.hl ~= "Underlined" then
                    -- The colour of code stopped at the cut.
                    if group.hl == "String" then
                        group.end_col = -1
                    end
                    table.insert(kept, group)
                end
            end
            info.groups = kept
        end
    end
    content.expandable_regions = vim.tbl_filter(function(region)
        return not blocks[region.start_line]
    end, content.expandable_regions or {})
    return content
end

-- md-render colours the page with groups of the whole editor: links
-- Underlined, the marks of lists and footnotes Special, the borders of
-- tables, rules and the bars of quotes FloatBorder (with the dark ground of
-- floats), code String (green wherever no parser colours it). Those cannot
-- be recoloured for the page alone, so the page gets groups of its own, in
-- the colours the buffer has for the same things (init.lua,
-- custom_highlights); a code block also gets its dark ground (M.code_ground).
local page_groups = {
    Underlined = "MarkdownPageLink",
    Special = "MarkdownPageMarker",
    FloatBorder = "MarkdownPageBorder",
    String = "MarkdownPageCode",
}

function M.page_palette(content)
    content.highlights = content.highlights or {}
    local code_rows = {}
    for _, block in ipairs(content.code_blocks or {}) do
        for row = block.start_line, block.end_line do
            code_rows[row] = true
        end
    end
    local by_line = {}
    for _, info in ipairs(content.highlights) do
        by_line[info.line] = info
        for _, group in ipairs(info.groups) do
            local own = page_groups[group.hl]
            -- String is code only on the rows of a code block (elsewhere it
            -- is a value of the front matter).
            if own and (own ~= "MarkdownPageCode" or code_rows[info.line]) then
                group.hl = own
            end
        end
    end
    -- md-render marks a link with Underlined and its URL (to be clicked) when
    -- it fills the buffer, apart from these highlights; Underlined has no
    -- colour, so the link's own goes under it.
    for _, link in ipairs(content.link_metadata or {}) do
        if not link.url:find("^obsidian://") then
            local info = by_line[link.line]
            if not info then
                info = { line = link.line, groups = {} }
                table.insert(content.highlights, info)
                by_line[link.line] = info
            end
            table.insert(info.groups, { col = link.col_start, end_col = link.col_end, hl = "MarkdownPageLink" })
        end
    end
    return content
end

-- A code block of the page on the dark ground of code, as a band across
-- the window, the wrapped rest of a long line too: a highlight of the text
-- alone stopped where each line stops. md-render's own hl_eol does not
-- reach the edge (its range ends at the last character), so the rows get
-- line highlights, in md-render's namespace: a rebuild clears them with
-- its own marks. The ground has no colour of text: a line highlight would
-- put it over the colours of the code.
function M.code_ground(buf, ns, content)
    for _, block in ipairs(content.code_blocks or {}) do
        for row = block.start_line, block.end_line do
            pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, 0, { line_hl_group = "MarkdownPageCodeGround", priority = 10 })
        end
    end
end

-- Without a theme that sets them, the page's groups fall back to the
-- editor-wide ones md-render uses.
function M.page_defaults()
    for editor, own in pairs(page_groups) do
        vim.api.nvim_set_hl(0, own, { link = editor, default = true })
    end
    vim.api.nvim_set_hl(0, "MarkdownPageCodeGround", { link = "NormalFloat", default = true })
end

-- The window of a page wraps a code line longer than it between words, the
-- rest under the line's own indentation after ↪. Values for the page only
-- (scope = "local"), as with the rest of its look.
function M.page_window(win)
    local buf = vim.api.nvim_win_get_buf(win)
    if not vim.b[buf].md_render or vim.api.nvim_win_get_config(win).relative ~= "" then
        return
    end
    for name, value in pairs({ wrap = true, linebreak = true, breakindent = true, breakindentopt = "shift:2", showbreak = "↪ " }) do
        vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
    end
end

-- md-render draws a table of the page open at the top and at the bottom:
-- the bars of the columns start at the header row and stop after the last
-- one, so the table looked cut off, and its rules ran through the bars
-- (│───│). The table gets a top and a bottom border here, and its rules
-- the joints of a box (├───┼───┤): drawn from its own first and last
-- line, so wrapped cells and any widths fit. The two new lines take the
-- border colour and the source rows of the lines next to them (the page
-- keeps its cursor and scroll in step with the source); image placements
-- in cells move down one line. Arguments and results are those of
-- md-render's markdown_table.render.
local function border(line, indent, left, joint, right)
    local body = line:sub(#indent + 1)
    local chars = vim.fn.split(body, "\\zs")
    local bars = 0
    for _, char in ipairs(chars) do
        bars = bars + (char == "│" and 1 or 0)
    end
    local out, seen = { indent }, 0
    for _, char in ipairs(chars) do
        if char == "│" then
            seen = seen + 1
            table.insert(out, seen == 1 and left or (seen == bars and right or joint))
        else
            table.insert(out, string.rep("─", vim.fn.strdisplaywidth(char)))
        end
    end
    return table.concat(out)
end

function M.close_table(indent, lines, highlights, links, images, offsets)
    if not lines or #lines == 0 or not lines[1]:sub(#indent + 1):find("^│") then
        return lines, highlights, links, images, offsets
    end
    local function rule(line)
        return line:sub(#indent + 1):find("^[│─]+$") ~= nil
    end
    for i, line in ipairs(lines) do
        if rule(line) then
            lines[i] = border(line, indent, "├", "┼", "┤")
        end
    end
    local top = border(lines[1], indent, "┌", "┬", "┐")
    local bottom = border(lines[#lines], indent, "└", "┴", "┘")
    local function colour(line)
        return { { col = #indent, end_col = #line, hl = "FloatBorder" } }
    end
    table.insert(lines, 1, top)
    table.insert(lines, bottom)
    table.insert(highlights, 1, colour(top))
    table.insert(highlights, colour(bottom))
    table.insert(links, 1, {})
    table.insert(links, {})
    if offsets then
        table.insert(offsets, 1, offsets[1] or 0)
        table.insert(offsets, offsets[#offsets] or 0)
    end
    for _, image in ipairs(images or {}) do
        image.line_offset = image.line_offset + 1
    end
    return lines, highlights, links, images, offsets
end

-- The window between the source and its page (md-render.nvim), in place.
-- md-render sets the filetype of the page with autocommands off, so the
-- key back is mapped here, once the page is in the window.
function M.page()
    local win = vim.api.nvim_get_current_win()
    require("md-render.preview").toggle()
    M.keep_window_defaults(win)
    M.page_window(win)
    local buf = vim.api.nvim_get_current_buf()
    if vim.b[buf].md_render and not vim.b[buf].markdown_page_keys then
        vim.b[buf].markdown_page_keys = true
        vim.keymap.set("n", "<leader>m", M.page, { buffer = buf, desc = "Markdown page / source" })
    end
end

function M.toggle()
    require("render-markdown").buf_toggle()
    local buf = vim.api.nvim_get_current_buf()
    vim.b[buf].markdown_raw = not vim.b[buf].markdown_raw
    if not M.diagrams then
        return
    end
    local diagrams = require("markdown_diagrams")
    if vim.b[buf].markdown_raw then
        diagrams.hide(buf)
    else
        diagrams.show(buf)
    end
end

return M
