--!strict
-- PartLock: takes a "photo" of a finished area and tells you later if anything in it moved, changed, vanished or
-- appeared. Think of it as a regression test for a build.
--
--   PartLock.save("Kitchen", workspace.Map.House.Kitchen)
--   for _, result in PartLock.checkAll() do print(result.label, result.ok, result.message) end

local HttpService = game:GetService("HttpService")
local ServerStorage = game:GetService("ServerStorage")

local PartLock = {}

PartLock.FOLDER = "BuildLintLocks"
PartLock.TOLERANCE = 0.12 -- studs; larger than the 0.02 trim ZFight makes, so a fix never breaks a lock
local ROTATION_TOLERANCE = 0.02
local CHUNK = 100000 -- a StringValue holds at most 200,000 characters

-- name, position, size, look vector, up vector, colour, material
type Record = { any }
export type Snapshot = { version: number, parts: { Record } }
export type Report = { ok: boolean, changed: { string }, removed: { string }, added: { string } }
export type Result = { label: string, ok: boolean, message: string, report: Report? }

local function round(n: number): number
	return math.round(n * 1000) / 1000 + 0
end

local function record(p: BasePart): Record
	local c, s, l, u = p.Position, p.Size, p.CFrame.LookVector, p.CFrame.UpVector
	return {
		p.Name,
		round(c.X), round(c.Y), round(c.Z),
		round(s.X), round(s.Y), round(s.Z),
		round(l.X), round(l.Y), round(l.Z),
		round(u.X), round(u.Y), round(u.Z),
		p.Color:ToHex(),
		p.Material.Name,
	}
end

local function partsIn(root: Instance): { BasePart }
	local out: { BasePart } = {}
	if root:IsA("BasePart") then
		table.insert(out, root)
	end
	for _, inst in root:GetDescendants() do
		if inst:IsA("BasePart") then
			table.insert(out, inst)
		end
	end
	return out
end

local function distance(a: Record, b: Record): number
	return (Vector3.new(a[2], a[3], a[4]) - Vector3.new(b[2], b[3], b[4])).Magnitude
end

local function difference(old: Record, new: Record): string?
	for i = 2, 4 do
		if math.abs(old[i] - new[i]) > PartLock.TOLERANCE then
			return string.format("moved %.2f studs", distance(old, new))
		end
	end
	for i = 5, 7 do
		if math.abs(old[i] - new[i]) > PartLock.TOLERANCE then
			return "resized"
		end
	end
	for i = 8, 13 do
		if math.abs(old[i] - new[i]) > ROTATION_TOLERANCE then
			return "rotated"
		end
	end
	if old[14] ~= new[14] then
		return "recoloured"
	end
	if old[15] ~= new[15] then
		return "material changed"
	end
	return nil
end

function PartLock.capture(root: Instance): Snapshot
	local records = {}
	for _, p in partsIn(root) do
		table.insert(records, record(p))
	end
	return { version = 1, parts = records }
end

function PartLock.compare(root: Instance, snapshot: Snapshot): Report
	local now: { [string]: { { rec: Record, used: boolean } } } = {}
	for _, p in partsIn(root) do
		now[p.Name] = now[p.Name] or {}
		table.insert(now[p.Name], { rec = record(p), used = false })
	end

	-- Exact matches first, so one moved part can't steal the match of an untouched twin with the same name.
	-- Parts usually come back in the same order, so each search starts just after the last match. That keeps an area
	-- with thousands of same-named parts fast.
	local unmatched: { Record } = {}
	local cursor: { [string]: number } = {}
	for _, old in snapshot.parts do
		local found = false
		local list = now[old[1]] or {}
		local start = cursor[old[1]] or 0
		for step = 0, #list - 1 do
			local index = (start + step) % #list + 1
			local entry = list[index]
			if not entry.used and difference(old, entry.rec) == nil then
				entry.used = true
				cursor[old[1]] = index
				found = true
				break
			end
		end
		if not found then
			table.insert(unmatched, old)
		end
	end

	local report: Report = { ok = true, changed = {}, removed = {}, added = {} }
	for _, old in unmatched do
		local best, bestDistance = nil, math.huge
		for _, entry in now[old[1]] or {} do
			local d = distance(old, entry.rec)
			if not entry.used and d < bestDistance then
				best, bestDistance = entry, d
			end
		end
		local where = string.format("%s at (%.1f, %.1f, %.1f)", old[1], old[2], old[3], old[4])
		if best then
			best.used = true
			table.insert(report.changed, where .. " " .. (difference(old, best.rec) or "changed"))
		else
			table.insert(report.removed, where)
		end
	end
	for name, list in now do
		for _, entry in list do
			if not entry.used then
				local r = entry.rec
				table.insert(report.added, string.format("%s at (%.1f, %.1f, %.1f)", name, r[2], r[3], r[4]))
			end
		end
	end
	report.ok = #report.changed + #report.removed + #report.added == 0
	return report
end

function PartLock.summary(report: Report): string
	if report.ok then
		return "ok"
	end
	local bits = {}
	for _, group in {
		{ "changed", report.changed },
		{ "removed", report.removed },
		{ "added", report.added },
	} :: { any } do
		local list = group[2]
		if #list > 0 then
			table.insert(bits, string.format("%d %s [%s]", #list, group[1], table.concat(list, "; ", 1, math.min(3, #list))))
		end
	end
	return table.concat(bits, ", ")
end

-- Saves a lock in ServerStorage.BuildLintLocks. Saving the same label again replaces it.
-- Delete the lock's folder to unlock.
function PartLock.save(label: string, root: Instance, parent: Instance?): number
	local store = parent or ServerStorage
	local folder = store:FindFirstChild(PartLock.FOLDER)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = PartLock.FOLDER
		folder.Parent = store
	end
	local old = folder:FindFirstChild(label)
	if old then
		old:Destroy()
	end
	local snapshot = PartLock.capture(root)
	local json = HttpService:JSONEncode(snapshot)
	local lock = Instance.new("Folder")
	lock.Name = label
	local target = Instance.new("ObjectValue")
	target.Name = "Target"
	target.Value = root
	target.Parent = lock
	local index = 0
	for first = 1, #json, CHUNK do
		index += 1
		local chunk = Instance.new("StringValue")
		chunk.Name = "Data" .. index
		chunk.Value = json:sub(first, first + CHUNK - 1)
		chunk.Parent = lock
	end
	lock:SetAttribute("Chunks", index)
	lock.Parent = folder
	return #snapshot.parts
end

local function checkLock(lock: Instance): Result
	local target = lock:FindFirstChild("Target") :: ObjectValue?
	local root = target and target.Value
	if not root or not root.Parent then
		return { label = lock.Name, ok = false, message = "the locked object is gone" }
	end
	local pieces = {}
	for i = 1, (lock:GetAttribute("Chunks") :: number?) or 0 do
		local chunk = lock:FindFirstChild("Data" .. i) :: StringValue?
		table.insert(pieces, chunk and chunk.Value or "")
	end
	local ok, snapshot = pcall(function()
		return HttpService:JSONDecode(table.concat(pieces))
	end)
	if not ok or type(snapshot) ~= "table" then
		return { label = lock.Name, ok = false, message = "the saved data is damaged; lock it again" }
	end
	local report = PartLock.compare(root, snapshot)
	return { label = lock.Name, ok = report.ok, message = PartLock.summary(report), report = report }
end

function PartLock.checkAll(parent: Instance?): { Result }
	local results = {}
	local folder = (parent or ServerStorage):FindFirstChild(PartLock.FOLDER)
	if folder then
		for _, lock in folder:GetChildren() do
			table.insert(results, checkLock(lock))
		end
	end
	return results
end

return PartLock
