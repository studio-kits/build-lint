# Build Lint

Find the mistakes in a Roblox build before your players do.

![build-lint demo](images/demo.svg)

Real output in Studio, on a small test map. The `[click]` lines are the plugin's buttons.

Build Lint started as a set of checks made while building a whole town for a Roblox game. It is a Studio plugin plus a few scripts for Blender and uploading.

| Tool | What it does |
| --- | --- |
| **Find flicker / Fix flicker** | Finds overlapping faces that flicker (z-fighting), at any rotation, and pulls them 0.02 studs apart |
| **Lock area / Check locks** | Remembers a finished area and tells you if a part later moved, changed, vanished or appeared |
| **Audit** | Finds duplicate parts, loose parts, parts below the world, empty sounds and tiny leftovers |
| `blender/zfight_check.py` | Finds flicker inside a Blender model before you export it |
| `blender/export_fbx.py` | Exports a `.blend` to `.fbx` for Roblox, and stops if the model would flicker |
| `cli/rbx_upload.py` | Uploads models, images and sounds through Open Cloud |

## Install the plugin

1. Download `BuildLint.rbxmx` from the Releases page, or build it with `python scripts/build_plugin.py`.
2. In Studio, open the **Plugins** tab and click **Plugins Folder**.
3. Put the file in that folder and restart Studio.

Select a Model or Folder and click a button. With nothing selected, it checks the whole Workspace. Results appear in the Output window, and the problem parts are selected for you.

**Fix flicker** and **Lock area** change your place, and each is one Ctrl+Z step. Save before your first big fix.

## What to know

- **Find flicker** checks block Parts only. Meshes, unions, wedges, decals and textures are not checked.
- Two faces that look identical are ignored, because you can't see them flicker.
- Faces hidden behind other parts are ignored. Doors open, so give your door Models the tag `Door` and they will never count as hiding something.
- **Fix flicker** trims the less important part. Parts with "wall" or "floor" in the name are trimmed last. Unanchored parts are skipped.
- One part can overlap several others, so run **Find flicker** again after a fix.
- Give a part the tag `BuildLintIgnore` to leave it out of flicker checks and audits.
- Locks are stored in `ServerStorage.BuildLintLocks`. Delete a lock's folder to unlock it, or lock the area again after a change you meant to make.

## Use it from a script

```lua
local hits, scanned = ZFight.scan({ workspace.Map }, { minOverlap = 0.05 })
local fixed, skipped = ZFight.fix(hits)

PartLock.save("Kitchen", workspace.Map.Kitchen)
for _, result in PartLock.checkAll() do
	print(result.label, result.ok, result.message)
end

local issues = Audit.run({ workspace.Map }, { rules = { SpeckPart = false } })
```

## Blender

```
blender -b model.blend --python blender/zfight_check.py
blender -b model.blend --python blender/export_fbx.py -- model.fbx
```

Both exit with code 1 if the model has flickering faces. Add `--allow-zfight` after the file name to export anyway. Your `.blend` is never saved over.

## Uploading

Needs Python 3.9 or newer and nothing else. Create an API key with the Assets API (read and write) in the [Creator Dashboard](https://create.roblox.com/dashboard/credentials) and put it in the `ROBLOX_API_KEY` environment variable. Never put a key in a file you share.

```
python cli/rbx_upload.py chair.fbx --user-id 123 --dry-run
python cli/rbx_upload.py chair.fbx --user-id 123
python cli/rbx_upload.py door.wav --name "Door slam" --group-id 456
python cli/rbx_upload.py chair.fbx --update 789
```

## Tests

```
python -m unittest discover tests
blender -b --factory-startup --python-exit-code 1 --python tests/blender_test.py
```

`tests/studio_test.luau` covers the plugin's modules; how to run it is at the top of the file.

## Help out

Bug reports are welcome. For a wrong or missed result, include the parts' sizes, positions and rotations, or a small `.rbxm` file. See [CONTRIBUTING.md](CONTRIBUTING.md).

Built with help from AI coding tools. Not made by or connected to Roblox. [MIT licence](LICENSE).
