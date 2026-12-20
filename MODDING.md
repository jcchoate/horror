# Kill the Light Modding

The desktop build includes a data-driven mod manager. Mods are validated JSON
content packs; they do not execute Lua or JavaScript. This keeps a malformed
mod from replacing game code or taking down the game.

## Install and manage mods

1. Open **Mods** from the main menu.
2. Select **Import** and choose a folder containing a root-level `manifest.json`.
3. Use **Enable** to activate it. Changes to content apply immediately; the
   enabled list is saved between sessions.
4. Use **Disable** or **Remove** to manage it later.

Built-in examples from the project `mods/` folder are copied into the game's
user-data `mods` directory on first launch and start disabled. Enabled mods are
loaded at game startup. Imported mods and enable state remain outside the
installed game files. The browser preview does not have filesystem access and
can only display the manager's desktop-build notice.

Mods may depend on other mod IDs. Dependencies must be installed and enabled
first; incompatible manifests and missing dependencies are shown as errors in
the manager. Import a mod as a folder, or distribute that folder in a ZIP and
ask players to extract it before importing.

## Manifest format

Start with the complete [Field Notes example](./mods/field-notes/manifest.json):

```json
{
  "id": "my-first-mod",
  "name": "My First Mod",
  "description": "A short description.",
  "author": "Your name",
  "version": "1.0.0",
  "apiVersion": 1,
  "gameVersion": "1.x",
  "dependencies": [],
  "content": {
    "textures": [
      { "material": "frame", "color": "#777777" }
    ],
    "props": [],
    "entities": [],
    "maps": [],
    "easterEggs": [],
    "mechanics": {},
    "sounds": []
  }
}
```

`id` is a unique lowercase folder-safe ID. Versions use `MAJOR.MINOR.PATCH`.
`apiVersion` must be `1`. The supported `gameVersion` values are `*`, `1`,
`1.x`, `^1`, and `1.0.0`. `dependencies` is an array of installed mod IDs.

## Supported content

- **Texture/material colors:** `textures` entries replace the RGB tint for one
  built-in material: `floor`, `wall`, `ceiling`, `pillar`, `closet`, `door`,
  `fallenTile`, or `frame`. Colors use `#RRGGBB`. Arbitrary bitmap texture
  loading is not supported by the current Rive renderer.
- **Props and entities:** `props` entries and `entities` with `"type": "prop"`
  add non-colliding box decorations. Positions and sizes are in world meters:

  ```json
  {
    "position": [33.7, 4.15, 8.1],
    "size": [0.48, 0.32, 0.38],
    "material": "frame",
    "floor": 2,
    "map": 1
  }
  ```

  `floor` is 1 through 4. `map` can be `"all"` or a preset number 1 through 3.
  `content.maps` can add a `props` array to a specific preset. Mods cannot
  replace the game's core map geometry.
- **Easter eggs:** each entry supplies `text`, `position`, optional `yaw`,
  `floor`, `map`, `color`, and `strokes`. Each stroke is a line segment
  `[x1, y1, x2, y2]` relative to the position, with coordinates in -2..2.
  The strokes are rendered as small 3D marks on the wall; `text` is descriptive
  metadata, not a font-rendered label. Position the origin just outside the
  wall surface and set `yaw` to match its orientation.
- **Gameplay mechanics:** optional `walkSpeedMultiplier`,
  `sprintSpeedMultiplier`, and `monsterSpeedMultiplier` values range from 0.5
  to 2.0. Enabled values combine multiplicatively and are clamped to 0.5..2.0.
  These gameplay changes apply in Solo only; decorative content remains local
  in co-op.
- **Sounds:** `sounds` entries use a relative `.wav` or `.mp3` file path and
  one of the supported events, `menu.mods.open` or `run.start`:

  ```json
  { "event": "run.start", "file": "sounds/intro.wav" }
  ```

  Store the referenced file inside the mod folder.

Manifest files are limited to 256 KB, imported folders to 128 MB, and the
combined mod-manager state sent to the game to 60 KB. Asset paths must remain
inside the mod folder. Unknown content fields are ignored; invalid values are
reported in the manager instead of being applied.

## Current extension boundary

The loader supports material recolors, decorative world props, drawn wall
strokes, local event sounds, and a small set of Solo gameplay multipliers.
Arbitrary scripts, new monster AI, collision-changing entities, and fully
custom/replacement maps require additional engine hooks and are not part of
API v1.
