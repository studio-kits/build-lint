"""Exports a .blend to an .fbx with the size and rotation Roblox expects. Your .blend is never saved over.

    blender -b model.blend --python blender/export_fbx.py -- model.fbx

Stops with exit code 1 if the model has z-fighting. Add --allow-zfight after the file name to export anyway.
"""
import sys
from pathlib import Path

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
import zfight_check  # noqa: E402


def export(path):
    bpy.ops.object.select_all(action="DESELECT")
    meshes = [o for o in bpy.context.view_layer.objects if o.type == "MESH" and o.visible_get()]
    for obj in meshes:
        obj.select_set(True)
    if meshes:
        bpy.context.view_layer.objects.active = meshes[0]
        # Applying a transform fails on mesh data shared by several objects.
        bpy.ops.object.make_single_user(object=True, obdata=True)
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.export_scene.fbx(
        filepath=str(path),
        object_types={"MESH", "ARMATURE", "EMPTY"},
        apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True,
        path_mode="COPY",
        embed_textures=True,
    )


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    files = [a for a in args if not a.startswith("--")]
    if len(files) != 1:
        print(__doc__)
        return 2
    if zfight_check.main() and "--allow-zfight" not in args:
        print("Not exported. Fix the faces above, or add --allow-zfight.")
        return 1
    path = Path(files[0]).resolve()
    export(path)
    print(f"Exported {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
