-- Build Lint: Studio plugin. Every button works on your selection, or on the whole Workspace if nothing is selected.
-- Results go to the Output window and the problem parts are selected for you.
if not game:GetService("RunService"):IsEdit() then
	return
end

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local Selection = game:GetService("Selection")

local ZFight = require(script.ZFight)
local PartLock = require(script.PartLock)
local Audit = require(script.Audit)

local MAX_LINES = 25
local ICONS = "rbxasset://textures/"
local toolbar = plugin:CreateToolbar("Build Lint")
local busy = false

local function say(text)
	print("[Build Lint] " .. text)
end

-- Showing results changes the selection. If it is still our own results when the next button is clicked, the new
-- check covers the same area as the last one, not just the handful of parts that were wrong.
local lastRoots, lastResults = nil, nil

local function sameItems(a, b)
	if #a ~= #b then
		return false
	end
	local inA = {}
	for _, item in a do
		inA[item] = true
	end
	for _, item in b do
		if not inA[item] then
			return false
		end
	end
	return true
end

local function roots()
	local selected = Selection:Get()
	if lastRoots and sameItems(selected, lastResults) then
		return lastRoots
	end
	return if #selected > 0 then selected else { workspace }
end

local function showResults(area, results)
	if #results > 0 then
		Selection:Set(results)
		lastRoots, lastResults = area, Selection:Get()
	end
end

-- Runs fn as one undo step.
local function recorded(name, fn)
	local id = ChangeHistoryService:TryBeginRecording(name)
	if not id then
		warn("[Build Lint] Studio is busy with another edit. Try again in a moment.")
		return
	end
	local ok, err = pcall(fn)
	ChangeHistoryService:FinishRecording(
		id,
		if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel
	)
	if not ok then
		error(err, 0)
	end
end

local function button(name, tooltip, icon, fn)
	local b = toolbar:CreateButton(name, tooltip, ICONS .. icon)
	b.ClickableWhenViewportHidden = true
	b.Click:Connect(function()
		b:SetActive(false)
		if busy then
			return
		end
		busy = true
		local ok, err = pcall(fn)
		busy = false
		if not ok then
			warn("[Build Lint] " .. name .. " failed: " .. tostring(err))
		end
	end)
end

local function showHits(area, hits, scanned)
	local parts = {}
	for i, hit in hits do
		table.insert(parts, hit.a.part)
		table.insert(parts, hit.b.part)
		if i <= MAX_LINES then
			say(hit.a.part:GetFullName() .. "  <->  " .. hit.b.part:GetFullName())
		end
	end
	if #hits > MAX_LINES then
		say("... and " .. #hits - MAX_LINES .. " more")
	end
	say(string.format("%d flickering pair(s) in %d parts checked", #hits, scanned))
	showResults(area, parts)
end

button("Find flicker", "Find overlapping faces that flicker (z-fighting)", "StudioSharedUI/search.png", function()
	local area = roots()
	showHits(area, ZFight.scan(area))
end)

button("Fix flicker", "Pull flickering faces 0.02 studs apart (Ctrl+Z to undo)", "ui/LegacyRbxGui/popup_greenCheckCircle.png", function()
	local hits = ZFight.scan(roots())
	if #hits == 0 then
		say("no flicker found")
		return
	end
	recorded("Build Lint: fix flicker", function()
		local fixed, skipped = ZFight.fix(hits)
		say(string.format("trimmed %d part(s), skipped %d unanchored. Run Find flicker again to confirm.", fixed, skipped))
	end)
end)

button("Audit", "Find duplicate, loose, lost and leftover parts", "StudioSharedUI/statusWarning.png", function()
	local area = roots()
	local issues = Audit.run(area)
	local counts, selected = {}, {}
	for i, issue in issues do
		counts[issue.rule] = (counts[issue.rule] or 0) + 1
		table.insert(selected, issue.instance)
		if i <= MAX_LINES then
			say(issue.rule .. ": " .. issue.instance:GetFullName() .. " - " .. issue.message)
		end
	end
	for rule, n in counts do
		say(rule .. ": " .. n)
	end
	say(#issues .. " issue(s)")
	showResults(area, selected)
end)

button("Lock area", "Remember how the selected area looks, to check later", "ui/mouseLock_on.png", function()
	local selected = Selection:Get()
	if #selected ~= 1 then
		warn("[Build Lint] Select exactly one Model, Folder or part to lock.")
		return
	end
	recorded("Build Lint: lock area", function()
		local n = PartLock.save(selected[1]:GetFullName(), selected[1])
		say("locked " .. selected[1]:GetFullName() .. " (" .. n .. " parts)")
	end)
end)

button("Check locks", "See if any locked area has changed", "ui/mouseLock_off.png", function()
	local results = PartLock.checkAll()
	local failed = 0
	for _, result in results do
		if not result.ok then
			failed += 1
			warn("[Build Lint] CHANGED " .. result.label .. ": " .. result.message)
		end
	end
	say(string.format("%d lock(s) checked, %d changed", #results, failed))
end)
