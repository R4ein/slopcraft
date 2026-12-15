# Slopcraft

Crafting profit from an Auction House snapshot, for World of Warcraft: Forever (1.60.1, Interface 16001).

You scan the Auction House by hand; Slopcraft then ranks recipes by profit per profession:
what the product sells for, minus the auction house cut, minus the cheapest way to get the reagents.

The addon only reads. It never buys, bids, posts or cancels, and it scans only when you ask.

## Features

- **Crafting profit per profession**: cost of reagents (vendor, Auction House or crafted, whichever is cheapest), sale price, vendor price, profit, margin, units listed and units sold per day, in a sortable, searchable window.
- **All professions bundled**: about 2,500 recipes ship with the addon, so you can check professions none of your characters have.
- **One-click Auction House scan**, started only by you. No background scanning.
- **Scan history**: usual price and a sold-per-day estimate for every item, built up from your own scans.
- **Farm sessions**: record what you farmed and see what each farm is worth per hour at today's prices.
- **Tooltip prices**: last scanned Auction House price on every item tooltip.
- **Master Chef** legacy talent support for cooking yields.
- **Optional Auctionator prices**: if Auctionator is installed, Slopcraft offers to use its price database instead of its own scan.
- **Minimap button and settings window**: everything the chat commands do, with checkboxes and buttons.
- No libraries, no dependencies, no network access. Everything stays in your own saved variables file.

## Install

With the CurseForge app: install [Slopcraft](https://www.curseforge.com/wow/addons/slopcraft) for World of Warcraft: Forever and restart the game.

By hand: unpack the release zip so that the files end up in `World of Warcraft\_forever_\Interface\AddOns\slopcraft` (the folder name must be exactly `slopcraft`), then restart the game. The `tools` folder in the source repository is not needed in game.

## Use

1. **Recipes** for every profession are bundled. Optionally open your own profession windows once: that marks which recipes you know (for the "Only recipes I know" filter) and corrects the bundled data with what the game reports.
2. **Scan.** Talk to an auctioneer and click **Scan Auction** above the Auction House window. Do not search or browse until it reports "scan done": another search cancels the scan and keeps the old snapshot.
3. **Read.** Click **Crafting Profit** (above the Auction House window, or above any profession window, where it opens on that profession) or type `/sc`. Pick a profession on the left, type in the search box (top right) to filter by item name, click a column header to sort, hover a row The **Vendor (each)** column is what a vendor pays for the product; it turns green when that beats the Auction House after its cut. Hover a row for the reagent breakdown, shift-click a row to link the item.

## Using Auctionator's prices

If Auctionator is installed, Slopcraft asks once whether to use its prices. With that chosen, crafting profit is calculated from Auctionator's database, kept current by Auctionator's own scans, and Slopcraft's Scan Auction button is hidden. Change it any time in the settings window or with `/sc source own|auctionator`.

Auctionator has no official way to tell other addons how many units are listed. Slopcraft reads that from Auctionator's price history where it can (the count from the last day Auctionator saw the item); if your Auctionator version stores it differently, the **Listed** column stays empty and the minimum-supply filter is ignored. Slopcraft adds no tooltip lines of its own while Auctionator is the source. **Sold/day** needs Slopcraft's own scans.

## Minimap button and settings

Left-click the minimap button to open the crafting profit window; right-click it for a menu with **Settings**; drag it to move it around the minimap. The settings window (also `/sc settings`, or the Settings button in the profit window) has every option the chat commands offer. Hide the button there or with `/sc minimap off`.

## Scan history: "Sold/day"

Every scan is compared with the previous one. Units of an item that disappeared in between are counted as sold, and the price is folded into a running average. After two or more scans spanning at least two hours:

- the **Sold/day** column shows roughly how many units leave the Auction House per day (click the header to sort by it);
- the row tooltip shows the usual price, how far today is from it, and "whole market per day" (profit x units sold per day).

It is an estimate: expired and cancelled auctions also count as "sold", and new listings can hide sales. Scans more than 36 hours apart are not compared. A few scans a day gives usable numbers within a week.

## Farm sessions: "what should I farm today"

1. Click **Start farming** (bottom right of the window) or type `/sc farm start [name]`. Without a name the zone is used.
2. Farm. The addon watches your bags: whatever you end up holding counts, whether looted, gathered or skinned. Money picked up counts too.
3. Click **Stop farming** or type `/sc farm stop`.

The **Farming** list on the left shows every session revalued with the latest scan: what the haul is worth today, gold per hour today, and how that compares with the day you farmed it. Sort by "Per hour today" to see which of your own farms pays best right now. Hover a session for the loot breakdown; right-click to delete it.

Rules it follows:

- Anything bought, sold, mailed, banked or traded during a session is ignored (items and money).
- Items you use up or destroy are taken out of the haul again; smelting ore leaves you with bars, and the bars are what counts.
- Items with no Auction House listing count at vendor price.
- Worn equipment counts as carried, so swapping gear during a session is not loot.
- Only time in game counts; a running session survives `/reload` and relogging.
- One rare item with a single silly listing can inflate a session. Check the breakdown.

## Commands

`/sc` or `/slopcraft`:

- `/sc` – open or close the results window
- `/sc scan` – same as the Scan Auction button
- `/sc scan full` – use the game's full dump instead; limited by the game to one per 15 minutes per account
- `/sc top [profession]` – print the ten most profitable recipes to chat
- `/sc farm` – open the farm sessions list; `/sc farm start [name]`, `/sc farm stop`, `/sc farm status`
- `/sc tooltip on|off` – Auction House price on item tooltips: lowest price from the last scan and its age, the stack total for bag items, and the usual price, units listed and sold per day once there is history
- `/sc history` – how much scan history there is; `/sc history reset` clears it
- `/sc cut <percent>` – auction house cut used in the maths (default 5; the neutral house takes more)
- `/sc minsupply <units>` – hide products with fewer units listed
- `/sc subcraft on|off` – whether a reagent may be costed as crafted
- `/sc chef auto|off|<percent>` – Master Chef talent (see below); the **Master Chef** button in the window steps through the same settings
- `/sc debug on|off|clear|<lines>` – log what each scan did (pages, waits, retries, stalls) to chat and to the saved variables file, for tracking down stuck scans
- `/sc settings` – open the settings window
- `/sc source own|auctionator` – where prices come from
- `/sc minimap on|off` – show or hide the minimap button
- `/sc blocked` – list actions the game blocked, with the addon and function it blamed; `/sc hooks on|off` (then `/reload`) turns off Slopcraft's watch on Auction House searches, to test for clashes with other addons
- `/sc recipes` – recipe count per profession
- `/sc probe` – save a dump of what the client API exposes to SavedVariables, for troubleshooting

## How the numbers are made

- **Sale price** is the lowest listing of the product in the last scan.
- **Reagent cost** is the cheapest of: vendor price, lowest Auction House listing, or crafting the reagent yourself (followed three levels deep). Crafting only counts for recipes the game listed in one of your own profession windows, so open those once; `/sc subcraft off` disables it. The tooltip shows which was used.
- **Profit** = sale price x quantity made x (1 - cut) - reagent cost.
- Recipes with a missing price are not given a number; they show what is missing instead.
- **Master Chef** (legacy talent, 10% chance per point to make a cooking product twice): cooking recipes count the average yield, so 5 points make a recipe that yields 1 count as 1.5. The points are read from your talents; if the game will not say, the bonus stays off until you set it with the button or `/sc chef <percent>`.
- **Incomplete scans:** when the server stops answering, the scan retries a few times, then saves what it has and says so. Items it did not reach (the most expensive ones) keep their price from the previous snapshot; scan again for fresh ones.

## Limits

- Lowest-listing prices say nothing about how fast an item sells. One overpriced listing on an empty market looks like a great profit. Check the "Listed" column.
- Deposits are ignored, and the cut is a setting because the game does not report it.
- Vendor prices cover a short built-in list of reagents (`data_vendor.lua`). They are Classic values unless the generator was run with `ItemSparse`, and are corrected when you open a merchant that sells the reagent.
- Snapshots are kept per faction. PvE and PvP rulesets cannot be told apart by the addon: rescan after switching between them.
- Recipes with a cooldown are only marked as such when they come from the bundled database.

## Bundled recipe database

`data_recipes.lua` holds every profession's recipes (about 2,500, from client build 1.60.1.71346) so that professions none of your characters have are covered too. It includes recipes that may not be obtainable in game; those simply show as "not on AH". It is rebuilt by `tools/gen_recipes.ps1` (Windows PowerShell, nothing to install):

1. Export these client tables as CSV for the current build into `tools/csv/`: `SkillLine`, `SkillLineAbility`, `SpellReagents`, `SpellEffect`, `SpellName`, `SpellCooldowns` (optional) and `ItemSparse` (optional, gives real vendor prices). For example `https://wago.tools/db2/SpellReagents/csv?build=1.60.1.71346`.
2. Run `powershell -ExecutionPolicy Bypass -File tools\gen_recipes.ps1`.
3. `/reload` in game.

Regenerate after a patch that changes recipes. Recipes read from an open profession window always override the bundled ones.

## Compatibility

- World of Warcraft: Forever, client 1.60.1 (Interface 16001). Not tested on any other version of the game.
- Works in any client language: recipes and prices are matched by ID, item names come from the game. The addon's own text is English only.
- Standalone: it needs no other addon. Auctionator is optional and only used if you choose it as the price source.

## Is this allowed?

Slopcraft only reads what the Auction House window already shows you, and only when you click. It does not buy, bid, post, cancel or automate anything, which is what the game's rules forbid. It is free, its code is plain readable Lua, and it shows no advertising.

## Support

Bugs and requests: https://github.com/R4ein/slopcraft/issues. Downloads: https://www.curseforge.com/wow/addons/slopcraft or the GitHub releases page. For a scan that gets stuck, run `/sc debug on`, scan again, `/reload`, and attach the last lines of `/sc debug 50`.

## Licence and credits

Slopcraft is free software under the GNU General Public License, version 3; see `LICENSE`.

`data_recipes.lua` and the prices in `data_vendor.lua` are facts (recipe reagents, yields, vendor prices) extracted from the game client's data tables. World of Warcraft and that data belong to Blizzard Entertainment; Slopcraft is not affiliated with or endorsed by Blizzard.

Written by raein@systhors.com [Slopfury Industries, EU PvP] together with Claude Fable 5.2, an AI model by Anthropic.
