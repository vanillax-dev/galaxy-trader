"""Fleet frame width: the native info panel (player-info column wide) is too narrow for the fleet table.

The fleet frame doubles it, keeps room for the right-hand info panel, moves the holomap's station info
box margin to its right edge and leaves menu.infoTableWidth (read by other modes and context menus) alone.
The real fleet modules run in the MapMenu double (test_fleet_ui.py).
"""
from test_fleet_ui import make_ui, run, ui  # noqa: F401  (fixtures)


def test_fleet_frame_is_twice_the_native_panel(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        assert(menu.infoFrame.properties.width == 812, "frame width " .. tostring(menu.infoFrame.properties.width))
        assert(listTable().properties.width == 812 - 2 * Helper.borderSize, "tables use the frame width")
        assert(menu.infoTableWidth == 406, "native width untouched")
        local last = marginCalls[#marginCalls]
        assert(last and last.side == "left" and last.width == 54 + 812 + 5, "station info box margin follows the frame")''')


def test_fleet_frame_leaves_room_for_the_right_panel(ui):  # noqa: F811
    run(ui, '''Helper.viewWidth = 1100
        openFleet(); respond(mdShips(2)); tick(2)
        local available = 1100 - 54 - 450 - 4 - 20
        assert(menu.infoFrame.properties.width == available, "capped: " .. tostring(menu.infoFrame.properties.width))''')
