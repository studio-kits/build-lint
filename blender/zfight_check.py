"""Finds z-fighting inside a Blender model before you export it.

Reports faces with different materials that lie in the same plane, face the same way, overlap and can be seen.
Studio tools can't look inside a MeshPart, so this has to happen in Blender.

    blender -b model.blend --python blender/zfight_check.py

Exit code: 0 = clean, 1 = z-fighting found. From another script: zfight_check.check(objects) -> list of pairs.
Distances are in Blender units.
"""
import sys

import bpy
from mathutils import Vector

PLANE_TOLERANCE = 0.004
MIN_OVERLAP = 0.02
MIN_AREA = 1e-4


class Face:
    __slots__ = ("obj", "normal", "offset", "points", "look")

    def __init__(self, obj, normal, points, look):
        self.obj = obj
        self.normal = normal
        self.points = points
        self.offset = normal.dot(points[0])
        self.look = look


def _look(obj, index):
    slots = obj.material_slots
    material = slots[min(index, len(slots) - 1)].material if slots else None
    return material.name if material else None


def _faces(obj, depsgraph):
    """World-space triangles, with modifiers applied (that is what gets exported)."""
    evaluated = obj.evaluated_get(depsgraph)
    mesh = evaluated.to_mesh()
    mesh.calc_loop_triangles()
    matrix = obj.matrix_world
    out = []
    for tri in mesh.loop_triangles:
        points = [matrix @ mesh.vertices[i].co for i in tri.vertices]
        cross = (points[1] - points[0]).cross(points[2] - points[0])
        if cross.length / 2 < MIN_AREA:
            continue
        normal = cross.normalized()
        if matrix.determinant() < 0:  # a mirrored object flips its winding
            normal = -normal
            points.reverse()
        out.append(Face(obj, normal, points, _look(obj, tri.material_index)))
    evaluated.to_mesh_clear()
    return out


def _wide_enough(a, b, normal):
    for poly in (a, b):
        for i, p in enumerate(poly):
            axis = normal.cross(poly[(i + 1) % len(poly)] - p)
            if axis.length < 1e-6:
                continue
            axis.normalize()
            da = [q.dot(axis) for q in a]
            db = [q.dot(axis) for q in b]
            if min(max(da), max(db)) - max(min(da), min(db)) < MIN_OVERLAP:
                return False
    return True


def _overlap(a, b):
    """The part of triangle a that lies inside triangle b."""
    if not _wide_enough(a.points, b.points, a.normal):
        return None
    poly = a.points
    for i, start in enumerate(b.points):
        inward = b.normal.cross(b.points[(i + 1) % 3] - start).normalized()
        clipped = []
        for j, p in enumerate(poly):
            q = poly[(j + 1) % len(poly)]
            dp, dq = inward.dot(p - start), inward.dot(q - start)
            if dp >= 0:
                clipped.append(p)
            if dp * dq < 0:
                clipped.append(p.lerp(q, dp / (dp - dq)))
        poly = clipped
        if len(poly) < 3:
            return None
    return poly


def _inside(point, obj):
    local = obj.matrix_world.inverted() @ point
    box = [Vector(c) for c in obj.bound_box]
    for i in range(3):
        values = [c[i] for c in box]
        if local[i] < min(values) - 1e-3 or local[i] > max(values) + 1e-3:
            return False
    ok, closest, normal, _ = obj.closest_point_on_mesh(local)
    return ok and (local - closest).dot(normal) < 0


def _visible(a, b, poly, objects):
    centre = sum(poly, Vector()) / len(poly)
    others = [o for o in objects if o is not a.obj and o is not b.obj]
    for point in [centre] + [centre.lerp(p, 0.8) for p in poly]:
        probe = point + a.normal * 0.01
        if not any(_inside(probe, o) for o in others):
            return True
    return False


def check(objects=None):
    """Returns sorted, unique (object, object) name pairs. A pair can name one object twice."""
    if objects is None:
        objects = bpy.context.scene.objects
    objects = [o for o in objects if o.type == "MESH" and o.data.polygons]
    depsgraph = bpy.context.evaluated_depsgraph_get()
    groups = {}
    for obj in objects:
        for face in _faces(obj, depsgraph):
            key = tuple(round(c * 500) for c in face.normal)
            groups.setdefault(key, []).append(face)

    pairs = set()
    for faces in groups.values():
        faces.sort(key=lambda f: f.offset)
        for i, a in enumerate(faces):
            for b in faces[i + 1:]:
                if b.offset - a.offset > PLANE_TOLERANCE:
                    break
                if a.look == b.look:
                    continue
                pair = tuple(sorted((a.obj.name, b.obj.name)))
                if pair in pairs:
                    continue
                poly = _overlap(a, b)
                if poly and _visible(a, b, poly, objects):
                    pairs.add(pair)
    return sorted(pairs)


def main():
    pairs = check()
    for a, b in pairs:
        print(f"Z-FIGHT {a} <-> {b}")
    print(f"{len(pairs)} z-fighting pair(s)")
    return 1 if pairs else 0


if __name__ == "__main__":
    sys.exit(main())
