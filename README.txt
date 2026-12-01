GALAXYTRADER
================

Give your traders a brain. GalaxyTrader MK3 turns your freighters into intelligent,
self-managing traders that search for profitable routes, earn XP, attend training,
and handle repairs and equipment automatically.

Releases only on Nexusmods and Steam
Nexusmods: https://www.nexusmods.com/x4foundations/mods/1857
Steam: https://steamcommunity.com/sharedfiles/filedetails/?id=3715175855

Full documentation: https://crapcode.dev/

Parts of Galaxy Trader are developed with AI assistance.

API FOR ADD-ON MODS
===================

Other mods can let their own pilots earn GalaxyTrader XP, levels and ranks without
putting the ship on a GT order. Your mod registers a pilot, sends XP, and listens for
GT's level-ups. GT does the XP maths, the levels and the skill updates.

Check that the API is there before using it:
  global.$GT_API_Version  - 3 for everything below (not set = GT is missing or too old)
                            2 = everything except GT_API_GetPilotInfo

Every signal goes to player.galaxy. param is the signal name, param2 is a table:
  <signal_objects object="player.galaxy" param="'GT_API_AddPilotXP'" param2="table[...]"/>
Listen with:
  <event_object_signalled object="player.galaxy" param="'GT_API_PilotLevelUp'"/>
$Source is your mod's id (any non-empty string). Use the same one in every call.


Signals you send
----------------

GT_API_RegisterPilot - make a pilot an add-on ("external") GT pilot
  Key            Type    Req.  Meaning
  $Pilot         entity  yes   the pilot; player-owned and seated as pilot of $Ship
  $Source        string  yes   your mod's id
  $Ship          ship    no    the pilot's ship (default: the ship the pilot flies)
  $TrainingMode  string  no    'none' (default) or 'external', see Rules
  A pilot GT already knows (paused, ship no longer on a GT order) keeps its XP and level.
  The same $Source may register again to change $TrainingMode.

GT_API_UnregisterPilot - give the pilot back to GT (XP and level stay)
  $Pilot         entity  yes   the pilot
  $Source        string  yes   must be the mod that registered it

GT_API_AddPilotXP - award XP
  $Pilot         entity  yes   any pilot GT knows (yours or a native GT pilot)
  $Amount        number  yes   1 to 1000000, before the player's XP multiplier
  $Source        string  yes   your mod's id
  $Ship          ship    no    default: the pilot's ship as GT recorded it

GT_API_CompleteTraining - your mod finished the training GT asked for
  $Pilot         entity  yes   your pilot, in TrainingMode 'external'
  $Source        string  yes   must be the mod that registered it
  $Level         number  yes   the level GT blocked at ($RequiredLevel of TrainingNeeded)
  $Ship          ship    no    default: the pilot's ship as GT recorded it
  GT raises the level and gives back the XP held during the block, as after its own training.


Signals GT sends
----------------

GT_API_PilotXPGained - after every XP award that actually changed XP
  Sent for every GT pilot, native and add-on. Nothing is sent for blocked or capped awards.
  $Pilot         entity  the pilot
  $Ship          ship    the ship that earned it
  $Amount        number  XP actually added (after multiplier and level cap)
  $TotalXP       number  the pilot's XP now
  $Level         number  the pilot's GT level now
  $Activity      string  'trade', 'mining', 'ware_exchange', 'commander_bonus' or 'api'
  $Source        string  the $Source of an 'api' award, otherwise 'gt'
  $External      bool    true for add-on pilots

GT_API_PilotLevelUp - the pilot's GT level went up (from XP or from finished training)
  $Pilot         entity  the pilot
  $Ship          ship    the pilot's ship
  $OldLevel      number  level before
  $NewLevel      number  level now
  $External      bool    true for add-on pilots
  $Source        string  the owning mod's id for add-on pilots, otherwise 'gt'

GT_API_TrainingNeeded - your pilot (TrainingMode 'external') reached a training level
  $Pilot         entity  the pilot
  $Ship          ship    the pilot's ship
  $RequiredLevel number  the level that needs training; send it back in CompleteTraining
  $CurrentLevel  number  the level the pilot stays at until then
  $BlockedXP     number  XP held back since the block (given back on completion)
  $TotalXP       number  the pilot's XP now
  $Source        string  your mod's id

GT_API_PilotReleased - GT took the pilot over because its ship got a GT order
  $Pilot         entity  the pilot
  $Ship          ship    the ship
  $Source        string  the mod that had registered it
  $Reason        string  'gt_order'

GT_API_PilotXPRejected - GT refused one of your signals
  $Pilot         entity  the pilot (null when the payload had none)
  $Source        string  the $Source you sent
  $Reason        string  see below
  $Request       string  the signal that was refused, e.g. 'GT_API_AddPilotXP'


Reading a pilot (API version 3)
-------------------------------

GT_API_GetPilotInfo - a pilot's current GT level, XP and training state
  Not a signal: call it as a library and get the answer back straight away. It works for
  every pilot, native and add-on, including XP earned before your mod was installed. It
  only reads; it changes nothing. A pilot GT doesn't know, or a bad value, gives
  $Registered = false, never an error.

  <do_if value="@global.$GT_API_Version ge 3">
    <run_actions ref="md.GT_API.GT_API_GetPilotInfo" result="$info">
      <param name="pilot" value="$pilot"/>
    </run_actions>
    <do_if value="$info.$Registered">
      ... $info.$Level, $info.$TotalXP ...
    </do_if>
  </do_if>

  Returned table (read every key except $Registered only when $Registered is true):
  $Registered    bool    true when GT has a record for the pilot
  $Pilot         entity  the pilot (null when not registered)
  $External      bool    true for add-on pilots
  $Source        string  the owning mod's id for add-on pilots, otherwise 'gt'
  $Level         number  the pilot's GT level (1-15)
  $TotalXP       number  the pilot's XP now
  $NextLevelXP   number  total XP at which the next level starts; null at level 15
  $XPToNextLevel number  XP still missing for the next level (0 when only training is
                         missing); null at level 15
  $XPBlocked     bool    true while a training level holds the pilot back
  $BlockedLevel  number  the level that needs training, 0 when not blocked
  $BlockedXP     number  XP held back since the block (given back when training completes)
  $TrainingMode  string  'gt' for native GT pilots (GT runs the training), otherwise the
                         add-on pilot's mode: 'none' or 'external'


Reject reasons
--------------
  bad_payload         param2 is not a table, $Pilot or $Source missing or invalid,
                      no usable ship, the pilot is not the pilot of $Ship, $Ship not
                      player-owned, unknown $TrainingMode, $Amount outside 1-1000000,
                      $Level outside 2-15
  not_player_owned    the pilot does not belong to the player
  already_native      RegisterPilot: the ship is on a GT order (directly, or Mimic under a
                      GT commander); GT already runs this pilot
  not_external_owner  RegisterPilot: another mod owns the pilot. UnregisterPilot and
                      CompleteTraining: the pilot was not registered by your $Source
  not_registered      the pilot has no GT record
  not_blocked         CompleteTraining: the pilot is not in TrainingMode 'external' or is not
                      blocked at $Level
  vanilla_xp_only     the player has set GT to vanilla XP only (AddPilotXP, CompleteTraining)


Rules
-----
- Add-on pilots earn XP and levels like GT pilots: management and piloting skills follow the
  level, GT's level-up notifications show, the player's XP multiplier applies to AddPilotXP,
  and the commander bonus works both ways.
- GT never gives an add-on pilot's ship orders, never renames the ship and never adds the
  (T:n) tag to the pilot. Pilot exchange and the Trading Academy leave add-on pilots alone.
- TrainingMode 'none': the pilot levels freely, no training needed.
  TrainingMode 'external': GT blocks at its training levels like for its own pilots, but does
  not send the pilot to a training station and shows no training notice. You get
  GT_API_TrainingNeeded and answer with GT_API_CompleteTraining.
- Handover: if the player puts the ship on a GT order (directly, or Mimic under a GT
  commander), GT takes the pilot over, keeps its XP and sends GT_API_PilotReleased.
- Register a pilot before you award it XP; an award for an unknown pilot is rejected.


Example
-------
Register a pilot, award XP later, and react to its level-ups. Start them with
<signal_cue_instantly cue="md.MyAddon_GT.MyAddon_Register" param="$pilot"/> and, once the
pilot has done something worth XP, <signal_cue_instantly cue="md.MyAddon_GT.MyAddon_Award" param="$pilot"/>.

<mdscript name="MyAddon_GT" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="md.xsd">
  <cues>
    <cue name="MyAddon_Register" instantiate="true">
      <conditions>
        <event_cue_signalled/>
      </conditions>
      <actions>
        <do_if value="@global.$GT_API_Version ge 2">
          <signal_objects object="player.galaxy" param="'GT_API_RegisterPilot'"
            param2="table[$Pilot = event.param, $Source = 'my_addon', $TrainingMode = 'none']"/>
        </do_if>
      </actions>
    </cue>

    <cue name="MyAddon_Award" instantiate="true">
      <conditions>
        <event_cue_signalled/>
      </conditions>
      <actions>
        <do_if value="@global.$GT_API_Version ge 2">
          <signal_objects object="player.galaxy" param="'GT_API_AddPilotXP'"
            param2="table[$Pilot = event.param, $Amount = 50, $Source = 'my_addon']"/>
        </do_if>
      </actions>
    </cue>

    <cue name="MyAddon_OnLevelUp" instantiate="true">
      <conditions>
        <event_object_signalled object="player.galaxy" param="'GT_API_PilotLevelUp'"/>
        <check_value value="@event.param2.$Source == 'my_addon'"/>
      </conditions>
      <actions>
        <set_value name="$p" exact="event.param2"/>
        <show_notification text="@$p.$Pilot.name + ' reached GT level ' + $p.$NewLevel"/>
      </actions>
    </cue>

    <cue name="MyAddon_OnRejected" instantiate="true">
      <conditions>
        <event_object_signalled object="player.galaxy" param="'GT_API_PilotXPRejected'"/>
        <check_value value="@event.param2.$Source == 'my_addon'"/>
      </conditions>
      <actions>
        <debug_text text="'[my_addon] GT rejected ' + event.param2.$Request + ': ' + event.param2.$Reason" chance="100"/>
      </actions>
    </cue>
  </cues>
</mdscript>


Known gaps
----------
- XP given back when training completes sends no GT_API_PilotXPGained; the next
  XPGained or the LevelUp shows the new total.
- Level changes from cheats, the settings resync and the Trading Academy send no
  GT_API_PilotLevelUp.
