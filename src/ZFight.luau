--!strict
-- ZFight: finds z-fighting between block Parts - two different-looking faces that lie in the same plane, face the
-- same way, overlap, and can actually be seen. Works at any rotation.
--
--   local hits, scanned = ZFight.scan({ workspace.Map })
--   local fixed, skipped = ZFight.fix(hits)
--
-- MeshParts, unions, wedges and other shapes are not checked (use blender/zfight_check.py before exporting meshes).

local CollectionService = game:GetService("CollectionService")

local ZFight = {}

export type Options = {
	planeTolerance: number?, -- how far apart two faces can be and still flicker (studs)
	minOverlap: number?, -- ignore overlaps narrower than this (studs)
	doorTag: string?, -- parts inside a Model with this tag never hide a face, because doors open
	ignoreTag: string?, -- parts with this tag are skipped
	world: WorldRoot?, -- where visibility is tested (default: workspace)
}

export type Face = {
	part: Part,
	normal: Vector3,
	offset: number,
	center: Vector3,
	u: Vector3,
	v: Vector3,
	axis: number,
}

export type Hit = { a: Face, b: Face, point: Vector3 }

local TRIM = 0.02

local function hasTaggedModel(part: Instance, tag: string): boolean
	local model = part:FindFirstAncestorWhichIsA("Model")
	while model do
		if CollectionService:HasTag(model, tag) then
			return true
		end
		model = model:FindFirstAncestorWhichIsA("Model")
	end
	return false
end

-- Two faces that look identical can overlap without visible flicker.
local function look(p: BasePart): string
	local c = p.Color
	return string.format("%d,%d,%d,%s,%.2f", c.R * 255, c.G * 255, c.B * 255, p.Material.Name, p.Transparency)
end

local function facesOf(part: Part): { Face }
	local cf, half = part.CFrame, part.Size / 2
	local dirs = { cf.RightVector, cf.UpVector, cf.LookVector }
	local lengths = { half.X, half.Y, half.Z }
	local out = {}
	for i = 1, 3 do
		local j, k = i % 3 + 1, (i + 1) % 3 + 1
		for _, sign in { 1, -1 } do
			local normal = dirs[i] * sign
			local center = part.Position + normal * lengths[i]
			table.insert(out, {
				part = part,
				normal = normal,
				offset = normal:Dot(center),
				center = center,
				u = dirs[j] * lengths[j],
				v = dirs[k] * lengths[k],
				axis = i,
			})
		end
	end
	return out
end

-- "+ 0" turns -0 into 0. Without it, "-0" and "0" become different keys and one plane is split into two groups.
local function normalKey(n: Vector3): string
	return (math.round(n.X * 500) + 0) .. "," .. (math.round(n.Y * 500) + 0) .. "," .. (math.round(n.Z * 500) + 0)
end

local function corners(f: Face): { Vector3 }
	return { f.center + f.u + f.v, f.center + f.u - f.v, f.center - f.u - f.v, f.center - f.u + f.v }
end

local function wideEnough(a: { Vector3 }, b: { Vector3 }, f: Face, g: Face, minOverlap: number): boolean
	for _, edge in { f.u, f.v, g.u, g.v } do
		local axis = edge.Unit
		local a0, a1, b0, b1 = math.huge, -math.huge, math.huge, -math.huge
		for _, q in a do
			local t = q:Dot(axis)
			a0, a1 = math.min(a0, t), math.max(a1, t)
		end
		for _, q in b do
			local t = q:Dot(axis)
			b0, b1 = math.min(b0, t), math.max(b1, t)
		end
		if math.min(a1, b1) - math.max(a0, b0) < minOverlap then
			return false
		end
	end
	return true
end

-- The overlap of two rectangles in one plane: f's corners clipped by each side of g.
local function overlap(f: Face, g: Face, minOverlap: number): { Vector3 }?
	local poly = corners(f)
	if not wideEnough(poly, corners(g), f, g, minOverlap) then
		return nil
	end
	for _, side in { g.u, -g.u, g.v, -g.v } do
		local n = side.Unit
		local limit = n:Dot(g.center) + side.Magnitude
		local nextPoly = {}
		for i, p in poly do
			local q = poly[i % #poly + 1]
			local dp, dq = n:Dot(p) - limit, n:Dot(q) - limit
			if dp <= 0 then
				table.insert(nextPoly, p)
			end
			if (dp < 0 and dq > 0) or (dp > 0 and dq < 0) then
				table.insert(nextPoly, p:Lerp(q, dp / (dp - dq)))
			end
		end
		poly = nextPoly
		if #poly < 3 then
			return nil
		end
	end
	return poly
end

local function coveredByTerrain(point: Vector3, normal: Vector3): boolean
	if normal.Y > -0.9 then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }
	return workspace:Raycast(point - normal * 8, normal * 8.5, params) ~= nil
end

local function visiblePoint(poly: { Vector3 }, f: Face, g: Face, world: WorldRoot, doorTag: string): Vector3?
	local mid = Vector3.zero
	for _, q in poly do
		mid += q
	end
	mid /= #poly
	local probes = { mid }
	for _, q in poly do
		table.insert(probes, mid:Lerp(q, 0.8))
	end
	for _, q in probes do
		local probe = q + f.normal * 0.03
		local blocked = false
		for _, other in world:GetPartBoundsInBox(CFrame.new(probe), Vector3.one * 0.02) do
			if other ~= f.part and other ~= g.part and other.Transparency < 0.95 and not hasTaggedModel(other, doorTag) then
				blocked = true
				break
			end
		end
		if not blocked and not (world == workspace and coveredByTerrain(q, f.normal)) then
			return q
		end
	end
	return nil
end

function ZFight.scan(roots: { Instance }, options: Options?): ({ Hit }, number)
	local opts: Options = options or {}
	local planeTolerance = opts.planeTolerance or 0.004
	local minOverlap = opts.minOverlap or 0.05
	local doorTag = opts.doorTag or "Door"
	local ignoreTag = opts.ignoreTag or "BuildLintIgnore"
	local world: WorldRoot = opts.world or workspace

	local groups: { [string]: { Face } } = {}
	local visited: { [Instance]: boolean } = {}
	local scanned = 0
	local function add(inst: Instance)
		if visited[inst] then
			return
		end
		visited[inst] = true
		if inst:IsA("Part") and inst.Shape == Enum.PartType.Block and inst.Transparency < 0.9
			and not CollectionService:HasTag(inst, ignoreTag) then
			scanned += 1
			for _, face in facesOf(inst) do
				local key = normalKey(face.normal)
				groups[key] = groups[key] or {}
				table.insert(groups[key], face)
			end
			if scanned % 3000 == 0 then
				task.wait()
			end
		end
	end
	for _, root in roots do
		add(root)
		for _, inst in root:GetDescendants() do
			add(inst)
		end
	end

	local hits: { Hit } = {}
	local seen: { [Part]: { [Part]: boolean } } = {}
	local steps = 0
	for _, list in groups do
		table.sort(list, function(x, y)
			return x.offset < y.offset
		end)
		for i, f in list do
			for j = i + 1, #list do
				local g = list[j]
				if g.offset - f.offset > planeTolerance then
					break
				end
				steps += 1
				if steps % 20000 == 0 then
					task.wait()
				end
				local pairSeen = (seen[f.part] and seen[f.part][g.part]) or (seen[g.part] and seen[g.part][f.part])
				if f.part ~= g.part and not pairSeen and look(f.part) ~= look(g.part) then
					local poly = overlap(f, g, minOverlap)
					local point = poly and visiblePoint(poly, f, g, world, doorTag)
					if point then
						seen[f.part] = seen[f.part] or {}
						seen[f.part][g.part] = true
						table.insert(hits, { a = f, b = g, point = point })
					end
				end
			end
		end
	end
	return hits, scanned
end

local function importance(p: Part): number
	local name = p.Name:lower()
	local score = p.Size.X * p.Size.Y * p.Size.Z / 1e4
	if name:find("wall", 1, true) then
		score += 3
	end
	if name:find("floor", 1, true) then
		score += 2
	end
	return score
end

-- Pulls the less important part's face in by 0.02 studs. Unanchored parts are skipped, because resizing something
-- that is welded or simulated can shift it. Returns fixed, skipped. Scan again afterwards: one part can be in
-- several hits and is only trimmed once per call.
function ZFight.fix(hits: { Hit }): (number, number)
	local done: { [Part]: boolean } = {}
	local fixed, skipped = 0, 0
	for _, hit in hits do
		if not done[hit.a.part] and not done[hit.b.part] then
			local face = if importance(hit.a.part) <= importance(hit.b.part) then hit.a else hit.b
			local part = face.part
			if not part.Anchored then
				skipped += 1
			else
				local size = part.Size
				local thickness = if face.axis == 1 then size.X elseif face.axis == 2 then size.Y else size.Z
				local cf = part.CFrame
				if thickness > 0.1 then
					local cut = if face.axis == 1
						then Vector3.new(TRIM, 0, 0)
						elseif face.axis == 2 then Vector3.new(0, TRIM, 0)
						else Vector3.new(0, 0, TRIM)
					part.Size = size - cut
					part.CFrame = cf - face.normal * (TRIM / 2)
				else
					part.CFrame = cf - face.normal * TRIM
				end
				done[part] = true
				fixed += 1
			end
		end
	end
	return fixed, skipped
end

return ZFight
