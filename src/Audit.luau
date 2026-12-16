--!strict
-- Audit: quick checks for common building mistakes. It only reports; it never changes anything.
--
--   for _, issue in Audit.run({ workspace.Map }) do print(issue.rule, issue.instance:GetFullName(), issue.message) end

local CollectionService = game:GetService("CollectionService")

local Audit = {}

export type Issue = { rule: string, instance: Instance, message: string }
export type Options = {
	ignoreTag: string?,
	fallHeight: number?, -- default: workspace.FallenPartsDestroyHeight
	rules: { [string]: boolean }?, -- set a rule to false to turn it off
}

Audit.RULES = {
	DuplicatePart = "two identical parts in exactly the same place",
	LoosePart = "unanchored with nothing holding it, so it will fall when the game starts",
	BelowWorld = "below the height where Roblox deletes parts",
	EmptySound = "a Sound with no SoundId",
	SpeckPart = "smaller than 0.1 studs on every side, usually a leftover",
}

local function duplicateKey(p: BasePart): string
	local function r(n: number): number
		return math.round(n * 100) + 0
	end
	local c, s, l, u = p.Position, p.Size, p.CFrame.LookVector, p.CFrame.UpVector
	local mesh = if p:IsA("MeshPart") then p.MeshId else ""
	local shape = if p:IsA("Part") then p.Shape.Name else ""
	return table.concat({
		p.ClassName, mesh, shape,
		r(c.X), r(c.Y), r(c.Z), r(s.X), r(s.Y), r(s.Z),
		r(l.X), r(l.Y), r(l.Z), r(u.X), r(u.Y), r(u.Z),
		p.Color:ToHex(), p.Material.Name, r(p.Transparency),
	}, "|")
end

-- Attachments cover constraints; GetJoints covers welds and motors.
local function isHeld(p: BasePart): boolean
	if #p:GetJoints() > 0 then
		return true
	end
	for _, child in p:GetChildren() do
		if child:IsA("Attachment") and #child:GetConstraints() > 0 then
			return true
		end
	end
	return false
end

function Audit.run(roots: { Instance }, options: Options?): { Issue }
	local opts: Options = options or {}
	local ignoreTag = opts.ignoreTag or "BuildLintIgnore"
	local fallHeight = opts.fallHeight or workspace.FallenPartsDestroyHeight
	local rules = opts.rules or {}
	local issues: { Issue } = {}
	local function report(rule: string, inst: Instance)
		if rules[rule] ~= false then
			table.insert(issues, { rule = rule, instance = inst, message = Audit.RULES[rule] })
		end
	end

	local firstAt: { [string]: BasePart } = {}
	local visited: { [Instance]: boolean } = {}
	local count = 0
	local function check(inst: Instance)
		if visited[inst] or CollectionService:HasTag(inst, ignoreTag) then
			return
		end
		visited[inst] = true
		count += 1
		if count % 5000 == 0 then
			task.wait()
		end
		if inst:IsA("Sound") then
			if inst.SoundId == "" then
				report("EmptySound", inst)
			end
		elseif inst:IsA("BasePart") and not inst:IsA("Terrain") then
			local key = duplicateKey(inst)
			if firstAt[key] then
				report("DuplicatePart", inst)
			else
				firstAt[key] = inst
			end
			if not inst.Anchored and not isHeld(inst) then
				report("LoosePart", inst)
			end
			if inst.Position.Y < fallHeight then
				report("BelowWorld", inst)
			end
			if math.max(inst.Size.X, inst.Size.Y, inst.Size.Z) < 0.1 then
				report("SpeckPart", inst)
			end
		end
	end
	for _, root in roots do
		check(root)
		for _, inst in root:GetDescendants() do
			check(inst)
		end
	end
	return issues
end

return Audit
