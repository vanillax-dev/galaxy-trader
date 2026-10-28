"""Pilot Exchange preview says when a proposed move does not reach the modification threshold.

The real ui/gt_context_redistribute.lua plans and renders inside engine doubles
(tests/fixtures/pilot_exchange.lua); MD publishes the threshold with the exchange request. The
publishing library and the single threshold table run in the repo's MD interpreter. The planner's
assignment logic is unchanged: only the note lines are asserted. Running the MD entry cues and the
overlay is an in-game check.
"""
import pytest
from lupa import LuaRuntime
from lxml import etree

from test_fleet_ui import english
from test_shared_qualification_read import (CLASSES, FIRST_TIER_LEVEL, ModsRuntime, compute, make_ship, make_vm,
                                            settings, shared_reads, ware_paths)  # noqa: F401

NOTE = "  Below the ship modification threshold: Ship {code} ({code}, {size}) gets a level {level} pilot, needs level {need}"


@pytest.fixture
def lua(mod_root):
    runtime = LuaRuntime(unpack_returned_tuples=True)
    runtime.execute((mod_root / "tests/fixtures/pilot_exchange.lua").read_text(encoding="utf-8"))
    for text_id, text in english(mod_root).items():
        runtime.globals().texts[f"77000/{text_id}"] = text
    runtime.execute((mod_root / "ui/gt_context_redistribute.lua").read_text(encoding="utf-8"))
    return runtime


def preview(lua, fleet, effective=True, publish=True):
    if publish:
        lua.globals().publishThreshold(effective)
    commander = lua.execute(f"return fleet({fleet})")
    return lua.globals().openCommanderFleetExchange(commander)


# Commander XL at level 15 stays out of the plan; the S/L pair is a cross-class inversion.
BELOW = '{ {"CMD", "xl", 15}, {"SSS", "s", 6}, {"LLL", "l", 5} }'
REACHES = '{ {"CMD", "xl", 15}, {"SSS", "s", 9}, {"LLL", "l", 6} }'


def test_move_below_the_threshold_is_named_with_the_required_level(lua):
    lines = preview(lua, BELOW).split("\n")
    assert NOTE.format(code="LLL", size="L", level=6, need=7) in lines, lines
    assert not any("SSS (SSS" in line and "threshold" in line for line in lines), "S gets level 5, above 2"


def test_moves_that_reach_the_threshold_get_no_note(lua):
    assert "threshold" not in preview(lua, REACHES)


def test_planner_assignment_is_unchanged_by_the_note(lua):
    with_note = preview(lua, BELOW, effective=True).split("\n")
    without = preview(lua, BELOW, effective=False).split("\n")
    assert [line for line in with_note if "threshold" not in line] == without
    assert any("<->" in line for line in without), "the swap is still proposed"


def test_no_note_while_ship_modifications_are_not_effective(lua):
    assert "threshold" not in preview(lua, BELOW, effective=False)
    assert "threshold" not in preview(lua, BELOW, effective=0)


def test_missing_threshold_is_reported_not_guessed(lua):
    text = preview(lua, BELOW, publish=False)
    assert "threshold" not in text
    assert any("modification threshold missing" in e for e in lua.globals().errors.values())


# --- MD: one threshold table, published with the exchange request ---------------------------

def mods_libraries(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_ship_modifications.xml"))
    libs = {lib.get("name"): lib for lib in tree.xpath("//library")}
    return {**shared_reads(mod_root), **libs, **{"md.GT_Ship_Modifications." + k: v for k, v in libs.items()}}


def test_first_bonus_levels_are_the_spec_values(mod_root):
    vm = make_vm(mods_libraries(mod_root), settings())
    vm.run(etree.fromstring('<actions><run_actions ref="GT_Mod_FirstBonusLevels" result="$out"/></actions>'))
    assert vm.env["out"] == FIRST_TIER_LEVEL


@pytest.mark.parametrize("cls", CLASSES)
def test_qualification_reads_the_same_table(mod_root, cls):
    """Raising one class threshold in GT_Mod_FirstBonusLevels moves qualification with it."""
    libraries = mods_libraries(mod_root)
    raised = {**FIRST_TIER_LEVEL, cls: FIRST_TIER_LEVEL[cls] + 1}
    body = ", ".join(f"${k} = {v}" for k, v in raised.items())
    libraries["GT_Mod_FirstBonusLevels"] = etree.fromstring(
        f'<library><actions><return value="table[{body}]"/></actions></library>')
    result = compute(make_vm(libraries, settings()), make_ship(cls), FIRST_TIER_LEVEL[cls])
    assert (result["QualificationState"], result["FirstBonusLevel"]) == ("unqualified", raised[cls])


class PublishRuntime(ModsRuntime):
    """run_actions does not carry `player` into a library; the player blackboard lives here."""

    def __init__(self, libraries):
        super().__init__(libraries)
        self.player = {"entity": {}}

    def get(self, path):
        if path.lstrip("@").startswith("player."):
            value = self.player
            for part in self.parts(path)[1:]:
                value = value[part.lstrip("$")]
            return value
        return super().get(path)

    def set(self, path, value=None, remove=False):
        if path.startswith("player."):
            *parents, last = [p.lstrip("$") for p in self.parts(path)[1:]]
            target = self.player
            for p in parents:
                target = target[p]
            target[last] = value
            return
        super().set(path, value, remove)


@pytest.mark.parametrize("config, effective", [(settings(enabled=True), True), (settings(enabled=False), False),
                                               (settings(enabled=True, vanilla_xp=True), False)])
def test_exchange_request_publishes_effective_state_and_levels(mod_root, config, effective):
    tree = etree.parse(str(mod_root / "md" / "gt_context_diagnose.xml"))
    libraries = mods_libraries(mod_root)
    libraries["GT_PE_PublishModThreshold"] = tree.xpath('//library[@name="GT_PE_PublishModThreshold"]')[0]
    vm = PublishRuntime(libraries)
    vm.env["global"] = {"GT_GlobalSettings": config}
    vm.run(etree.fromstring('<actions><run_actions ref="GT_PE_PublishModThreshold"/></actions>'))
    published = vm.player["entity"]["GT_PilotExchange_ModThreshold"]
    assert published == {"Effective": effective, "Levels": FIRST_TIER_LEVEL}


@pytest.mark.parametrize("cue, event", [
    ("GT_ExchangePilotsSelectionAction", "gt.redistributePilotsSelection"),
    ("GT_ExchangePilotsHqAction", "gt.redistributePilotsFleet"),
    ("GT_ExchangePilotsFleetCommanderAction", "gt.redistributePilotsCommanderFleet"),
])
def test_every_exchange_entry_publishes_before_it_raises(mod_root, cue, event):
    tree = etree.parse(str(mod_root / "md" / "gt_context_diagnose.xml"))
    actions = [a for a in tree.xpath(f'//cue[@name="{cue}"]/actions')[0] if isinstance(a.tag, str)]
    publish = next(i for i, a in enumerate(actions) if a.tag == "run_actions" and a.get("ref") == "GT_PE_PublishModThreshold")
    raised = next(i for i, a in enumerate(actions) if a.tag == "raise_lua_event" and a.get("name") == f"'{event}'")
    assert publish < raised
