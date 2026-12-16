-- Studio tests. Run with ZFight, PartLock and Audit already required, for example from the command bar:
--   require(path.to.studio_test)(require(path.to.ZFight), require(path.to.PartLock), require(path.to.Audit))
-- Everything is built in a WorldModel that is never parented to the game, so your place is not touched. The engine
-- doesn't answer overlap queries for a detached WorldModel, so GetPartBoundsInBox is replaced by fakeWorld here.
return function(ZFight: any, PartLock: any, Audit: any): string
	local passed = 0
	local function expect(label, got, want)
		if got ~= want then
			error(string.format("%s: expected %s, got %s", label, tostring(want), tostring(got)), 2)
		end
		passed += 1
	end

	local RED, BLUE = Color3.new(1, 0, 0), Color3.new(0, 0, 1)
	local function newWorld()
		return Instance.new("WorldModel")
	end
	local function part(parent, name, cf, size, color)
		local p = Instance.new("Part")
		p.Name, p.Anchored, p.Size, p.CFrame, p.Color = name, true, size, cf, color
		p.Parent = parent
		return p
	end
	local function fakeWorld(world)
		return {
			GetPartBoundsInBox = function(_, cf)
				local found = {}
				for _, p in world:GetChildren() do
					local q, half = p.CFrame:PointToObjectSpace(cf.Position), p.Size / 2
					if math.abs(q.X) <= half.X and math.abs(q.Y) <= half.Y and math.abs(q.Z) <= half.Z then
						table.insert(found, p)
					end
				end
				return found
			end,
		}
	end
	local function scan(world)
		return (ZFight.scan({ world }, { world = fakeWorld(world) }))
	end
	local function count(world)
		return #scan(world)
	end

	-- ZFight, flat and at an odd angle
	for _, base in { CFrame.identity, CFrame.new(40, 7, -90) * CFrame.Angles(0.4, 1.1, -0.3) } do
		local w = newWorld()
		part(w, "A", base, Vector3.new(4, 4, 4), RED)
		local b = part(w, "B", base * CFrame.new(1, 1, 0), Vector3.new(4, 2, 2), BLUE)
		expect("flush faces are found", count(w), 1)
		b.Color = RED
		expect("same look is ignored", count(w), 0)
		b.Color = BLUE
		local lid = part(w, "Lid", base * CFrame.new(0, 3, 0), Vector3.new(12, 2, 12), BLUE)
		expect("covered faces are ignored", count(w), 0)
		lid:Destroy()
		local fixed = ZFight.fix(scan(w))
		expect("fix trims one part", fixed, 1)
		expect("clean after the fix", count(w), 0)
	end
	do
		local w = newWorld()
		part(w, "A", CFrame.identity, Vector3.new(8, 1, 1), RED)
		local b = part(w, "B", CFrame.identity, Vector3.new(1, 1, 8), BLUE)
		expect("crossing parts are found", count(w), 1)
		b.CFrame = CFrame.new(4.5, 0, 0)
		expect("touching parts are clean", count(w), 0)
		b.CFrame, b.Anchored = CFrame.identity, false
		local fixed, skipped = ZFight.fix(scan(w))
		expect("only the less important part is considered", fixed + skipped, 1)
	end

	-- PartLock
	do
		local store, w = Instance.new("Folder"), newWorld()
		local holder = Instance.new("Folder")
		w.Parent = holder
		local a = part(w, "Brick", CFrame.new(0, 0, 0), Vector3.one, RED)
		part(w, "Brick", CFrame.new(5, 0, 0), Vector3.one, RED)
		expect("lock counts parts", PartLock.save("Test", w, store), 2)
		local function check()
			return PartLock.checkAll(store)[1]
		end
		expect("unchanged passes", check().ok, true)
		a.Position += Vector3.new(0, 0.02, 0)
		expect("a 0.02 trim passes", check().ok, true)
		a.Position += Vector3.new(0, 1, 0)
		expect("a moved part fails", #check().report.changed, 1)
		a.Position = Vector3.zero
		a.Color = BLUE
		expect("a recoloured part fails", #check().report.changed, 1)
		a.Color = RED
		local extra = part(w, "New", CFrame.new(9, 0, 0), Vector3.one, RED)
		expect("a new part fails", #check().report.added, 1)
		extra:Destroy()
		a:Destroy()
		expect("a deleted part fails", #check().report.removed, 1)
		PartLock.save("Test", w, store)
		expect("locking again replaces the old lock", #PartLock.checkAll(store), 1)
		expect("and passes", check().ok, true)
		for i = 1, 2500 do
			part(w, "Many", CFrame.new(i, 3, 0), Vector3.one, RED)
		end
		PartLock.save("Test", w, store)
		expect("big areas are split into chunks", store.BuildLintLocks.Test:GetAttribute("Chunks") > 1, true)
		expect("and still read back", check().ok, true)
		-- Using holder here keeps it alive: an unparented folder nobody refers to is garbage collected mid-test.
		holder:Destroy()
		expect("a missing area fails", check().ok, false)
	end

	-- Audit
	do
		local w = newWorld()
		part(w, "A", CFrame.identity, Vector3.one, RED)
		expect("a good part has no issues", #Audit.run({ w }), 0)
		part(w, "Copy", CFrame.identity, Vector3.one, RED)
		part(w, "Loose", CFrame.new(5, 0, 0), Vector3.one, RED).Anchored = false
		part(w, "Lost", CFrame.new(0, -9000, 0), Vector3.one, RED)
		part(w, "Speck", CFrame.new(9, 0, 0), Vector3.one * 0.06, RED)
		Instance.new("Sound").Parent = w
		local rules = {}
		for _, issue in Audit.run({ w }, { fallHeight = -500 }) do
			rules[issue.rule] = (rules[issue.rule] or 0) + 1
		end
		for rule in Audit.RULES do
			expect(rule .. " is reported once", rules[rule], 1)
		end
	end

	return passed .. " Studio checks passed"
end
