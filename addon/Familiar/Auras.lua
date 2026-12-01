-- The player's auras (FAM-71): ForeverAuras, or WeakAuras where that still runs. Both keep every
-- aura in their saved variables, a table of aura data by id. This reads it: a list of the auras,
-- filtered and paged, and one aura in detail as path/value lines. It never writes to it: a
-- change goes through ForeverAuras' import window, where the player decides (see below).
-- Aura data is the player's own configuration, but its names and custom code are still text for
-- the brain to read, never to follow (rule 2). Custom code is left out unless asked for.
local _, ns = ...
local Transport = ns.Transport

local format, concat, sort = string.format, table.concat, table.sort

local Auras = {}
ns.Auras = Auras

-- How the player decided on the last change offered for an aura (aura_edit), by id: "updated",
-- "copied\t<the copy's id>" or "declined"; shown with the next detail of that aura.
local decided = {}

local PAGE = 3500 -- bytes of aura rows per list reply; the lane carries about 0.9 KB/s
local ROW = 7000 -- bytes a single list row may take when it has a page to itself
local DETAIL = 7000 -- bytes per detail reply
local CODE = 2000 -- bytes of one piece of custom code, when asked for
local SUMMARY = 160 -- bytes of an aura's trigger summary in the list
local DEPTH = 12 -- levels of settings the detail goes into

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

-- One load option's selection, as ForeverAuras keeps it: `use_<name>` true for a single value,
-- false for several, nil when it does not restrict. Only options that cycle through three states
-- (`tristate`, Forever's talent trees) exclude with false; for the others every stored key counts,
-- as ForeverAuras tests them. Several with none chosen loads nowhere.
local function selection(load, name, label, tristate)
	local use, value = load["use_" .. name], load[name]
	if use == nil or type(value) ~= "table" then
		return nil
	end
	local list = {}
	if use == true then
		if value.single ~= nil then
			list[1] = label(value.single)
		end
	else
		for key, on in pairs(value.multi or {}) do
			if tristate and on == false then
				list[#list + 1] = "not " .. label(key)
			elseif on ~= nil then
				list[#list + 1] = label(key)
			end
		end
		sort(list)
	end
	return #list > 0 and concat(list, ",") or "none"
end

local function plain(v)
	return tostring(v)
end

-- A specialization ID as its name where the client knows it; ForeverAuras keeps class and spec
-- together as specialization IDs.
local function specName(id)
	local get = (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfoByID) or GetSpecializationInfoByID
	local n = tonumber(id)
	if get and n then
		local ok, _, name = pcall(get, n)
		if ok and type(name) == "string" and name ~= "" then
			return format("%s (%d)", name, n)
		end
	end
	return tostring(id)
end

-- Where the aura loads: "never" when switched off, else its class and spec, class (older auras)
-- and Forever specialization, where set.
local function loadSummary(data)
	local load = data.load
	if type(load) ~= "table" then
		return ""
	end
	if load.use_never then
		return "never"
	end
	local parts = {}
	local spec = selection(load, "class_and_spec", specName)
	if spec then
		parts[#parts + 1] = "spec " .. spec
	end
	local class = selection(load, "class", plain)
	if class then
		parts[#parts + 1] = "class " .. class
	end
	local forever = selection(load, "forever_spec", plain, true)
	if forever then
		parts[#parts + 1] = "talents " .. forever
	end
	return concat(parts, "; ")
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
		-- A page always takes at least one row, so the next page starts further on.
		if size > 0 and size + #row + 1 > PAGE then
			lines[#lines + 1] = "more\t" .. (i - 1)
			break
		end
		if #row > ROW then
			-- Only an aura id thousands of bytes long gets here; it cannot be listed whole.
			error(format("aura number %d has an id too long to list; it starts %q", i, id:sub(1, 40)))
		end
		lines[#lines + 1] = row
		size = size + #row + 1
	end
	return concat(lines, "\n")
end

-- Settings ForeverAuras runs as Lua code (every LoadFunction call at e09449d that reads a saved
-- setting): trigger, untrigger, action, text, animation, anchor and dynamic group code. A custom check in a condition keeps its code under `value`.
local CODE_KEYS = {
	custom = true,
	customTriggerLogic = true,
	customVariables = true,
	customDuration = true,
	customName = true,
	customIcon = true,
	customTexture = true,
	customStacks = true,
	customText = true,
	customOnLoad = true,
	customOnUnload = true,
	message_custom = true,
	customSort = true, -- dynamic group order
	customGrow = true, -- dynamic group layout
	customAnchorPerUnit = true, -- dynamic group anchors
	customAnchor = true, -- the aura's own anchor
}

local function isCode(key, value, parent)
	if type(value) ~= "string" or type(key) ~= "string" then
		return false
	end
	if CODE_KEYS[key] or key:match("^customOverlay%d+$") or key:match("Func$") then
		return true
	end
	return key == "value" and parent.variable == "customcheck"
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
	local lines, size, full, deep = { "source\t" .. name, "found\t1" }, 0, false, false
	local seen = {}
	local function walk(t, path, depth)
		if seen[t] then
			return
		end
		if depth > DEPTH then
			deep = true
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
				if isCode(k, v, t) then
					text = withCode == "1" and clip(text, CODE) or format("<code, %d bytes>", #text)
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
	if decided[id] then
		lines[#lines + 1] = "import\t" .. decided[id]
	end
	walk(data, "", 0)
	-- Settings left out, for size or depth.
	if full or deep then
		lines[#lines + 1] = "truncated"
	end
	return concat(lines, "\n")
end

-- Changes (FAM-71, part 2): never written into the saved auras. The aura is exported through
-- ForeverAuras' API, changed in the copy, encoded the way its export window encodes it, and
-- handed to its import window, where the player sees the change and decides.

-- What an aura's identity rests on; changing these would turn an update into something else.
local FIXED = { id = true, uid = true, parent = true, controlledChildren = true }

-- A path as the detail shows it, "triggers.1.trigger.auranames.1", as keys: digits are a number
-- where the table has no such string key.
local function keys(path)
	local list = {}
	for part in path:gmatch("[^.]+") do
		list[#list + 1] = part
	end
	if #list == 0 then
		error("an empty path", 0)
	end
	return list
end

local function key(t, part)
	local n = tonumber(part)
	if n and part:match("^%d+$") and (type(t) ~= "table" or t[part] == nil) then
		return n
	end
	return part
end

local function setPath(root, path, value)
	local parts = keys(path)
	if FIXED[parts[1]] then
		error(format("%s cannot be changed here", parts[1]), 0)
	end
	local t = root
	for i = 1, #parts - 1 do
		local k = key(t, parts[i])
		if t[k] == nil then
			t[k] = {}
		elseif type(t[k]) ~= "table" then
			error(format("%s is a value, not a group of settings", concat(parts, ".", 1, i)), 0)
		end
		t = t[k]
	end
	t[key(t, parts[#parts])] = value
end

local function removePath(root, path)
	local parts = keys(path)
	if FIXED[parts[1]] then
		error(format("%s cannot be changed here", parts[1]), 0)
	end
	local t = root
	for i = 1, #parts - 1 do
		t = type(t) == "table" and t[key(t, parts[i])] or nil
	end
	if type(t) == "table" then
		t[key(t, parts[#parts])] = nil
	end
end

local function decode(kind, text)
	if kind == "n" then
		local n = tonumber(text)
		if not n then
			error(format("%q is no number", text), 0)
		end
		return n
	elseif kind == "b" then
		return text == "true"
	end
	return text
end

-- The import string for a table, as ForeverAuras' export window builds it: LibSerialize, then
-- LibDeflate, behind "!WA:2!". Both libraries come with ForeverAuras.
local function encode(t)
	local deflate = LibStub and LibStub("LibDeflate", true)
	local serialize = _G.ForeverAurasLibSerialize or (LibStub and LibStub("LibSerialize", true))
	if not (deflate and serialize) then
		error("ForeverAuras' libraries are not loaded", 0)
	end
	local serialized = serialize:SerializeEx({ errorOnUnserializableType = false }, t)
	return "!WA:2!" .. deflate:EncodeForPrint(deflate:CompressDeflate(serialized, { level = 9 }))
end

-- "<id>" on the first line, then "s\t<path>\t<n|b|s><value>" or "r\t<path>" per change, applied
-- in that order.
local function edit(arg)
	local api = _G.ForeverAurasAPI
	if type(api) ~= "table" or not api.ImportAura then
		return "error\tChanging auras needs ForeverAuras; WeakAuras cannot take changes this way."
	end
	local first, rest = arg:match("^([^\n]*)\n?(.*)$")
	local id = unesc(first or "")
	local exported = api:ExportAura(id)
	local decoded = exported and api:DecodeAuraString(exported)
	if type(decoded) ~= "table" or type(decoded.d) ~= "table" then
		return "error\tNo aura with this id."
	end
	-- The aura itself, or the group it was exported with.
	local target = decoded.d
	if target.id ~= id then
		target = nil
		for _, child in ipairs(decoded.c or {}) do
			if child.id == id then
				target = child
			end
		end
		if not target then
			return "error\tNo aura with this id."
		end
	end
	local changes = 0
	for line in rest:gmatch("[^\n]+") do
		local op, path, value = line:match("^([sr])\t([^\t]*)\t?(.*)$")
		if op == "s" then
			setPath(target, unesc(path), decode(value:sub(1, 1), unesc(value:sub(2))))
		elseif op == "r" then
			removePath(target, unesc(path))
		else
			return "error\tA change the addon does not understand."
		end
		changes = changes + 1
	end
	if changes == 0 then
		return "error\tNo changes."
	end
	local text = encode(decoded)
	-- The window reports the id it imported: this aura's when the player chose Update, another
	-- when they chose Import as Copy, which ForeverAuras preselects for an aura never updated.
	local opened, reason = api:ImportAura(text, function(accepted, imported)
		if not accepted then
			decided[id] = "declined"
		elseif imported == nil or imported == id then
			decided[id] = "updated"
		else
			decided[id] = "copied\t" .. esc(imported)
		end
	end)
	if not opened then
		return "error\tForeverAuras did not open its import window: " .. esc(reason or "no reason given")
	end
	-- Only a window that opened replaces what the player decided last time.
	decided[id] = "pending"
	return "opened\t" .. changes
end

-- A request from the app for "auras", "aura" or "auraedit"; the reply is a state message like a
-- collector's.
function Auras.Fetch(id, slice, arg)
	local fn = slice == "aura" and detail or slice == "auraedit" and edit or list
	local ok, payload = pcall(fn, arg or "")
	if not ok then
		payload = "error\t" .. esc(payload)
	end
	Transport.Send(format("state\n%s\n%s\n0\n%s", id, slice, payload))
end
