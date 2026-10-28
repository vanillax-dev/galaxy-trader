"""Bulk edit lives in its own module (ui/gt_fleet_bulk_edit.lua), loaded by ui.xml like the other fleet files.

The behaviour itself is covered unchanged by test_fleet_bulk_edit.py and test_fleet_bulk_settings.py;
this checks the module boundary and that the screen session still owns the plan's lifetime.
"""
from test_fleet_bulk_edit import FLEET, SELL, ui  # noqa: F401  (fixture)
from test_fleet_ui import make_ui, run, ui_files  # noqa: F401  (make_ui is the shared fixture)

EDIT_API = ("openEdit", "setEditValue", "setEditPage", "applyEdit", "closeEdit", "editView", "close")


def test_ui_xml_loads_bulk_edit_between_actions_and_the_menu(mod_root):
    names = [n.split("/")[-1] for n in ui_files(mod_root)]
    assert names.index("gt_fleet_actions.lua") < names.index("gt_fleet_bulk_edit.lua") < names.index("gt_fleet_menu.lua")


def test_bulk_edit_api_moved_out_of_fleet_actions(ui):  # noqa: F811
    run(ui, f'''
        for _, name in ipairs({{ {", ".join(f'"{n}"' for n in EDIT_API)} }}) do
            assert(type(GT_FleetBulkEdit[name]) == "function", name)
        end
        assert(GT_FleetBulkEdit.SETTINGS.range and GT_FleetBulkEdit.EDIT_TEXT and GT_FleetBulkEdit.EDIT_PAGE_SIZE == 10)
        for _, name in ipairs({{ "openEdit", "editView", "applyEdit", "SETTINGS", "EDIT_TEXT" }}) do
            assert(GT_FleetActions[name] == nil, "still on FleetActions: " .. name)
        end''')


def test_closing_the_screen_drops_the_open_plan(ui):  # noqa: F811
    run(ui, f'''{FLEET}
        mark(shipId(1), true); tick(2)
        clickButton(T(8760)); tick(2)
        chooseValue("{SELL}", 4); tick(2)
        assert(GT_FleetBulkEdit.editView(1) ~= nil)
        menu.buttonToggleObjectList("gt_fleet")
        assert(GT_FleetBulkEdit.editView(1) == nil, "the closed session's plan is gone")
        openFleet(); respond({{ mdShip(1) }}); tick(2)
        assert(GT_FleetBulkEdit.editView(2) == nil and #writes == 0, "nothing carried over, nothing written")''')
