"""Fleet screen browsing: search, filters, sorting, grouping, paging and selection.

Same seam as test_fleet_ui.py: the real fleet Lua modules inside the MapMenu double, driven
through the rendered controls (search box, dropdowns, header buttons, check boxes, page buttons).
"""
import pytest

from test_fleet_ui import make_ui, run, ui  # noqa: F401  (pytest fixtures)

NO_MATCH, EMPTY = 8694, 8605


def test_search_matches_ship_name_id_or_pilot_with_any_characters(ui):
    run(ui, r'''openFleet()
        respond({ mdShip(1, { name = "Alpha %s (x)", idcode = "AAA-111", pilotName = "Zoe" }),
                  mdShip(2, { name = "Bravo", idcode = "BBB-222", pilotName = "Ünïcödé [.*]" }),
                  mdShip(3, { name = "Charlie", idcode = "CCC-333", pilotName = "Kim" }) })
        tick(2)
        local function names()
            local list = {}
            for _, r in ipairs(shipRows()) do list[#list + 1] = r.cells[1]:match("^(.*) %(") end
            return table.concat(list, ",")
        end
        search("%s (")
        tick(2)
        assert(names() == "Alpha %s (x)", names())
        assert(searchText() == "%s (", "search text stays in the box")
        search("bbb-2"); tick(2)
        assert(names() == "Bravo", "ship id, case-insensitive: " .. names())
        search("  [.*] "); tick(2)
        assert(names() == "Bravo", "pilot name, plain text, trimmed: " .. names())
        search("nothing like it"); tick(2)
        assert(#shipRows() == 0)
        local text = frameText()
        assert(text:find(T(8694), 1, true) and not text:find(T(8605), 1, true), "no match is not an empty fleet")
        search(""); tick(2)
        assert(names() == "Alpha %s (x),Bravo,Charlie", names())''')


SORT_SHIPS = '''
    respond({ mdShip(1, { name = "Delta", role = "GalaxyTraderMK3", pilotName = "Ann" }),
              mdShip(2, { name = "Alpha", idcode = "GT-900", role = "GalaxyTraderMK1", pilotName = "Cid" }),
              mdShip(3, { name = "Charlie", role = "GalaxyTraderMK1", pilotName = "Ann" }),
              mdShip(4, { name = "Bravo", role = "GalaxyTraderMK2", pilot = false, pilotName = false }),
              mdShip(5, { name = "alpha", idcode = "GT-100", role = "GalaxyTraderMK1", pilotName = "Cid" }) })
    tick(2)
    function order()
        local list = {}
        for _, r in ipairs(shipRows()) do list[#list + 1] = r.cells[1]:match("^(.*) %(") end
        return table.concat(list, ",")
    end
'''


def test_columns_sort_both_ways_with_stable_tie_breaking(ui):
    run(ui, f'''openFleet()
        {SORT_SHIPS}
        assert(order() == "alpha,Alpha,Bravo,Charlie,Delta", "default: name, then id code: " .. order())
        clickButton(T(8602)); tick(2)
        assert(order() == "alpha,Alpha,Charlie,Bravo,Delta", "role ascending, ties by name: " .. order())
        clickButton(T(8602) .. " ^"); tick(2)
        assert(order() == "Delta,Bravo,alpha,Alpha,Charlie", "role descending, ties still by name: " .. order())
        clickButton(T(8101)); tick(2)
        assert(order() == "Bravo,Charlie,Delta,alpha,Alpha", "pilot: no pilot first: " .. order())
        clickButton(T(8102)); tick(2)
        assert(order() == "alpha,Alpha,Bravo,Charlie,Delta")
        clickButton(T(8102) .. " ^"); tick(2)
        assert(order() == "Delta,Charlie,Bravo,alpha,Alpha", order())
        assert(hasButton(T(8102) .. " v"), "direction is shown as text")''')


def test_role_filter_offers_the_fleet_roles_with_counts(ui):
    run(ui, f'''openFleet()
        {SORT_SHIPS}
        local options, start = dropdownOptions("all")
        assert(start == "all")
        local texts = {{}}
        for _, o in ipairs(options) do texts[#texts + 1] = o.id .. "=" .. o.text end
        assert(table.concat(texts, ";") == "all=" .. T(8689)
            .. ";GalaxyTraderMK1=" .. T(8688):gsub("%%1", "GalaxyTrader MK1 Sales"):gsub("%%2", "3")
            .. ";GalaxyTraderMK2=" .. T(8688):gsub("%%1", "GalaxyTrader MK2 Distribution"):gsub("%%2", "1")
            .. ";GalaxyTraderMK3=" .. T(8688):gsub("%%1", "GalaxyTrader MK3 Trader"):gsub("%%2", "1"), table.concat(texts, ";"))
        choose("GalaxyTraderMK1"); tick(2)
        assert(order() == "alpha,Alpha,Charlie", order())
        assert(select(2, dropdownOptions("all")) == "GalaxyTraderMK1")
        search("char"); tick(2)
        assert(order() == "Charlie", "search and filter combine: " .. order())
        search(""); clickButton(T(8200))
        respond({{ mdShip(1, {{ name = "Delta", role = "GalaxyTraderMK3" }}) }}); tick(2)
        local after, active = dropdownOptions("all")
        assert(active == "GalaxyTraderMK1" and after[#after].id == "GalaxyTraderMK1", "an active filter stays visible")
        assert(after[#after].text == T(8688):gsub("%%1", "GalaxyTraderMK1"):gsub("%%2", "0"), after[#after].text)
        assert(#shipRows() == 0 and frameText():find(T(8694), 1, true))
        choose("all"); tick(2)
        assert(order() == "Delta")''')


BOSS = "18446744073709550001"
FLEET = f'''
    local argon = {{ homeSector = "600", homeSectorName = "Argon Prime" }}
    local function with(base, extra) local t = {{}} for k, v in pairs(base) do t[k] = v end for k, v in pairs(extra) do t[k] = v end return t end
    respond({{ mdShip(1, with(argon, {{ name = "Boss" }})),
               mdShip(2, with(argon, {{ name = "Wing A", sub = true, commander = "{BOSS}", commanderName = "Boss" }})),
               mdShip(3, with(argon, {{ name = "Wing B", sub = true, commander = "{BOSS}", commanderName = "Boss" }})),
               mdShip(4, with(argon, {{ name = "Solo", role = "GalaxyTraderMK1", homeStation = "500", homeStationName = "Trade Hub" }})),
               mdShip(5, {{ name = "Lone", role = "GalaxyTraderMK2", homeSector = "601", homeSectorName = "Hatikvah" }}) }})
    tick(2)
    function header(name, count) return (T(8688):gsub("%%1", name):gsub("%%2", tostring(count))) end
    function layout()
        local parts = {{}}
        for _, e in ipairs(listEntries()) do
            parts[#parts + 1] = e.ship and e.name:match("^(.*) %(") or ("[" .. e.text .. "]")
        end
        return table.concat(parts, ",")
    end
'''


def test_grouping_by_commander_home_and_role_includes_independent_ships(ui):
    run(ui, f'''openFleet()
        {FLEET}
        assert(layout() == "Boss,Lone,Solo,Wing A,Wing B", "no grouping by default: " .. layout())
        choose("commander"); tick(2)
        assert(layout() == "[" .. header("Boss (GT-001)", 3) .. "],Boss,Wing A,Wing B,[" .. header(T(8685), 2) .. "],Lone,Solo", layout())
        choose("homeStation"); tick(2)
        assert(layout() == "[" .. header("Trade Hub", 1) .. "],Solo,[" .. header(T(8686), 4) .. "],Boss,Lone,Wing A,Wing B", layout())
        choose("homeSector"); tick(2)
        assert(layout() == "[" .. header("Argon Prime", 4) .. "],Boss,Solo,Wing A,Wing B,[" .. header("Hatikvah", 1) .. "],Lone", layout())
        choose("role"); tick(2)
        assert(layout() == "[" .. header("GalaxyTrader MK1 Sales", 1) .. "],Solo,[" .. header("GalaxyTrader MK2 Distribution", 1)
            .. "],Lone,[" .. header("GalaxyTrader MK3 Trader", 3) .. "],Boss,Wing A,Wing B", layout())
        choose("none"); tick(2)
        assert(layout() == "Boss,Lone,Solo,Wing A,Wing B")''')


def test_group_totals_follow_search_and_filters_and_regrouping_writes_nothing(ui):
    run(ui, f'''openFleet()
        {FLEET}
        choose("homeSector"); choose("GalaxyTraderMK3"); tick(2)
        assert(layout() == "[" .. header("Argon Prime", 3) .. "],Boss,Wing A,Wing B", layout())
        search("wing"); tick(2)
        assert(layout() == "[" .. header("Argon Prime", 2) .. "],Wing A,Wing B", layout())
        assert(select(2, dropdownOptions("commander")) == "homeSector")
        local events = #uiEvents
        for _, g in ipairs({{ "commander", "homeStation", "role", "none" }}) do choose(g); tick(2) end
        assert(#requests == 1, "regrouping requests no new snapshot")
        assert(blackboardWrites == 0 and signals == 0 and #uiEvents == events, "grouping never assigns anything")''')


def test_selection_and_view_state_survive_view_changes_and_refreshes(ui):
    run(ui, f'''openFleet()
        {FLEET}
        local wingB
        for _, r in ipairs(shipRows()) do if r.cells[1]:find("Wing B", 1, true) then wingB = r.id end end
        rowChanged({{ "gt_fleet_ship", wingB }}); tick(2)
        local function highlighted()
            for _, r in ipairs(shipRows()) do
                if r.table.selectedRow == r.index then return r.id end
            end
        end
        local steps = {{
            function() choose("commander") end, function() clickButton(T(8602)) end,
            function() clickButton(T(8602) .. " ^") end, function() choose("GalaxyTraderMK3") end,
            function() search("wing") end,
        }}
        for i, step in ipairs(steps) do
            step(); tick(2)
            assert(highlighted() == wingB, "step " .. i .. " keeps the selected ship highlighted")
        end
        clickButton(T(8200))
        respond({{ mdShip(3, {{ name = "Aaa Wing B", sub = true, commander = "{BOSS}", commanderName = "Boss" }}),
                   mdShip(2, {{ name = "Wing A", sub = true, commander = "{BOSS}", commanderName = "Boss" }}),
                   mdShip(1, {{ name = "Boss" }}) }})
        tick(2)
        assert(highlighted() == wingB and frameText():find("Aaa Wing B", 1, true), "selection follows identity")
        assert(searchText() == "wing" and select(2, dropdownOptions("commander")) == "commander")
        assert(select(2, dropdownOptions("all")) == "GalaxyTraderMK3" and hasButton(T(8602) .. " v"))
        search("boss"); tick(2)
        assert(highlighted() == nil and frameText():find("Aaa Wing B", 1, true), "hidden by search, still the detail ship")
        search(""); tick(2)
        assert(highlighted() == wingB)''')


def test_multi_selection_counts_ships_hidden_by_filters_and_gone_from_the_fleet(ui):
    run(ui, f'''openFleet()
        {FLEET}
        local id = {{}}
        for _, r in ipairs(shipRows()) do id[r.cells[1]:match("^(.*) %(")] = r.id end
        local function line(n, hidden) return (T(8695):gsub("%%1", tostring(n)):gsub("%%2", tostring(hidden))) end
        assert(frameText():find(line(0, 0), 1, true), "selection count shown from the start")
        mark(id["Boss"], true); tick(2); mark(id["Wing A"], true); tick(2)
        assert(isMarked(id["Boss"]) and isMarked(id["Wing A"]) and not isMarked(id["Solo"]))
        assert(frameText():find(line(2, 0), 1, true), frameText())
        assert(frameText():find(T(8610), 1, true), "ticking does not change the detail ship")
        choose("GalaxyTraderMK1"); tick(2)
        assert(frameText():find(line(2, 2), 1, true), "selected ships outside the filter are counted as hidden")
        clickButton(T(8697)); tick(2)
        assert(isMarked(id["Solo"]) and frameText():find(line(3, 2), 1, true))
        clickButton(T(8200))
        respond({{ mdShip(1, {{ name = "Boss" }}), mdShip(4, {{ name = "Solo", role = "GalaxyTraderMK1" }}),
                   mdShip(5, {{ name = "Lone", role = "GalaxyTraderMK2" }}) }})
        tick(2)
        local text = frameText()
        assert(text:find(line(2, 1), 1, true), text)
        assert(text:find((T(8696):gsub("%%1", "1")), 1, true), "a selected ship that left the fleet is reported")
        mark(id["Solo"], false); tick(2)
        assert(frameText():find(line(1, 1), 1, true))
        clickButton(T(8698)); tick(2)
        choose("all"); tick(2)
        assert(frameText():find(line(0, 0), 1, true) and not frameText():find((T(8696):gsub("%%1", "1")), 1, true))
        for _, r in ipairs(shipRows()) do assert(not isMarked(r.id)) end
        assert(blackboardWrites == 0 and signals == 0)''')


def test_select_all_matching_covers_every_page(ui):
    run(ui, f'''openFleet(); respond(mdShips(120)); tick(2)
        clickButton(T(8697)); tick(2)
        assert(frameText():find((T(8695):gsub("%%1", "120"):gsub("%%2", "0")), 1, true))
        clickButton(T({8693})); tick(2)
        for _, r in ipairs(shipRows()) do assert(isMarked(r.id)) end''')


def test_scroll_anchor_survives_refresh_but_not_a_view_change(make_ui):
    lua = make_ui(supported=("onUpdate_on_end",))
    run(lua, '''openFleet(); respond(mdShips(40)); tick(2)
        topRows = { [menu.infoTable] = 12 }
        clickButton(T(8200)); respond(mdShips(40)); tick(2)
        assert(listTable().topRow == 12, "refresh keeps the scroll position")
        rowChanged({ "gt_fleet_ship", shipRows()[20].id }); tick(2)
        assert(listTable().topRow == 12, "selecting keeps the scroll position")
        clickButton(T(8102) .. " ^"); tick(2)
        assert(listTable().topRow == nil, "a re-sorted list is not restored to an old offset")
        topRows = { [menu.infoTable] = 9 }
        choose("role"); tick(2)
        assert(listTable().topRow == nil)
        topRows = { [menu.infoTable] = 9 }
        clickButton(T(8200)); respond(mdShips(40)); tick(2)
        assert(listTable().topRow == 9)''')


PREV, NEXT = 8692, 8693


@pytest.mark.parametrize("count", [0, 1, 50, 51, 250, 1000])
def test_every_ship_is_reachable_through_bounded_pages(ui, count):
    run(ui, f'''openFleet(); respond(mdShips({count})); tick(2)
        local seen, total, pages = {{}}, 0, 0
        while true do
            pages = pages + 1
            local rows = shipRows()
            assert(#rows <= 50, "a page lists at most 50 ships")
            for _, r in ipairs(rows) do
                assert(not seen[r.id], "listed once"); seen[r.id] = true; total = total + 1
            end
            if {count} > 0 then
                local expected = T(8691):gsub("%%1", "{count}"):gsub("%%2", "{count}"):gsub("%%3", tostring(pages))
                    :gsub("%%4", tostring(math.max(1, math.ceil({count} / 50))))
                assert(frameText():find(expected, 1, true), "summary says where we are: " .. expected)
            end
            if not buttonActive(T({NEXT})) then break end
            clickButton(T({NEXT})); tick(2)
        end
        assert(total == {count}, total)
        assert(pages == math.max(1, math.ceil({count} / 50)), pages)
        if {count} > 50 then
            clickButton(T({PREV})); tick(2)
            assert(#shipRows() == 50)
        end''')


def test_page_follows_the_selected_ship_after_view_changes_and_stays_on_refresh(ui):
    run(ui, f'''openFleet(); respond(mdShips(120)); tick(2)
        clickButton(T({NEXT})); clickButton(T({NEXT})); tick(2)
        assert(shipRows()[1].cells[1]:find("Ship 051", 1, true), "a double click on one frame moves one page")
        clickButton(T({NEXT})); tick(2)
        local pick = shipRows()[5]
        assert(pick.cells[1]:find("Ship 105", 1, true), pick.cells[1])
        rowChanged({{ "gt_fleet_ship", pick.id }}); tick(2)
        clickButton(T(8102) .. " ^"); tick(2)
        local found
        for _, r in ipairs(shipRows()) do if r.id == pick.id then found = r end end
        assert(found and found.table.selectedRow == found.index, "the selected ship's page is shown")
        clickButton(T({NEXT})); tick(2)
        local page = shipRows()[1].id
        clickButton(T(8200)); respond(mdShips(120)); tick(2)
        assert(shipRows()[1].id == page, "a refresh keeps the page")
        choose("role"); tick(2)
        local entries = listEntries()
        assert(entries[1].text == T(8688):gsub("%%1", "GalaxyTrader MK3 Trader"):gsub("%%2", "120"), tostring(entries[1].text))
        clickButton(T({NEXT})); tick(2)
        assert(listEntries()[1].text == entries[1].text, "a group continued on the next page repeats its header")''')
