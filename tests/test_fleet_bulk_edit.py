"""Fleet screen bulk edit: operating range on the selected ships.

Same seam as test_fleet_ui.py: the real fleet Lua modules plus the real order-settings policy and
validation modules inside the MapMenu double, driven through the rendered controls. The engine's
native order API (default / planned default order slots, order parameters, order queue) is a double
(tests/fixtures/fleet_bulk.lua) that logs every mutating call. That the engine applies the order
settings on every role is an in-game check.
"""
import pytest

from test_fleet_ui import make_ui, run  # noqa: F401  (make_ui is the shared fixture)

BUY, SELL = "Max gate distance to buy", "Max gate distance to sell"


@pytest.fixture(params=["local", "upstream"])
def ui(request, make_ui, mod_root):  # noqa: F811
    lua = make_ui(supported=("onUpdate_on_end",) if request.param == "upstream" else ())
    lua.execute((mod_root / "tests/fixtures/fleet_bulk.lua").read_text(encoding="utf-8"))
    for name in ("gt_order_settings_policy.lua", "gt_order_settings_validation.lua"):
        lua.execute((mod_root / "ui" / name).read_text(encoding="utf-8"))
    run(lua, f'texts["1041/10054"], texts["1041/10057"] = "{BUY}", "{SELL}"')
    return lua


# Five ships: MK3 (buy 2, sell 3), MK3 (buy 4, sell 3), MK1 (sell 2), MK4, an Assist member.
FLEET = '''
    gtShip(1, "GalaxyTraderMK3", { buy = 2, sell = 3, cap = 10 })
    gtShip(2, "GalaxyTraderMK3", { buy = 4, sell = 3, cap = 5, queued = 2 })
    gtShip(3, "GalaxyTraderMK1", { sell = 2, cap = 10 })
    gtShip(4, "GalaxyTraderMK4Supply", { buy = 1, sell = 1 })
    gtShip(5, "Assist")
    openFleet()
    respond({ mdShip(1), mdShip(2), mdShip(3, { role = "GalaxyTraderMK1" }),
              mdShip(4, { role = "GalaxyTraderMK4Supply" }), mdShip(5, { sub = true, commander = shipId(1) }) })
    tick(2)
    function label(i) return string.format("Ship %03d (GT-%03d)", i, i) end
'''


def open_edit(lua, marked=(1, 2, 3, 4, 5)):
    marks = "; ".join(f"mark(shipId({i}), true)" for i in marked)
    run(lua, f'''{FLEET}
        {marks}; tick(2)
        clickButton(T(8760)); tick(2)''')


def test_edit_needs_a_selection_and_opens_for_the_selected_ships(ui):
    run(ui, f'''{FLEET}
        assert(buttonActive(T(8760)) == false, "nothing selected")
        mark(shipId(1), true); mark(shipId(3), true); tick(2)
        clickButton(T(8760)); tick(2)
        local text = editText()
        assert(text:find(T(8761):gsub("%%1", "2"):gsub("%%2", "0"):gsub("%%3", "0"), 1, true), text)
        assert(editLine(label(1)) and editLine(label(3)) and not editLine(label(2)), text)
        assert(buttonActive(T(8760)) == false, "one edit at a time")''')


def test_mixed_values_are_shown_as_mixed_and_nothing_changes_until_a_value_is_chosen(ui):
    open_edit(ui)
    run(ui, f'''
        local text = editText()
        assert(text:find("{BUY} - Current: mixed, 2 to 4", 1, true), text)
        assert(text:find("{SELL} - Current: mixed, 2 to 3", 1, true), text)
        assert(editLine(label(1)) == T(8772), editLine(label(1)))
        assert(editButtonActive(T(8766)) == false, "no value chosen: nothing to apply")
        assert(valueOptions("{BUY}") == "keep,1,2,3,4,5,6,7,8,9,10", valueOptions("{BUY}"))''')


def test_incompatible_roles_and_assist_members_are_listed_before_apply(ui):
    open_edit(ui)
    run(ui, f'''chooseValue("{BUY}", 3); tick(2)
        local function line(i) return editLine(label(i)) end
        assert(line(1):find(T(8771), 1, true), line(1))
        assert(line(3) == T(8776) .. ": " .. T(8778), "MK1 has no buy range: " .. line(3))
        assert(line(4) == T(8776) .. ": " .. T(8778), "MK4 names its range differently: " .. line(4))
        assert(line(5) == T(8776) .. ": " .. T(8777), "assist member: " .. line(5))
        local c = T(8765):gsub("%%1", "2"):gsub("%%2", "0"):gsub("%%3", "3"):gsub("%%4", "0"):gsub("%%5", "0")
        assert(editText():find(c, 1, true), editText())
        assert(#writes == 0)''')


def test_preview_shows_changes_timing_and_the_pilot_limit(ui):
    open_edit(ui)
    run(ui, f'''chooseValue("{SELL}", 7); tick(2)
        assert(editLine(label(1)) == T(8771) .. ": {SELL}: 3 to 7 - " .. T(8769), editLine(label(1)))
        assert(editLine(label(2)) == T(8775) .. ": " .. T(8780):gsub("%%1", "5"), editLine(label(2)))
        assert(editLine(label(3)) == T(8771) .. ": {SELL}: 2 to 7 - " .. T(8769), "MK1 sell range matches by name and scale")
        chooseValue("{SELL}", 4); tick(2)
        assert(editLine(label(2)) == T(8771) .. ": {SELL}: 3 to 4 - " .. T(8770):gsub("%%1", "2"), editLine(label(2)))
        assert(#writes == 0, "previewing writes nothing")''')


def test_a_role_with_the_same_name_but_another_scale_is_incompatible(ui):
    run(ui, f'''
        local params = orderParams("GalaxyTraderMK1", {{ sell = 2 }})
        params[2].inputparams.min = 0
        gtShip(1, "GalaxyTraderMK1", {{ params = params }})
        openFleet(); respond({{ mdShip(1, {{ role = "GalaxyTraderMK1" }}) }}); tick(2)
        mark(shipId(1), true); tick(2); clickButton(T(8760)); tick(2)
        assert(editText():find("{SELL} - Current: -", 1, true), editText())
        assert(valueOptions("{SELL}") == "keep")''')


def test_cancel_and_closing_the_screen_write_nothing(ui):
    open_edit(ui)
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        clickEdit(T(8767)); tick(2)
        assert(not editLine(label(1)), "edit closed")
        assert(buttonActive(T(8760)), "can open again")
        clickButton(T(8760)); tick(2); chooseValue("{SELL}", 4); tick(2)
        menu.buttonToggleObjectList("gt_fleet")
        openFleet(); respond({{ mdShip(1) }}); tick(2)
        menu.cleanup()
        assert(#writes == 0 and param(1, "maxsell") == 3 and param(3, "maxsell") == 2)''')


def test_apply_uses_the_native_planned_default_workflow_and_keeps_untouched_values(ui):
    open_edit(ui)
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        local before = #requests
        clickEdit(T(8766)); tick(2)
        assert(param(1, "maxsell") == 4 and param(2, "maxsell") == 4 and param(3, "maxsell") == 4)
        assert(param(1, "maxbuy") == 2 and param(2, "maxbuy") == 4, "untouched field unchanged")
        assert(param(4, "jumpDistanceCoverage") == 1 and writesTo(4) == 0 and writesTo(5) == 0)
        local calls = {{}}
        for _, w in ipairs(writes) do if w.ship == shipId(1) then calls[#calls + 1] = w.fn end end
        assert(table.concat(calls, ",") == "CreateOrder,CopyDefaultOrderParamsForPlanning,SetOrderParam,EnablePlannedDefaultOrder",
               table.concat(calls, ","))
        assert(engine[shipId(1)].planned == nil, "no draft left behind")
        assert(editLine(label(1)) == T(8774), editLine(label(1)))
        assert(editLine(label(4)) == T(8773) .. ": " .. T(8778), editLine(label(4)))
        local summary = T(8784):gsub("%%1", "3"):gsub("%%2", "2"):gsub("%%3", "0"):gsub("%%4", "0")
        assert(editText():find(summary, 1, true), editText())
        assert(#requests == before + 1, "one snapshot request shows the new state")
        clickEdit(T(8205)); tick(2)
        assert(not editLine(label(1)))''')


def test_a_ship_already_at_the_value_is_not_written(ui):
    open_edit(ui, marked=(1, 2))
    run(ui, f'''chooseValue("{SELL}", 3); tick(2)
        assert(editButtonActive(T(8766)) == false, "both ships already have 3")
        chooseValue("{BUY}", 4); tick(2)
        clickEdit(T(8766)); tick(2)
        assert(writesTo(2) == 0 and editLine(label(2)) == T(8773) .. ": " .. T(8772), editLine(label(2)))
        assert(param(1, "maxbuy") == 4 and param(1, "maxsell") == 3)''')


def test_an_existing_native_draft_is_skipped_and_left_untouched(ui):
    run(ui, f'''{FLEET}
        engine[shipId(2)].planned = {{ orderdef = "GalaxyTraderMK3", params = orderParams("GalaxyTraderMK3", {{ sell = 9 }}) }}
        mark(shipId(1), true); mark(shipId(2), true); tick(2)
        clickButton(T(8760)); tick(2)
        chooseValue("{SELL}", 4); tick(2)
        assert(editLine(label(2)) == T(8773) .. ": " .. T(8779), "listed before apply: " .. editLine(label(2)))
        clickEdit(T(8766)); tick(2)
        assert(writesTo(2) == 0 and param(2, "maxsell", "planned") == 9, "the other editor's draft is untouched")
        assert(param(1, "maxsell") == 4)''')


def test_a_draft_that_appears_after_the_preview_is_still_detected(ui):
    open_edit(ui, marked=(1, 2))
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        engine[shipId(1)].planned = {{ orderdef = "GalaxyTraderMK3", params = orderParams("GalaxyTraderMK3", {{ sell = 8 }}) }}
        clickEdit(T(8766)); tick(2)
        assert(writesTo(1) == 0 and param(1, "maxsell", "planned") == 8 and param(1, "maxsell") == 3)
        assert(editLine(label(1)) == T(8773) .. ": " .. T(8779), editLine(label(1)))
        assert(param(2, "maxsell") == 4)''')


def test_stale_eligibility_and_vanished_ships_are_revalidated_at_apply(ui):
    open_edit(ui, marked=(1, 2, 3))
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        engine[shipId(1)].exists = false
        engine[shipId(2)].default = {{ orderdef = "Assist", params = {{}} }}
        engine[shipId(3)].default = {{ orderdef = "GalaxyTraderMK3", params = orderParams("GalaxyTraderMK3", {{ sell = 2 }}) }}
        clickEdit(T(8766)); tick(2)
        assert(#writes == 0, "nothing reaches a changed ship")
        assert(editLine(label(1)) == T(8773) .. ": " .. T(8720), editLine(label(1)))
        assert(editLine(label(2)) == T(8773) .. ": " .. T(8777), editLine(label(2)))
        assert(editLine(label(3)) == T(8773) .. ": " .. T(8786), "order identity changed: " .. editLine(label(3)))''')


def test_partial_failure_is_reported_per_ship(ui):
    open_edit(ui, marked=(1, 2, 3))
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        engine[shipId(2)].refuse = true
        engine[shipId(3)].ignoreCommit = true
        clickEdit(T(8766)); tick(2)
        assert(editLine(label(1)) == T(8774))
        assert(editLine(label(2)) == T(8775) .. ": " .. T(8782), editLine(label(2)))
        assert(engine[shipId(2)].planned == nil and param(2, "maxsell") == 3, "own draft discarded, value kept")
        assert(writeCalls("RemovePlannedDefaultOrder") == 1)
        assert(editLine(label(3)) == T(8629) .. ": " .. T(8783), editLine(label(3)))
        local summary = T(8784):gsub("%%1", "1"):gsub("%%2", "0"):gsub("%%3", "1"):gsub("%%4", "1")
        assert(editText():find(summary, 1, true), editText())''')


def test_repeated_apply_clicks_and_stale_handlers_apply_once(ui):
    open_edit(ui, marked=(1,))
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        local stale
        for _, row in ipairs(menu.infoFrame.tables[#menu.infoFrame.tables].rows) do
            local cell = rawget(row, 1)
            if cell and cell.button and cell.text == T(8766) then stale = cell.handlers.onClick end
        end
        chooseValue("{SELL}", 5); tick(2)
        stale(); tick(2)
        assert(#writes == 0, "a handler for an older plan applies nothing")
        local current
        for _, row in ipairs(menu.infoFrame.tables[#menu.infoFrame.tables].rows) do
            local cell = rawget(row, 1)
            if cell and cell.button and cell.text == T(8766) then current = cell.handlers.onClick end
        end
        current(); current(); tick(2); current()
        assert(writeCalls("CreateOrder") == 1 and param(1, "maxsell") == 5)
        assert(editButtonActive(T(8766)) == nil, "no Apply after the outcome")''')


def test_inherited_settings_and_auto_range_are_explained(ui):
    run(ui, f'''
        gtShip(1, "GalaxyTraderMK3", {{ sell = 3 }})
        gtShip(2, "GalaxyTraderMK3", {{ sell = 3, commander = shipId(1) }})
        gtShip(3, "GalaxyTraderMK1", {{ sell = 3, auto = true }})
        openFleet(); respond({{ mdShip(1), mdShip(2), mdShip(3, {{ role = "GalaxyTraderMK1" }}) }}); tick(2)
        for i = 1, 3 do mark(shipId(i), true) end; tick(2)
        clickButton(T(8760)); tick(2); chooseValue("{SELL}", 4); tick(2)
        local function label(i) return string.format("Ship %03d (GT-%03d)", i, i) end
        assert(editLine(label(2)) == T(8776) .. ": " .. T(8777), "dormant own value is not edited: " .. editLine(label(2)))
        assert(editLine(label(3)):find(T(8785), 1, true), editLine(label(3)))''')


def test_hidden_and_gone_selection_scope_is_shown(ui):
    run(ui, f'''{FLEET}
        mark(shipId(1), true); mark(shipId(2), true); mark(shipId(3), true); tick(2)
        search("Ship 001"); tick(2)
        clickButton(T(8200)); respond({{ mdShip(1), mdShip(2) }}); tick(2)
        clickButton(T(8760)); tick(2)
        local scope = T(8761):gsub("%%1", "2"):gsub("%%2", "1"):gsub("%%3", "1")
        assert(editText():find(scope, 1, true), editText())''')


def test_snapshot_replies_do_not_rewrite_an_open_edit(ui):
    open_edit(ui, marked=(1, 3))
    run(ui, f'''chooseValue("{SELL}", 4); tick(2)
        clickButton(T(8200)); respond({{ mdShip(1) }}); tick(2)
        assert(editLine(label(3)), "targets stay those of the preview")
        assert(editLine(label(1)):find("3 to 4", 1, true))''')


def test_large_selection_pages_the_ship_lines(ui):
    run(ui, f'''
        local rows = {{}}
        for i = 1, 23 do gtShip(i, "GalaxyTraderMK3", {{ sell = 2 }}); rows[i] = mdShip(i) end
        openFleet(); respond(rows); tick(2)
        clickButton(T(8697)); tick(2)
        clickButton(T(8760)); tick(2)
        local function label(i) return string.format("Ship %03d (GT-%03d)", i, i) end
        assert(editLine(label(10)) and not editLine(label(11)))
        clickEdit(T(8693)); tick(2); clickEdit(T(8693)); tick(2)
        assert(editLine(label(23)) and not editLine(label(1)))
        chooseValue("{SELL}", 3); tick(2); clickEdit(T(8766)); tick(2)
        assert(writeCalls("CreateOrder") == 23, "Apply covers every page")''')
