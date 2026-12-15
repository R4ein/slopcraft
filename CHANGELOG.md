# Changelog

## 0.2.1

- CurseForge project ID in the addon metadata, so the CurseForge app recognises manual installs.
- README links to the CurseForge page.
- No changes to how the addon works.

## 0.2.0

- Auctionator can be used as the price source instead of Slopcraft's own scan; Slopcraft asks once when Auctionator is installed.
- Minimap button: left-click opens the crafting profit window, right-click opens a menu with Settings.
- Settings window with every option the chat commands offer.
- With Auctionator as the source, units listed are read from its price history where available.
- Settings button in the crafting profit window.
- New commands: `/sc settings`, `/sc source`, `/sc minimap`, plus `/sc blocked` and `/sc hooks` for tracking down clashes with other addons.

## 0.1.2

- Packaging for CurseForge: changelog, licence notes, addon list icon and metadata.
- README rewritten as a project description.

## 0.1.1

- Incomplete scans keep the older price of items they did not reach instead of dropping them.
- The scan waits longer for the last retry before giving up.
- Farm sessions: a doubled window event can no longer pause loot tracking; swapping gear is not counted as loot.
- Master Chef: no bonus is assumed when the talent points cannot be read.
- Tooltip errors go to the debug log, not chat.

## 0.1.0

- First release: Auction House scan on request, bundled recipes for all professions, crafting profit window with search and filters, scan history with sold-per-day estimates, farm session tracker, tooltip prices, vendor price column, Master Chef support, scan debug log.
