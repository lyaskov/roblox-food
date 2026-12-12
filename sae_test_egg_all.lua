-- Run on the Roblox client. This diagnostic makes no external HTTP requests.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PREFIX = "[EggCollectorCheck] "

-- Copy of toJsonSafe from test/collector.lua.
local function toJsonSafe(value, depth, seen, fieldRecords)
	depth = depth or 0
	seen = seen or {}

	if depth > 8 then
		return "..."
	end

	local valueType = typeof(value)
	if value == nil or valueType == "string" or valueType == "number" or valueType == "boolean" then
		return value
	elseif valueType == "Vector3" then
		return { type = "Vector3", x = value.X, y = value.Y, z = value.Z }
	elseif valueType == "CFrame" then
		local position = value.Position
		return { type = "CFrame", x = position.X, y = position.Y, z = position.Z }
	elseif valueType == "Color3" then
		return { type = "Color3", r = value.R, g = value.G, b = value.B }
	elseif valueType == "Instance" then
		return {
			type = "Instance",
			class = value.ClassName,
			name = value.Name,
			path = value:GetFullName(),
		}
	end

	if type(value) ~= "table" then
		return tostring(value)
	end

	if seen[value] then
		return "<cycle>"
	end

	seen[value] = true
	local result = {}
	local count = 0

	for key, nestedValue in pairs(value) do
		local keyString = tostring(key)
		if keyString ~= "BoundsSize"
			and keyString ~= "BoundsCFrame"
			and keyString ~= "BottomCFrame"
		then
			count += 1
			local isFieldRecords = depth == 0 and keyString == "Records"
			result[keyString] = toJsonSafe(nestedValue, depth + 1, seen, isFieldRecords)
			if not fieldRecords and count >= 200 then
				result.__truncated = true
				break
			end
		end
	end

	seen[value] = nil
	return result
end

local function indexRecords(records)
	local byUid = {}
	local countsByArea = {}
	local total = 0

	for _, record in pairs(records) do
		assert(type(record) == "table", "Records contains an invalid entry or truncation marker")
		assert(type(record.Uid) == "string", "Egg has no Uid")
		assert(type(record.AreaId) == "string", "Egg has no AreaId")
		assert(type(record.AssetCategory) == "string", "Egg has no AssetCategory")
		assert(byUid[record.Uid] == nil, "Duplicate Uid: " .. record.Uid)
		byUid[record.Uid] = record
		countsByArea[record.AreaId] = (countsByArea[record.AreaId] or 0) + 1
		total += 1
	end

	return byUid, countsByArea, total
end

local function checkSnapshot(label, snapshot, areaDirectory)
	local original, before, inputCount = indexRecords(snapshot.Records)
	local body = HttpService:JSONEncode({
		label = "FieldRefreshed",
		snapshot = toJsonSafe(snapshot),
		sent_at_unix = os.time(),
		collector_event_id = HttpService:GenerateGUID(false),
	})
	local decoded = HttpService:JSONDecode(body)
	local sent, after, outputCount = indexRecords(decoded.snapshot.Records)

	for uid, record in pairs(original) do
		local encoded = sent[uid]
		assert(encoded, "Missing Uid in JSON: " .. uid)
		assert(encoded.AreaId == record.AreaId, "AreaId changed for Uid: " .. uid)
		assert(encoded.AssetCategory == record.AssetCategory, "AssetCategory changed for Uid: " .. uid)
		assert(encoded.State == record.State, "State changed for Uid: " .. uid)
	end
	assert(inputCount == outputCount, "JSON record count differs")

	print(string.format("%s%s input=%d json=%d bytes=%d", PREFIX, label, inputCount, outputCount, #body))
	if areaDirectory then
		local areaNames = {}
		for area in pairs(areaDirectory) do
			areaNames[area] = true
		end
		for area in pairs(before) do
			areaNames[area] = true
		end
		local sorted = {}
		for area in pairs(areaNames) do
			table.insert(sorted, area)
		end
		table.sort(sorted)
		for _, area in ipairs(sorted) do
			print(string.format("%s%s input=%d json=%d", PREFIX, area, before[area] or 0, after[area] or 0))
		end
	end

	if inputCount < 10 then
		warn(PREFIX .. label .. " INCONCLUSIVE: collector skips snapshots with fewer than 10 records")
		return
	end
	print(PREFIX .. label .. " PASS: all egg records survived JSON encoding")
end

local function run(label, callback)
	local ok, err = pcall(callback)
	if not ok then
		warn(PREFIX .. label .. " FAIL: " .. tostring(err))
	end
end

run("SYNTHETIC", function()
	local winterAreas = { "Nutcracker Kingdom", "Candycane Forest", "Christmas Village", "Krampus Castle" }
	local records = {}
	for index = 1, 240 do
		records[index] = {
			Uid = "synthetic-" .. tostring(index),
			AreaId = winterAreas[(index - 1) % #winterAreas + 1],
			AssetCategory = "Test Egg",
			State = "Slot",
		}
	end
	checkSnapshot("SYNTHETIC", { Records = records, ServerTime = os.time() })
end)

run("LIVE", function()
	local EggState = require(ReplicatedStorage.Client.EggState)
	local Areas = require(ReplicatedStorage.Data.Areas)
	checkSnapshot("LIVE", EggState.SyncFieldEggs(), Areas.Directory)
end)
