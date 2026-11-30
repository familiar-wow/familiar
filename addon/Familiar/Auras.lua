-- The player's auras (FAM-71): ForeverAuras, or WeakAuras where that still runs. Both keep every
-- aura in their saved variables, a table of aura data by id; this reads it and changes nothing.
-- A list of the auras, filtered and paged, and one aura in detail as path/value lines.
-- Aura data is the player's own configuration, but its names and custom code are still text for
-- the brain to read, never to follow (rule 2). Custom code is left out unless asked for.
local _, ns = ...
local Transport = ns.Transport

local format, concat, sort = string.format, table.concat, table.sort

local Auras = {}
ns.Auras = Auras

local PAGE = 3500 -- bytes of aura rows per list reply; the lane carries about 0.9 KB/s
local DETAIL = 7000 -- bytes per detail reply
local CODE = 2000 -- characters of one piece of custom code, when asked for
local SUMMARY = 160 -- characters of an aura's trigger summary in the list

-- The addon whose auras these are, and its saved table of auras by id.
local function source()
	local fa = _G.ForeverAurasSaved
	if type(fa) == "table" and type(fa.displays) == "table" then
		return "ForeverAuras", fa.displays
	end
	local wa = _G.WeakAurasSaved
	if type(wa) == "table" and type(wa.displays) == "table" then
		return "WeakAuras", wa.displays
	end
end

-- One field: tabs, line breaks and backslashes escaped, so a value never breaks a line.
local function esc(v)
	return (tostring(v):gsub("\\", "\\\\"):gsub("\t", "\\t"):gsub("\r", "\\r"):gsub("\n", "\\n"))
end

local UNESC = { t = "\t", n = "\n", r = "\r", ["\\"] = "\\" }
-- A field the app sent, escaped the same way.
local function unesc(s)
	return (s:gsub("\\(.)", function(c)
		return UNESC[c] or c
	end))
end

local function clip(s, n)
	if #s <= n then
		return s
	end
	-- Not inside a UTF-8 sequence.
	local cut = n
	while cut > 0 and s:byte(cut + 1) and s:byte(cut + 1) >= 0x80 and s:byte(cut + 1) < 0xC0 do
		cut = cut - 1
	end
	return s:sub(1, cut) .. "…"
end

-- Names and IDs a trigger watches, in the order the options show them.
local NAME_KEYS = { "auranames", "auraspellids", "spellName", "realSpellName", "itemName", "spellIds", "names" }

local function triggerSummary(data)
	local parts = {}
	if type(data.triggers) ~= "table" then
		return ""
	end
	for i = 1, #data.triggers do
		local t = data.triggers[i] and data.triggers[i].trigger
		if type(t) == "table" then
			local bits = { tostring(t.type or "?") }
			if t.event then
				bits[#bits + 1] = tostring(t.event)
			end
			if t.unit then
				bits[#bits + 1] = tostring(t.unit)
			end
			for _, key in ipairs(NAME_KEYS) do
				local v = t[key]
				if type(v) == "table" then
					for _, name in ipairs(v) do
						bits[#bits + 1] = tostring(name)
					end
				elseif v ~= nil and v ~= "" then
					bits[#bits + 1] = tostring(v)
				end
			end
			parts[#parts + 1] = concat(bits, " ")
		end
	end
	return clip(concat(parts, "; "), SUMMARY)
end

-- Where the aura loads: "never" when switched off, else its classes, if any are set.
local function loadSummary(data)
	local load = data.load
	if type(load) ~= "table" then
		return ""
	end
	if load.use_never then
		return "never"
	end
	local class = load.class
	if load.use_class and type(class) == "table" then
		if class.single then
			return tostring(class.single)
		end
		local list = {}
		for name, on in pairs(class.multi or {}) do
			if on then
				list[#list + 1] = tostring(name)
			end
		end
		sort(list)
		return concat(list, ",")
	end
	return ""
end

local function children(data)
	return type(data.controlledChildren) == "table" and data.controlledChildren or nil
end

-- The ids the list shows: those inside `parent`, in its order; or those matching `search`; or the
-- ones at the top, with no group around them.
local function pick(displays, parent, search)
	local ids = {}
	if parent ~= "" then
		local group = displays[parent]
		for _, id in ipairs(group and children(group) or {}) do
			if displays[id] then
				ids[#ids + 1] = id
			end
		end
		return ids
	end
	local needle = search ~= "" and search:lower() or nil
	for id, data in pairs(displays) do
		if type(id) == "string" and type(data) == "table" then
			if needle then
				if id:lower():find(needle, 1, true) then
					ids[#ids + 1] = id
				end
			elseif data.parent == nil then
				ids[#ids + 1] = id
			end
		end
	end
	sort(ids, function(a, b)
		return a:lower() < b:lower()
	end)
	return ids
end

-- "<offset>\t<parent>\t<search>"
local function list(arg)
	local name, displays = source()
	if not name then
		return "source\tnone"
	end
	local offset, parent, search = arg:match("^(%d*)\t?([^\t]*)\t?(.*)$")
	offset = tonumber(offset) or 0
	parent, search = unesc(parent or ""), unesc(search or "")
	local ids = pick(displays, parent, search)
	local lines = { "source\t" .. name, "total\t" .. #ids }
	local size = 0
	for i = offset + 1, #ids do
		local id = ids[i]
		local data = displays[id]
		local kids = children(data)
		local row = concat({
			"a",
			esc(id),
			esc(data.parent or ""),
			esc(data.regionType or ""),
			tostring(kids and #kids or 0),
			esc(loadSummary(data)),
			esc(triggerSummary(data)),
		}, "\t")
		if size + #row + 1 > PAGE then
			lines[#lines + 1] = "more\t" .. (i - 1)
			break
		end
		lines[#lines + 1] = row
		size = size + #row + 1
	end
	return concat(lines, "\n")
end

-- Custom code: a function in text, under keys such as custom, customText or a ...Func.
local function isCode(key, value)
	if type(value) ~= "string" then
		return false
	end
	local k = type(key) == "string" and key:lower() or ""
	return k:find("custom", 1, true) ~= nil or k:find("func", 1, true) ~= nil or value:match("^%s*function%s*%(") ~= nil
end

local function sortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		local kind = type(k)
		if kind == "number" or kind == "string" then
			keys[#keys + 1] = k
		end
	end
	sort(keys, function(a, b)
		local ta, tb = type(a), type(b)
		if ta ~= tb then
			return ta == "number"
		end
		return a < b
	end)
	return keys
end

-- "<1 or 0 for custom code>\t<id>"
local function detail(arg)
	local name, displays = source()
	if not name then
		return "source\tnone"
	end
	local withCode, id = arg:match("^([01])	(.*)$")
	id = id and unesc(id)
	local data = id and displays[id]
	if type(data) ~= "table" then
		return "source\t" .. name .. "\nfound\t0"
	end
	local lines, size, full = { "source\t" .. name, "found\t1" }, 0, false
	local seen = {}
	local function walk(t, path, depth)
		if seen[t] or depth > 12 then
			return
		end
		seen[t] = true
		for _, k in ipairs(sortedKeys(t)) do
			if full then
				return
			end
			local v = t[k]
			local p = path == "" and tostring(k) or (path .. "." .. tostring(k))
			local kind = type(v)
			if kind == "table" then
				walk(v, p, depth + 1)
			elseif kind == "string" or kind == "number" or kind == "boolean" then
				local text = tostring(v)
				if isCode(k, v) then
					text = withCode == "1" and clip(text, CODE) or format("<code, %d characters>", #text)
				end
				local row = "p\t" .. esc(p) .. "\t" .. esc(text)
				if size + #row + 1 > DETAIL then
					full = true
					return
				end
				lines[#lines + 1] = row
				size = size + #row + 1
			end
		end
	end
	walk(data, "", 0)
	if full then
		lines[#lines + 1] = "truncated"
	end
	return concat(lines, "\n")
end

-- A request from the app for "auras" or "aura"; the reply is a state message like a collector's.
function Auras.Fetch(id, slice, arg)
	local ok, payload = pcall(slice == "aura" and detail or list, arg or "")
	if not ok then
		payload = "error\t" .. esc(payload)
	end
	Transport.Send(format("state\n%s\n%s\n0\n%s", id, slice, payload))
end
