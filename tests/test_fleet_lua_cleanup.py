"""Fleet Lua cleanup: no invented engine values, every MD reason has a text, one action list, one key reader.

Same seams as test_fleet_bulk_edit.py and test_fleet_actions.py: the real fleet modules in the
MapMenu double with the native order API double.
"""
import re

import pytest

from test_fleet_actions import open_fleet_with
from test_fleet_bulk_edit import BUY, FLEET, SELL
from test_fleet_ui import make_ui, run  # noqa: F401  (make_ui is the shared fixture)

SKIPPED, UNKNOWN, REFUSED_TEXT, UNCONFIRMED = 8773, 8629, 8782, 8783


@pytest.fixture(params=["local", "upstream"])
def ui(request, make_ui, mod_root):  # noqa: F811
    """Bulk edit seam (test_fleet_bulk_edit.py)."""
    lua = make_ui(supported=("onUpdate_on_end",) if request.param == "upstream" else ())
    lua.execute((mod_root / "tests/fixtures/fleet_bulk.lua").read_text(encoding="utf-8"))
    for name in ("gt_order_settings_policy.lua", "gt_order_settings_validation.lua"):
        lua.execute((mod_root / "ui" / name).read_text(encoding="utf-8"))
    run(lua, f'texts["1041/10054"], texts["1041/10057"] = "{BUY}", "{SELL}"')
    return lua


@pytest.fixture
def actions_ui(make_ui, mod_root):  # noqa: F811
    """Action entry seam (test_fleet_actions.py)."""
    lua = make_ui()
    lua.execute((mod_root / "tests/fixtures/fleet_actions.lua").read_text(encoding="utf-8"))
    return lua


def open_sell_edit(lua, setup):
    run(lua, f'''{FLEET}
        {setup}
        mark(shipId(1), true); mark(shipId(2), true); tick(2)
        clickButton(T(8760)); tick(2)
        chooseValue("{SELL}", 4); tick(2)''')


def test_unreported_order_params_skip_the_ship_with_an_error(ui):  # noqa: F811
    open_sell_edit(ui, '''local real = GetOrderParams
        GetOrderParams = function(id, slot)
            if tostring(id):find(shipId(2), 1, true) then return nil end
            return real(id, slot)
        end''')
    run(ui, f'''assert(editLine(label(2)) == T({SKIPPED}) .. ": " .. T({REFUSED_TEXT}), editLine(label(2)))
        assert(errors[#errors]:find("did not report its default order", 1, true), errors[#errors])
        clickEdit(T(8766)); tick(2)
        assert(writesTo(2) == 0, "a ship without readable settings is never written")
        assert(param(1, "maxsell") == 4, "the other ship is applied")''')


def test_unreported_queue_length_skips_the_ship_with_an_error(ui):  # noqa: F811
    open_sell_edit(ui, '''local C = require("ffi").C
        local real = C.GetNumOrders
        C.GetNumOrders = function(id)
            if tostring(id):find(shipId(2), 1, true) then return nil end
            return real(id)
        end''')
    run(ui, f'''assert(editLine(label(2)) == T({SKIPPED}) .. ": " .. T({REFUSED_TEXT}), editLine(label(2)))
        assert(errors[#errors]:find("did not report its default order", 1, true), errors[#errors])''')


def test_unreadable_result_after_apply_is_unknown_with_an_error(ui):  # noqa: F811
    open_sell_edit(ui, '''committed = {}
        local C = require("ffi").C
        local enable = C.EnablePlannedDefaultOrder
        C.EnablePlannedDefaultOrder = function(id, checkonly)
            if not checkonly then committed[tostring(id)] = true end
            return enable(id, checkonly)
        end
        local real = GetOrderParams
        GetOrderParams = function(id, slot)
            for key in pairs(committed) do
                if slot == "default" and tostring(id):find(key:match("%d+"), 1, true) then return nil end
            end
            return real(id, slot)
        end''')
    run(ui, f'''clickEdit(T(8766)); tick(2)
        assert(editLine(label(1)) == T({UNKNOWN}) .. ": " .. T({UNCONFIRMED}), editLine(label(1)))
        assert(errors[#errors]:find("not confirmed", 1, true), errors[#errors])''')


def test_unknown_action_refusal_is_explained(actions_ui):
    open_fleet_with(actions_ui)
    run(actions_ui, '''clickButton("Run diagnosis")
        respondAction(launches()[1].value.request, "refused", "unknownAction")
        tick(2)
        local r = actionRow("Run diagnosis")
        assert(r.note == "The game refused this action: " .. T(8824), r.note)''')


def test_md_reason_codes_all_have_texts(mod_root):
    md = (mod_root / "md" / "gt_action_availability.xml").read_text(encoding="utf-8")
    md += (mod_root / "md" / "gt_fleet_actions.xml").read_text(encoding="utf-8")
    codes = set(re.findall(r"<return value=\"'(\w+)'\"/>", md)) | set(re.findall(r'name="\$reason" exact="\'(\w+)\'"', md))
    codes.discard("ok")
    lua = (mod_root / "ui" / "gt_fleet_actions.lua").read_text(encoding="utf-8")
    table = re.search(r"local REASON_TEXT = \{(.*?)\n\}", lua, re.S)[1]
    mapped = set(re.findall(r"(\w+) = \d+", table))
    assert codes <= mapped, codes - mapped


def test_one_action_list_and_one_key_reader(actions_ui, mod_root):
    run(actions_ui, '''
        local ids = {}
        for i, a in ipairs(GT_FleetActions.LIST) do ids[i] = a.id end
        assert(table.concat(ids, ",") == table.concat(GT_FleetData.ACTIONS, ","), table.concat(ids, ","))''')
    actions = (mod_root / "ui" / "gt_fleet_actions.lua").read_text(encoding="utf-8")
    data = (mod_root / "ui" / "gt_fleet_data.lua").read_text(encoding="utf-8")
    assert "local function field" not in actions and "local function field" not in data
    assert 'id = "diagnose"' not in actions and '"ActDiagnose"' not in data
