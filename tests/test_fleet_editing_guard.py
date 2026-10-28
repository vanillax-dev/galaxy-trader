"""Editing guard: no frame rebuild while the search box holds unconfirmed input.

Spec: "Defer rebuilds during rendering or active editing." A snapshot reply or a settings event
that arrives while the player is typing marks the view dirty; the single pending rebuild runs when
editing ends. Real fleet modules inside the MapMenu double (test_fleet_ui.py), with and without the
onUpdate_on_end refresh point.
"""
from test_fleet_ui import make_ui, run, ui  # noqa: F401  (fixtures)


def open_typing(lua):
    run(lua, "openFleet(); respond(mdShips(3)); tick(2); typing(); builds = frameBuilds")


def test_snapshot_reply_while_typing_waits_for_the_confirmation(ui):  # noqa: F811
    open_typing(ui)
    run(ui, '''
        GT_FleetData.request(1); respond(mdShips(4)); tick(10)
        assert(frameBuilds == builds, "rebuilt while typing: " .. frameBuilds - builds)
        search("Ship 004"); tick(2)
        assert(frameBuilds == builds + 1, "one rebuild after editing: " .. frameBuilds - builds)
        local rows = shipRows()
        assert(#rows == 1 and rows[1].cells[1]:find("Ship 004", 1, true), "new snapshot and search in that rebuild")''')


def test_settings_event_while_typing_waits_for_the_confirmation(ui):  # noqa: F811
    open_typing(ui)
    run(ui, '''
        board["$GT_FleetModifications"] = { Effective = true, ReasonCode = "enabled" }
        raise("gt.fleetModificationsChanged"); tick(10)
        assert(frameBuilds == builds, "rebuilt while typing")
        search(""); tick(2)
        assert(frameBuilds == builds + 1, "the deferred rebuild runs once editing ends")''')


def test_many_changes_while_typing_make_one_rebuild(ui):  # noqa: F811
    open_typing(ui)
    run(ui, '''
        for n = 4, 6 do GT_FleetData.request(1); respond(mdShips(n)); tick(3) end
        board["$GT_FleetModifications"] = { Effective = false, ReasonCode = "toggle_off" }
        raise("gt.fleetModificationsChanged"); tick(3)
        assert(frameBuilds == builds)
        search("Ship"); tick(20)
        assert(frameBuilds == builds + 1, frameBuilds - builds)''')


def test_editing_without_changes_does_not_rebuild(ui):  # noqa: F811
    open_typing(ui)
    run(ui, '''search(""); tick(10)
        assert(frameBuilds == builds, "nothing changed, nothing rebuilt")''')


def test_a_native_rebuild_ends_editing(ui):  # noqa: F811
    open_typing(ui)
    run(ui, '''
        menu.refreshInfoFrame(); tick(2)
        builds = frameBuilds
        GT_FleetData.request(1); respond(mdShips(5)); tick(10)
        assert(frameBuilds == builds + 1, "a rebuilt search box is not active, so updates flow again")''')
