# Slopcraft

Crafting profit from an Auction House snapshot, for World of Warcraft: Forever (1.60.1, Interface 16001).

You scan the Auction House by hand; Slopcraft then ranks recipes by profit per profession:
what the product sells for, minus the auction house cut, minus the cheapest way to get the reagents.

The addon only reads. It never buys, bids, posts or cancels, and it scans only when you ask.

## Install

Copy this folder to `World of Warcraft\_forever_\Interface\AddOns\slopcraft` (the folder name must stay `slopcraft`), then restart the game or `/reload`. The `tools` folder is not needed in game.

## Use

1. **Recipes** for every profession are bundled. Optionally open your own profession windows once: that marks which recipes you know (for the "Only recipes I know" filter) and corrects the bundled data with what the game reports.
2. **Scan.** Talk to an auctioneer and click **Scan Auction** above the Auction House window. Do not search or browse until it reports "scan done": another search cancels the scan and keeps the old snapshot.
3. **Read.** Click **Crafting Profit** (above the Auction House window, or above any profession window, where it opens on that profession) or type `/sc`. Pick a profession on the left, type in the search box (top right) to filter by item name, click a column header to sort, hover a row The **Vendor (each)** column is what a vendor pays for the product; it turns green when that beats the Auction House after its cut. Hover a row for the reagent breakdown, shift-click a row to link the item.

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
