--[[
==============================================================================
GalaxyTrader MK3 - UI Element Library
==============================================================================
The shared widget helpers of every GT screen. Styling follows the native map
panels (menu_map createObjectList / createInfoSubmenu, the logbook pager,
menu_diplomacy sort headers).

IMPORTANT: This file MUST be loaded BEFORE any UI file that uses GT_UI.
           Ensure it appears first in ui.xml.

Usage (files loaded via ui.xml share _G):
    local tbl = GT_UI.addPanelTable(frame, 3, width, frameborderId, { tabOrder = 2 })
    GT_UI.createButton(row[1], GT_UI.text(8200), { onClick = refresh })
    GT_UI.iconButton(row[2], "menu_edit", { mouseOverText = GT_UI.text(8702), onClick = rename })
==============================================================================
]]--

local GT_UI = {}

-- =============================================================================
-- CONSTANTS
-- =============================================================================

GT_UI.PAGE = 77000  -- GalaxyTrader text page

GT_UI.DEFAULTS = {
    rowHeight       = Helper.standardTextHeight,  -- menu_map config.mapRowHeight
    fontSize        = Helper.standardFontSize,    -- menu_map config.mapFontSize
    maxRowsPerPage  = 38,   -- max rows before pagination kicks in
                            -- X4 computes full table min-height even with maxVisibleHeight;
                            -- at ~26px/row + ~130px fixed rows, 38 rows ≈ 1118px which fits
                            -- the ~1192px available in the diagnose frame at 1440p.
}

-- =============================================================================
-- COLORS  (validated against X4 7.x color table)
-- =============================================================================

GT_UI.COLORS = {
    headerBg        = Color["row_title_background"],
    selectedBg      = Color["row_background_selected"],
    buttonBg        = Color["button_background_default"],
    textPositive    = Color["text_positive"],
    textNegative    = Color["text_negative"],
    textWarning     = Color["text_warning"],
    frameBg         = Color["frame_background_semitransparent"],
}

-- =============================================================================
-- STATUS HELPERS
-- =============================================================================

--- Returns the appropriate color for a status string.
--- @param status string  "PASS", "FAIL", "WARN", or anything else (nil = default)
function GT_UI.getStatusColor(status)
    if status == "PASS" then
        return GT_UI.COLORS.textPositive
    elseif status == "FAIL" then
        return GT_UI.COLORS.textNegative
    elseif status == "WARN" then
        return GT_UI.COLORS.textWarning
    end
    return nil  -- default text color
end

-- =============================================================================
-- FORMATTING
-- =============================================================================

--- Format money amount (in cents/centimes) with M/B suffixes.
--- Single source of truth -- do NOT duplicate this in other files.
--- @param amount number  Amount in cents (X4 internal format)
--- @return string  e.g. "1.5M Cr", "2.3B Cr", "42,000 Cr"
function GT_UI.formatMoney(amount)
    local credits = amount / 100
    if credits >= 1000000000 then
        return string.format("%.1fB Cr", credits / 1000000000)
    elseif credits >= 1000000 then
        return string.format("%.1fM Cr", credits / 1000000)
    else
        return ConvertMoneyString(amount, false, false, 0, true)
    end
end

--- Format an EXACT credit amount with thousand separators and "Cr" suffix.
--- No M/B compression -- use when the precise number matters (course costs,
--- transaction receipts, fee breakdowns, ...).
---
--- IMPORTANT - input units: this helper expects WHOLE CREDITS, NOT raw
--- centicredits. GetNPCBlackboard auto-converts money-typed fields from
--- centicredits to credits when reading back from player.entity (verified:
--- MD `player.money` of 427720000 returns 4277200 from the blackboard), so
--- values pulled directly off the blackboard can be passed to this helper
--- as-is. If you instead hold a raw centicredit value (e.g. from `player.money`
--- before any blackboard round-trip), divide by 100 first.
---
--- The thousand separator is implemented in pure Lua to avoid the unit
--- ambiguity in stock `ConvertMoneyString` (which silently divides by 100).
---
--- @param credits number  Whole-credit amount
--- @return string  e.g. "1,500,000 Cr"
function GT_UI.formatCreditsExact(credits)
    local n = math.floor((credits or 0) + 0.5)
    local s = tostring(n)
    local formatted, k = s, 0
    while true do
        formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
        if k == 0 then break end
    end
    return formatted .. " Cr"
end

--- Format a duration in seconds as "N min" (rounded, minimum 1).
--- @param seconds number
--- @return string  e.g. "10 min"
function GT_UI.formatDurationMin(seconds)
    local minutes = math.floor((seconds or 0) / 60 + 0.5)
    if minutes < 1 then minutes = 1 end
    return tostring(minutes) .. " min"
end

-- =============================================================================
-- LOCALIZATION
-- =============================================================================

--- Read a localized string with pcall protection. Returns the supplied fallback
--- (or a "{page,id}" placeholder) if ReadText errors or returns empty.
--- @param page number      Text page id
--- @param id   number      Text entry id
--- @param fallback string?  Optional fallback text
--- @return string
function GT_UI.safeReadText(page, id, fallback)
    if not page or not id then
        return fallback or "?"
    end
    local ok, txt = pcall(ReadText, page, id)
    if ok and txt and txt ~= "" then
        return txt
    end
    return fallback or string.format("{%d,%d}", page, id)
end

--- Substitute "%1".."%9" placeholders in one pass, so values may contain "%" themselves.
--- A placeholder without a value stays visible as "%N".
--- @param template string
--- @return string
function GT_UI.formatText(template, ...)
    local values = { ... }
    return (string.gsub(template, "%%(%d)", function(n)
        local value = values[tonumber(n)]
        return value ~= nil and tostring(value) or ("%" .. n)
    end))
end

--- GalaxyTrader text (page 77000) with its placeholders filled.
--- @param id number  Text entry id on GT_UI.PAGE
--- @return string
function GT_UI.text(id, ...)
    return GT_UI.formatText(GT_UI.safeReadText(GT_UI.PAGE, id), ...)
end

-- =============================================================================
-- STRING HELPERS
-- =============================================================================

--- Split a string by a delimiter (supports multi-char delimiters).
--- @param str string       Input string
--- @param delimiter string Delimiter (e.g. "||", ";;", ",")
--- @return table           Array of substrings
function GT_UI.split(str, delimiter)
    local result = {}
    if not str or str == "" then return result end

    if #delimiter > 1 then
        -- Multi-char delimiter: find-based
        local start = 1
        while true do
            local pos = string.find(str, delimiter, start, true)
            if pos then
                table.insert(result, string.sub(str, start, pos - 1))
                start = pos + #delimiter
            else
                table.insert(result, string.sub(str, start))
                break
            end
        end
    else
        -- Single-char delimiter
        local pattern = "([^" .. delimiter .. "]*)" .. delimiter .. "?"
        for match in string.gmatch(str .. delimiter, pattern) do
            table.insert(result, match)
        end
        -- Remove trailing empty entry
        if #result > 0 and result[#result] == "" then
            table.remove(result)
        end
    end
    return result
end

-- =============================================================================
-- TABLE CREATION
-- =============================================================================

--[[
    Creates a scrollable table with sane defaults.

    Uses reserveScrollBar = false and percentage-based column widths, which
    is the pattern used by ALL working GT UIs.  If you need reserveScrollBar
    = true, use fixed pixel widths via setColWidth() and leave at least one
    column un-set so it becomes the variable-width column.

    Parameters:
        frame       : Parent frame
        columnCount : Number of columns
        options     : {
            tabOrder          = number   (default 2)
            x                 = number   (default Helper.borderSize)
            y                 = number   (default 0)
            width             = number   (default frame usable width)
            maxVisibleHeight  = number   (default Helper.viewHeight)
            reserveScrollBar  = bool     (default false)
            highlightMode     = string   (default nil = normal)
            fontSize          = number   (default GT_UI.DEFAULTS.fontSize)
            rowHeight         = number   (default GT_UI.DEFAULTS.rowHeight)
        }

    Returns: table object
]]
function GT_UI.createScrollTable(frame, columnCount, options)
    options = options or {}

    local tbl = frame:addTable(columnCount, {
        tabOrder         = options.tabOrder or 2,
        x                = options.x or Helper.borderSize,
        y                = options.y or 0,
        width            = options.width,
        maxVisibleHeight = options.maxVisibleHeight or Helper.viewHeight,
        reserveScrollBar = (options.reserveScrollBar == true),  -- default false
        highlightMode    = options.highlightMode,
    })

    tbl:setDefaultCellProperties("text", {
        minRowHeight = options.rowHeight or GT_UI.DEFAULTS.rowHeight,
        fontsize     = options.fontSize or GT_UI.DEFAULTS.fontSize,
    })

    return tbl
end

--[[
    A table as the native info panels build theirs: inset by the container offset, on the
    subsection background, inside the shared frame border, with the map's row height and
    font size as defaults for text, buttons and button texts.

    Parameters:
        frame       : parent frame
        columnCount : number of columns
        panelWidth  : width of the panel the table is inset into
        frameborder : id of the panel's frame border (frame:addFrameBorder(...).id)
        props       : further addTable properties (tabOrder, y, maxVisibleHeight, ...)

    Returns: table object
]]
function GT_UI.addPanelTable(frame, columnCount, panelWidth, frameborder, props)
    props = props or {}
    props.x = Helper.standardContainerOffset
    props.width = panelWidth - 2 * Helper.standardContainerOffset
    props.backgroundID = "solid"
    props.backgroundColor = Color["container_subsection_background"]
    props.backgroundPadding = 0
    props.frameborder = frameborder
    local tbl = frame:addTable(columnCount, props)
    tbl:setDefaultCellProperties("text", { minRowHeight = GT_UI.DEFAULTS.rowHeight, fontsize = GT_UI.DEFAULTS.fontSize })
    tbl:setDefaultCellProperties("button", { height = GT_UI.DEFAULTS.rowHeight })
    tbl:setDefaultComplexCellProperties("button", "text", { fontsize = GT_UI.DEFAULTS.fontSize })
    return tbl
end

--[[
    Set column widths using percentages.
    Leave one column UN-set to act as the flexible column (required when
    reserveScrollBar = true, harmless when false).

    Parameters:
        tbl     : table object
        widths  : array of percents, e.g. {22, 8} sets columns 1=22%, 2=8%, rest flexible
]]
function GT_UI.setColPercents(tbl, widths)
    if not widths then return end
    for i, pct in ipairs(widths) do
        if pct and pct > 0 then
            tbl:setColWidthPercent(i, pct)
        end
    end
end

-- =============================================================================
-- HEADER / ROW CREATION
-- =============================================================================

--[[
    Add a fixed header row with text labels.

    Parameters:
        tbl         : table object
        headers     : array of strings (centered) or tables { text=, halign= }
        options     : { bgColor=, font= }

    Returns: row object
]]
function GT_UI.addHeaderRow(tbl, headers, options)
    options = options or {}

    local row = tbl:addRow(true, {
        fixed   = true,
        bgColor = options.bgColor or GT_UI.COLORS.headerBg,
    })

    for i, hdr in ipairs(headers) do
        local cell = row[i]
        if not cell then break end
        local text, halign = hdr, "center"
        if type(hdr) == "table" then
            text, halign = hdr.text or "", hdr.halign or "center"
        end
        cell:createText(text, { halign = halign, font = options.font or Helper.headerRow1Font })
    end

    return row
end

--[[
    Column header as the native sortable headers (menu_diplomacy): a button, highlighted with
    a direction arrow while it is the sort column.

    Parameters:
        cell    : header cell
        text    : column title
        options : { active = bool (this is the sort column), descending = bool, onClick = function }
]]
function GT_UI.addSortHeader(cell, text, options)
    local btn = cell:createButton({ height = Helper.sortButtonHeight,
                                    bgColor = options.active and GT_UI.COLORS.selectedBg or nil })
        :setText(text, { halign = "center" })
    if options.active then
        local arrow = Helper.scaleY(Helper.sortButtonHeight)
        btn:setIcon(options.descending and "table_arrow_inv_up" or "table_arrow_inv_down",
                    { scaling = false, width = arrow, height = arrow, x = cell:getColSpanWidth() - arrow })
    end
    local fn = options.onClick
    cell.handlers.onClick = function() fn() end
end

--[[
    Section title row as the native property sections (menu_map createPropertySection).

    Parameters:
        tbl         : table object
        title       : section title
        columnCount : number of columns to span
]]
function GT_UI.addSectionRow(tbl, title, columnCount)
    tbl:addRow(false, Helper.headerRowProperties)[1]:setColSpan(columnCount)
        :createText(title, Helper.headerRowCenteredProperties)
end

--[[
    Add a data row.

    Parameters:
        tbl          : table object
        cells        : array of strings or tables:
                       string -> left-aligned text
                       table  -> { text=, halign=, color=, cellBGColor=, wordwrap=,
                                   fontsize=, colSpan=, onClick= }
        options      : { selectable=bool (default true), bgColor=, interactive=,
                         rowData= (selectable row carrying this rowdata, e.g. an identity) }

    Returns: row object
]]
function GT_UI.addDataRow(tbl, cells, options)
    options = options or {}
    local selectable = (options.selectable ~= false)  -- default true

    local rowOpts = {}
    if options.bgColor then rowOpts.bgColor = options.bgColor end
    if options.interactive then rowOpts.interactive = true end

    local row = tbl:addRow(options.rowData or selectable, rowOpts)

    for i, cellCfg in ipairs(cells) do
        local cell = row[i]
        if not cell then break end

        if type(cellCfg) == "string" then
            cell:createText(cellCfg, { halign = "left" })
        else
            if cellCfg.colSpan then
                cell:setColSpan(cellCfg.colSpan)
            end

            local textOpts = {
                halign      = cellCfg.halign or "left",
                fontsize    = cellCfg.fontsize,
                color       = cellCfg.color,
                cellBGColor = cellCfg.cellBGColor,
                wordwrap    = cellCfg.wordwrap,
            }
            cell:createText(cellCfg.text or "", textOpts)

            if cellCfg.onClick then
                local fn = cellCfg.onClick
                cell.handlers.onClick = function()
                    fn()
                    return true
                end
            end
        end
    end

    return row
end

--[[
    Add an empty-state row spanning all columns.

    Parameters:
        tbl         : table object
        message     : string
        columnCount : number of columns to span (REQUIRED - X4 has no getColumnCount)
        options     : { halign=, fontsize= }

    Returns: row object
]]
function GT_UI.addEmptyRow(tbl, message, columnCount, options)
    options = options or {}

    local row = tbl:addRow(nil, {})
    row[1]:setColSpan(columnCount):createText(message, {
        halign   = options.halign or "center",
        fontsize = options.fontsize or GT_UI.DEFAULTS.fontSize,
    })
    return row
end

--[[
    Add a small caption row (muted color, word-wrapped). Useful as an explanatory
    note beneath a disabled button or section header.

    Cramming "label\n(reason)" into a single fixed-height row makes the second
    line overflow into the next row visually -- always render the caption on
    its own row instead.

    Parameters:
        tbl         : table object
        message     : string  (will be rendered verbatim; caller adds parens)
        options     : { halign= (default "center"), fontsize=, color=, wordwrap=, colSpan=,
                        fixed= (default true; false inside a scrolling list) }

    Returns: row object
]]
function GT_UI.addCaptionRow(tbl, message, options)
    options = options or {}

    local row = tbl:addRow(nil, { fixed = (options.fixed ~= false) })
    if options.colSpan then
        row[1]:setColSpan(options.colSpan)
    end
    row[1]:createText(message, {
        halign   = options.halign or "center",
        wordwrap = (options.wordwrap ~= false),
        color    = options.color or Color["text_inactive"],
        fontsize = options.fontsize or GT_UI.DEFAULTS.fontSize,
    })
    return row
end

-- =============================================================================
-- BUTTONS AND INPUTS
-- =============================================================================

--[[
    Create a text button in a table cell.

    Parameters:
        cell    : cell object (row[n])
        text    : button label
        options : {
            active        = bool    (default true; pass false for a disabled button)
            height        = number  (default GT_UI.DEFAULTS.rowHeight)
            bgColor       = color   (default GT_UI.COLORS.buttonBg)
            fontSize      = number  (default GT_UI.DEFAULTS.fontSize * 0.85)
            halign        = string  (default "center")
            color         = color   (text color, optional)
            mouseOverText = string  (optional)
            onClick       = function (ignored when active == false)
        }

    Returns: button object
]]
function GT_UI.createButton(cell, text, options)
    options = options or {}

    local btnConfig = {
        height  = options.height or GT_UI.DEFAULTS.rowHeight,
        bgColor = options.bgColor or GT_UI.COLORS.buttonBg,
        mouseOverText = options.mouseOverText,
    }
    if options.active == false then
        btnConfig.active = false
    end

    local btn = cell:createButton(btnConfig)

    local textOpts = {
        halign   = options.halign or "center",
        fontsize = options.fontSize or (GT_UI.DEFAULTS.fontSize * 0.85),
    }
    if options.color then textOpts.color = options.color end
    btn:setText(text, textOpts)

    if options.onClick and options.active ~= false then
        local fn = options.onClick
        cell.handlers.onClick = function()
            fn()
            return true
        end
    end

    return btn
end

--[[
    Square icon button as in the native logbook pager. The label belongs in mouseOverText.

    Parameters:
        cell    : cell object (row[n])
        icon    : icon id from libraries/icons.xml
        options : {
            mouseOverText = string
            active        = bool  (default true; false = disabled, no handler)
            selected      = bool  (marks an active toggle with the selected-row background)
            onClick       = function
        }

    Returns: button object
]]
function GT_UI.iconButton(cell, icon, options)
    options = options or {}
    local size = Helper.scaleY(GT_UI.DEFAULTS.rowHeight)
    local btn = cell:createButton({ active = options.active, mouseOverText = options.mouseOverText, scaling = false,
                                    width = size, height = size, cellBGColor = Color["row_background"],
                                    bgColor = options.selected and GT_UI.COLORS.selectedBg or nil })
        :setIcon(icon, { width = size, height = size })
    if options.onClick and options.active ~= false then
        local fn = options.onClick
        cell.handlers.onClick = function() fn() end
    end
    return btn
end

--[[
    Drop-down with the map's row height and font size.

    Parameters:
        cell        : cell object (row[n])
        options     : array of dropdown options ({ id=, text=, icon=, displayremoveoption= })
        startOption : id of the selected option
        onConfirmed : function(id)
        mouseOverText : string (optional)
]]
-- onOpen(true) when the list opens, onOpen(false) when it closes with or without a choice (optional);
-- a menu that rebuilds on a timer uses it to hold the rebuild, which would collapse the open list.
function GT_UI.dropDown(cell, options, startOption, onConfirmed, mouseOverText, onOpen)
    cell:createDropDown(options, { height = GT_UI.DEFAULTS.rowHeight, startOption = startOption, mouseOverText = mouseOverText })
        :setTextProperties({ fontsize = GT_UI.DEFAULTS.fontSize })
    cell.handlers.onDropDownConfirmed = function(_, id)
        if onOpen then onOpen(false) end
        onConfirmed(id)
    end
    if onOpen then
        cell.handlers.onDropDownActivated = function() onOpen(true) end
        cell.handlers.onDropDownDeactivated = function() onOpen(false) end
    end
end

-- =============================================================================
-- PAGINATION
-- =============================================================================

--[[
    Paginate a row set: determine page bounds and whether pagination is needed.

    Parameters:
        totalRows   : number of total rows
        currentPage : current page (1-based)
        maxPerPage  : max rows per page (default GT_UI.DEFAULTS.maxRowsPerPage)

    Returns: table {
        startIdx    = first row index (1-based)
        endIdx      = last row index (1-based)
        totalRows   = total number of rows
        totalPages  = total number of pages
        currentPage = clamped current page
        isPaginated = bool (totalRows > maxPerPage)
    }
]]
function GT_UI.paginate(totalRows, currentPage, maxPerPage)
    maxPerPage = maxPerPage or GT_UI.DEFAULTS.maxRowsPerPage

    local totalPages = math.max(1, math.ceil(totalRows / maxPerPage))
    currentPage = math.max(1, math.min(currentPage, totalPages))

    local startIdx = (currentPage - 1) * maxPerPage + 1
    local endIdx   = math.min(currentPage * maxPerPage, totalRows)

    return {
        startIdx    = startIdx,
        endIdx      = endIdx,
        totalRows   = totalRows,
        totalPages  = totalPages,
        currentPage = currentPage,
        isPaginated = (totalRows > maxPerPage),
    }
end

-- =============================================================================
-- MAP INPUT AFTER A GT CONTEXT WINDOW CLOSES
-- =============================================================================
-- While the mouse is over a menu table the map takes no clicks (menu_map onTableMouseOver sets
-- menu.picking = false; the matching mouse-out sets it back). A window that closes under the mouse
-- (its own Close/Cancel/Confirm button) never sends that mouse-out, so the map stayed deaf until another
-- menu opened. Vanilla closeContextMenu resets it, but only for its own modes; this does the same for ours.

--- Gives the map its clicks back (what vanilla closeContextMenu does for its own modes).
function GT_UI.releaseMapInput(menu)
    menu.currentMouseOverTable = nil
    if menu.holomap and menu.holomap ~= 0 then
        menu.picking = true
    end
end

local mapContextModes = {}   -- menu -> { [mode] = true }

--- Marks context menu modes as GT windows: when menu.closeContextMenu really closes one of them (every
--- way: our buttons, Esc, the frame's X, a click outside), the map gets its clicks back. Wraps
--- menu.closeContextMenu once per menu, at the first call; later calls only add modes.
function GT_UI.trackMapContextModes(menu, modes)
    local tracked = mapContextModes[menu]
    if not tracked then
        if type(menu.closeContextMenu) ~= "function" then
            return
        end
        tracked = {}
        mapContextModes[menu] = tracked
        local originalCloseContextMenu = menu.closeContextMenu
        menu.closeContextMenu = function(...)
            local ours = tracked[menu.contextMenuMode]
            local result = originalCloseContextMenu(...)
            if ours and not tracked[menu.contextMenuMode] then
                GT_UI.releaseMapInput(menu)
            end
            return result
        end
    end
    for _, mode in ipairs(modes) do
        tracked[mode] = true
    end
end

-- =============================================================================
-- MODULE EXPORT
-- =============================================================================

-- Export as global for X4 ui.xml loading (files loaded via ui.xml share _G)
_G.GT_UI = GT_UI

return GT_UI
