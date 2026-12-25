# TerrainZoom

A small World of Warcraft: Forever addon for the world map. It works with the standard map and alongside Leatrix Maps.

- **Terrain zoom:** keep scrolling past the map's normal maximum zoom and the real terrain fades in. Up to that point nothing changes.
- **Remembered position:** close and reopen the map and it's still at the same spot and zoom, as long as you're in the same zone. It resets when you log out or `/reload`.
- **Crosshair button** (bottom right of the map): left-click shows your whole zone, right-click centers on you.

No settings and no libraries. The terrain images are already in the game; the addon only lists which ones to show.

## Install

1. Close the game.
2. Download this repository (**Code > Download ZIP**) and unzip it.
3. Copy the inner `TerrainZoom` folder (the one with `TerrainZoom.toc` in it) to `World of Warcraft\_forever_\Interface\AddOns\`.

Don't run it together with addons that replace the map or its zoom, such as MapUtils or TerrainWorldMap.

**With OpenMap,** TerrainZoom turns itself off, because OpenMap has its own terrain and can remember your position: in its menu, open **More** and pick **Always remember** under **Reopen map**.

## Good to know

- Continent, world and dungeon maps are unchanged. So are Ironforge and Undercity, where the terrain would show the land above the city.
- If you were looking at another zone's map and reopen the map in combat, it opens on your own zone. The game doesn't let addons switch maps in combat, so your spot returns afterwards.
- Right-clicking an icon that was added to the map during combat might not zoom out until combat ends.
- Mountains and zone edges can look blocky or unfinished. That's how the game's own terrain images look in places players can't reach.
- To adjust the fade or the maximum zoom, edit the numbers at the top of `TerrainZoom.lua`.

## Development

`luajit tests/run.lua` runs the tests; the top of that file says how to fetch the game code they need. `python tools/status.py` checks whether a game update needs attention.

## License

MIT, see `LICENSE`. World of Warcraft and its artwork belong to Blizzard Entertainment; this addon isn't affiliated with or endorsed by them.
