"""blender -b --factory-startup --python-exit-code 1 --python tests/blender_test.py"""
import sys
import tempfile
from pathlib import Path

import bpy

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "blender"))
import export_fbx  # noqa: E402
import zfight_check  # noqa: E402


def reset():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()


def box(name, location, size, material):
    bpy.ops.mesh.primitive_cube_add(size=1, location=location)
    obj = bpy.context.object
    obj.name = name
    obj.scale = size
    obj.data.materials.append(bpy.data.materials.get(material) or bpy.data.materials.new(material))
    bpy.context.view_layer.update()
    return obj


def expect(label, count):
    found = zfight_check.check()
    assert len(found) == count, f"{label}: expected {count}, found {found}"
    print("ok", label)


reset()
box("A", (0, 0, 0), (2, 2, 2), "Red")
b = box("B", (0.5, 0, 0.5), (2, 1, 1), "Blue")  # top faces both at z = 1
expect("flush faces are found", 1)

b.data.materials[0] = bpy.data.materials["Red"]
expect("same material is ignored", 0)
b.data.materials[0] = bpy.data.materials["Blue"]

b.location.z += 0.02
bpy.context.view_layer.update()
expect("0.02 apart is clean", 0)
b.location.z -= 0.02

box("Lid", (0, 0, 1.5), (4, 4, 1), "Green")
expect("covered faces are ignored", 0)

reset()
box("A", (0, 0, 0), (4, 1, 1), "Red")
box("B", (0, 0, 0), (1, 4, 1), "Blue")  # a plus shape: no corner of either lies inside the other
expect("crossing boxes are found", 1)

reset()
box("A", (0, 0, 0), (1, 1, 1), "Red")
box("B", (1, 0, 0), (1, 1, 1), "Blue")  # side by side: flush, but only touching
expect("touching boxes are clean", 0)

reset()
box("A", (0, 0, 0), (2, 3, 1), "Red")
with tempfile.TemporaryDirectory() as folder:
    out = Path(folder) / "a.fbx"
    export_fbx.export(out)
    assert out.stat().st_size > 1000
    reset()
    bpy.ops.import_scene.fbx(filepath=str(out))
    size = sorted(round(d, 3) for d in bpy.context.selected_objects[0].dimensions)
    assert size == [1, 2, 3], size
print("ok export keeps the size")
print("ALL BLENDER TESTS PASSED")
