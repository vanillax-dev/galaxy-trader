# Galaxy Trader

Galaxy Trader (GalaxyTrader MK3) is an automated trading mod for X4: Foundations. You give a
ship a Galaxy Trader order, and it finds trades, flies them and earns money on its own. Its
pilot gains experience as it goes.

## Features

- **Five orders:**
  - **MK1** sells the products of one of your stations.
  - **MK2** moves wares between stations you list.
  - **MK3** roams for profit.
  - **MK4** supplies your stations.
  - **Galaxy Miner** gathers resources and delivers them.
- **Pilot progression:** pilots earn XP from trades and climb 15 levels and six ranks, from
  Apprentice to Long-Distance Merchant. Higher levels allow longer trade routes (up to 25
  jumps). You can switch to the game's own piloting XP in Global Settings.
- **Training:** pilots take a certification exam at levels 3, 6, 9 and 12. It can run
  automatically or by hand. The Trading Academy sells on-demand courses to levels 4, 7 and 13.
- **Fleet coordination:** ships that share a home sector share a trade cache, so later ships
  skip the full market scan. Short reservations stop two ships from taking the same deal.
- **Threat intelligence:** pilots notice hostile ships, blacklist dangerous sectors and route
  around them.
- **Maintenance:**
  - From pilot level 12, ships go for repairs on their own when hull damage passes a set
    threshold.
  - At level 15, ships restock their countermeasures, drones and laser towers on their own.
- **Ship modifications (when enabled in Global Settings):** Trade Consortium hull and engine
  mods are installed automatically by pilot level, ship class and your Consortium research.
  Your own mods are never touched.
- **Ship naming (optional, off by default):** ship names show rank, level, XP and current
  activity.
- **Diagnose:** right-click a trader for a full diagnostic report.
- **MK3 faction filter:** fleet commanders can block trading with chosen factions.
- **Pilot exchange:** plans swaps that put your best pilots on your largest ships; you review
  the plan and confirm it.

## Requirements

- X4: Foundations 9.00 or later
- Required: SirNukes Mod Support APIs. Provides GT's Global Settings menu and its right-click
  menus.
- Recommended: kuertee UI Extensions and HUD. Needed for the windows behind GT's right-click
  menus (Diagnose, Trading Academy, Promote, Rename and others), the GalaxyTrader Fleet screen,
  the MK3 faction filter and the pilot exchange plan. GT's trading works without it.
- Optional: the Boron, Split and Terran DLCs

## Install

**Steam Workshop:** subscribe to [Galaxy Trader on the Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=<WORKSHOP_ITEM>).

**Without Steam:**

1. Download [galaxy_trader.zip](https://github.com/vanillax-dev/galaxy-trader/releases/latest/download/galaxy_trader.zip)
   from the latest release.
2. Extract it into the X4 `extensions` folder, so that you get
   `extensions/galaxy_trader/content.xml`.
3. Start X4 and check that Galaxy Trader is enabled under Settings > Extensions.

Both use the same folder, `extensions/galaxy_trader`:

- If you installed GT by hand, delete that folder before you subscribe. Your saves keep
  their traders, pilots and settings.
- Unsubscribing does not remove the folder. Delete it yourself if you want GT gone.

## Links

- **Steam Workshop:** [Galaxy Trader](https://steamcommunity.com/sharedfiles/filedetails/?id=<WORKSHOP_ITEM>)
- **Download without Steam:** [GitHub Releases](https://github.com/vanillax-dev/galaxy-trader/releases/latest)
- **Documentation:** [vanillax.dev](https://vanillax.dev/galaxy-trader/)
- **Bugs and questions:** [Vanilla X Discord](https://discord.gg/xQAZjBNrJg)

Modders: the XP API for add-on mods is documented at
https://vanillax.dev/galaxy-trader/api/xp-api/.

## Credits

GoAhead (Critical_Orbit) created Galaxy Trader. It is maintained by GamingShane (Vanilla X).

## License

The code is MIT licensed; see [LICENSE.md](LICENSE.md). The documentation on [vanillax.dev](https://vanillax.dev/galaxy-trader/) is
licensed CC BY 4.0.

Parts of Galaxy Trader are developed with AI assistance.
