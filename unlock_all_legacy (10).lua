-- Unlock All (legacy menu version, PlaceId 96537472072550) - everything in one script. Client-side only.
--
-- 1. Unlock:  marks items as owned on LocalPlayer.<Category> so the inventory menus list them.
--             Skins, Emotes, CarryAnimations and Cosmetics store the item NAME as the value (the Character
--             Inventory screen reads values as item names); Lights, Usables and Utilities store a number.
-- 2. Equip:   hooks __namecall for Events.UI.Equip:InvokeServer. Requests for items this script unlocked are applied
--             to your local attributes and answered with true, so the game's own menus update. Items you really own
--             still go to the server untouched. Needs hookmetamethod + getnamecallmethod.
-- 3. Effects: Hermes sets Character:GetAttribute("Skin") locally (the Movement script reads it for acceleration and
--             friction). Stilts add a 1.06 NumberValue under Character.StatChanges.Speed (item text: +6% max speed).
--             Emote keys play Emote1..Emote6 through the game's own client handler on Events.Character.Emote.
--             CONFIG.debugEmotes prints a step-by-step trace of every emote attempt and writes it to workspace/unlock_all_trace.txt.
-- Only you see any of this. The server's own checks (Equip, Purchase, the movement update's RealSpeed) are unchanged,
-- so equips are never saved and speed effects may rubber-band. Not tested against the live game.

local players = game:GetService("Players")
local rs = game:GetService("ReplicatedStorage")
local uis = game:GetService("UserInputService")
local runService = game:GetService("RunService")
local lp = players.LocalPlayer

local CONFIG = {
	-- unlock
	categories = { "Skins", "Emotes", "Lights", "Usables", "Utilities", "CarryAnimations" },
	includeCosmetics = true,
	spoofLevel = nil, -- a number raises the local Level attribute so LevelRequirement locks clear
	ownedValue = 1, -- value for Lights / Usables / Utilities
	publicOnly = true, -- only unlock items with Public == true (what the shop and Character menus list)
	showNonPublic = { Emotes = true, Cosmetics = true }, -- categories where publicOnly is ignored: every item in ReplicatedStorage.Items.<Category> is unlocked
	writesPerStep = 8, -- each attribute write makes a menu clone a viewport, so pause every N writes
	-- local equip
	localEquip = true,
	emoteSlots = 6,
	-- effects
	skinEffects = true,
	emoteKeys = {
		Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C,
		Enum.KeyCode.V, Enum.KeyCode.B, Enum.KeyCode.N,
	},
	includeRealEmotes = false, -- also play emotes you really own through the key binds
	stopEmoteOnCrouch = true, -- crouching or sliding ends an unlocked emote (its EmoteSpeed would otherwise keep you from moving)
	emoteFromFirstPerson = true, -- starting an emote in first person switches to third person through the game's own event, and back after
	stopEmoteOnMove = false, -- off: real emotes with a SpeedMult above 0 (e.g. Stride, 0.3) keep playing while you walk
	moveDetection = "keys", -- "keys" = stop while W/A/S/D is held, "velocity" = old HumanoidRootPart speed check
	moveSpeedThreshold = 3, -- studs/s on the ground plane (velocity mode only)
	moveGraceSeconds = 0.25,
	emoteSpeed = true, -- add Character.StatChanges.Speed.EmoteSpeed = the emote's SpeedMult while an unlocked emote plays
	emoteCamera = true, -- zoom the camera out to emoteZoom and zero PlayerScripts.MouseLockOffset while emoting, like a real emote
	emoteZoom = 10,
	emoteState = true, -- set Character EmoteLength (ServerTick) and clear Crouching at the start, like a real emote
	usables = true, -- unlocked usables used from the wheel (Events.UseUsable) act locally: Cola and Speed Pad boost, the rest spawn visually
	colaDelay = 0, -- seconds before ColaBoost; the real game waited about 1.8 s (equip animation)
	colaBoost = 1.4, -- ColaBoost value, from the game's Cola module
	colaSeconds = 3.5, -- ColaBoost lifetime, from the game's Cola module
	padBoost = 1.3, -- StatChanges.Speed.SpeedPad value seen in a real use
	padLingerSeconds = 2, -- the real value lasted about 2 s per touch
	useEquippedSkins = true, -- a placed deployable uses the cosmetic you have equipped for it (real or unlocked here)
	deployableLimit = 15, -- local deployables kept at once; the oldest is removed first
	useGameRemote = true, -- the game's own emote control fires Events.Emote with a slot number; a slot holding an unlocked emote then plays locally
	emoteButtons = false, -- optional on-screen buttons for the filled slots (off: the game's own emote control is used)
	emoteKeysEnabled = false, -- optional extra key binds (CONFIG.emoteKeys), off by default
	debugEmotes = true, -- print a trace for every emote key press / PlayEmote call
}

-- skin name -> local effect; add more once their code has been read
local SKIN_EFFECTS = {
	Hermes = { characterSkin = true },
	Stilts = { speed = 1.06 },
}

local genv = (type(getgenv) == "function" and getgenv()) or _G

-- clean up any earlier run, including the separate scripts this one replaces
if genv.LegacyUnlockAll and genv.LegacyUnlockAll.Disable then pcall(genv.LegacyUnlockAll.Disable) end
if genv.LegacyLocalEffects and genv.LegacyLocalEffects.Disable then pcall(genv.LegacyLocalEffects.Disable) end
genv.LegacyLocalEquip = nil

local state = { added = {}, fake = {}, conns = {}, originalLevel = nil, enabled = false, token = 0, gui = nil }
local M = {}

local function track(conn)
	table.insert(state.conns, conn)
	return conn
end

-- emote trace: printed and also written to <executor workspace>/unlock_all_trace.txt (last 400 lines)
local traceLines = {}
local function trace(...)
	if not CONFIG.debugEmotes then return end
	local parts = table.pack(...)
	for i = 1, parts.n do parts[i] = tostring(parts[i]) end
	local line = "[Unlock All][emote] " .. table.concat(parts, " ")
	print(line)
	table.insert(traceLines, os.date("%H:%M:%S") .. " " .. line)
	if #traceLines > 400 then table.remove(traceLines, 1) end
	if type(writefile) == "function" then
		pcall(writefile, "unlock_all_trace.txt", table.concat(traceLines, "\n"))
	end
end

local usableApi = {} -- filled in below, same reason as emoteApi
local emoteApi = {} -- filled in below; lets the remote handler call the emote code defined later in the file

local function twarn(msg)
	warn(msg)
	trace("WARN", msg)
end

-- ===================== unlock =====================

local NAME_VALUED = { Skins = true, Emotes = true, CarryAnimations = true, Cosmetics = true }

local function valueFor(category, name)
	if NAME_VALUED[category] then return name end
	return CONFIG.ownedValue
end

-- true when this script (not the server) is the reason the item looks owned
function M.IsFake(category, name)
	if type(name) ~= "string" or name == "" then return false end
	local set = state.fake[category]
	return set ~= nil and set[name] == true
end

local function isPublic(mod, category)
	if not CONFIG.publicOnly then return true end
	if CONFIG.showNonPublic and CONFIG.showNonPublic[category] then return true end
	local ok, data = pcall(require, mod)
	return ok and type(data) == "table" and data.Public == true
end

local function categoryList()
	local list = table.clone(CONFIG.categories)
	if CONFIG.includeCosmetics then table.insert(list, "Cosmetics") end
	return list
end

local function applyCategory(category, token)
	local itemsFolder = rs:FindFirstChild("Items")
	local source = itemsFolder and itemsFolder:FindFirstChild(category)
	local holder = lp:FindFirstChild(category)
	if not source or not holder then
		warn(("[Unlock All] skipped %s (items folder: %s, player folder: %s)"):format(
			category, tostring(source ~= nil), tostring(holder ~= nil)))
		return 0, 0
	end

	state.added[category] = state.added[category] or {}
	state.fake[category] = state.fake[category] or {}
	local set, failed, writes = 0, 0, 0
	for _, mod in ipairs(source:GetChildren()) do
		if token ~= state.token then break end
		if mod:IsA("ModuleScript") and holder:GetAttribute(mod.Name) == nil and isPublic(mod, category) then
			local ok, err = pcall(holder.SetAttribute, holder, mod.Name, valueFor(category, mod.Name))
			if ok then
				table.insert(state.added[category], mod.Name)
				state.fake[category][mod.Name] = true
				set += 1
			else
				failed += 1
				warn("[Unlock All] SetAttribute failed for " .. category .. "." .. mod.Name .. ": " .. tostring(err))
			end
			writes += 1
			if writes % CONFIG.writesPerStep == 0 then task.wait() end
		end
	end
	return set, failed
end

local function watchCategory(category)
	local holder = lp:FindFirstChild(category)
	if not holder then return end
	track(holder.AttributeChanged:Connect(function(name)
		if holder:GetAttribute(name) ~= nil or not M.IsFake(category, name) then return end
		-- the server cleared one of ours; put it back
		task.defer(function()
			if state.enabled and holder:GetAttribute(name) == nil then
				holder:SetAttribute(name, valueFor(category, name))
			end
		end)
	end))
end

local function countButtons(category)
	local ok, n = pcall(function()
		local frame = lp.PlayerGui.Menu.Center.Menus.ItemInventory.Selection[category].Frame
		local count = 0
		for _, c in ipairs(frame:GetChildren()) do
			if c:IsA("Frame") then count += 1 end
		end
		return count
	end)
	return ok and n or -1
end

local function report()
	print("[Unlock All] category: attributes on player | buttons built in ItemInventory (-1 = not found)")
	for _, category in ipairs(categoryList()) do
		local holder = lp:FindFirstChild(category)
		local attrs = 0
		if holder then
			for _ in pairs(holder:GetAttributes()) do attrs += 1 end
		end
		print(("[Unlock All]   %s: %d | %d"):format(category, attrs, countButtons(category)))
	end
end

-- ===================== local equip =====================

local function classify(name)
	local folder = rs.Items:FindFirstChild("Cosmetics")
	local mod = folder and folder:FindFirstChild(name)
	if not mod then return { kind = "Normal" } end
	local ok, data = pcall(require, mod)
	data = ok and type(data) == "table" and data or {}
	local original = mod:FindFirstChild("Original")
	if data.Character == true then return { kind = "Character" } end
	if data.Unusual == true then return { kind = "Unusual" } end
	if original and original.Value then return { kind = "Variant", base = original.Value.Name } end
	return { kind = "Normal" }
end

local function equippedFolder()
	local cos = lp:FindFirstChild("Cosmetics")
	return cos and cos:FindFirstChild("Equipped")
end

local lastCosmetic = nil -- the inventory screen's Unequip sends no item name; this is the best guess

local function equipCosmetic(name)
	local eq = equippedFolder()
	if not eq then return false end
	local c = classify(name)
	local normals = {}
	for key, value in pairs(eq:GetAttributes()) do
		if value ~= name then
			local o = classify(tostring(value))
			if c.kind == "Variant" and o.kind == "Variant" and o.base == c.base then
				eq:SetAttribute(key, nil)
			elseif (c.kind == "Character" or c.kind == "Unusual") and o.kind == c.kind then
				eq:SetAttribute(key, nil)
			elseif c.kind == "Normal" and o.kind == "Normal" then
				table.insert(normals, key)
			end
		end
	end
	table.sort(normals)
	while c.kind == "Normal" and #normals >= 2 do
		eq:SetAttribute(table.remove(normals, 1), nil)
	end
	eq:SetAttribute(name, name)
	lastCosmetic = name
	return true
end

-- clears one named cosmetic, or every equipped cosmetic of a kind / variant base
local function unequipCosmetic(name, kindOrBase)
	local eq = equippedFolder()
	if not eq then return false end
	if name and name ~= "" and name ~= "Default" then
		eq:SetAttribute(name, nil)
		return true
	end
	for key, value in pairs(eq:GetAttributes()) do
		local o = classify(tostring(value))
		if o.kind == kindOrBase or (o.kind == "Variant" and o.base == kindOrBase) then
			eq:SetAttribute(key, nil)
		end
	end
	return true
end

local function anyFakeEquipped(match)
	local eq = equippedFolder()
	if not eq then return false end
	for _, v in pairs(eq:GetAttributes()) do
		local o = classify(tostring(v))
		if match(o) and M.IsFake("Cosmetics", tostring(v)) then return true end
	end
	return false
end

local function firstFreeEmoteSlot()
	for i = 1, CONFIG.emoteSlots do
		local v = lp:GetAttribute("Emote" .. i)
		if v == nil or v == "" then return "Emote" .. i end
	end
	return nil
end

-- Events.UI.Equip:InvokeServer(category, name, arg3, arg4). Returns handled, result.
local function handleEquip(category, name, arg3, arg4)
	if category == "Emotes" then
		trace("Equip hook: Emotes name =", tostring(name), "arg3 =", tostring(arg3), "arg4 =", tostring(arg4),
			"| ours:", tostring(M.IsFake("Emotes", name)))
	end
	if category == "Skins" then
		if M.IsFake("Skins", name) then
			lp:SetAttribute("Skin", name)
			return true, true
		elseif name == "Player" and M.IsFake("Skins", lp:GetAttribute("Skin")) then
			lp:SetAttribute("Skin", "Player")
			return true, true
		end

	elseif category == "CarryAnimations" then
		if M.IsFake("CarryAnimations", name) then
			lp:SetAttribute("CarryAnimation", name)
			return true, true
		elseif name == "" and M.IsFake("CarryAnimations", lp:GetAttribute("CarryAnimation")) then
			lp:SetAttribute("CarryAnimation", "")
			return true, true
		end

	elseif category == "Lights" then
		if M.IsFake("Lights", name) then
			lp:SetAttribute("Light", name)
			return true, true
		elseif name == "" and M.IsFake("Lights", lp:GetAttribute("Light")) then
			lp:SetAttribute("Light", rs.Items.Lights:FindFirstChild("Flashlight") and "Flashlight" or nil)
			return true, true
		end

	elseif category == "Utilities" then
		if M.IsFake("Utilities", name) then
			lp:SetAttribute("Utility", name)
			return true, true
		elseif name == "" and M.IsFake("Utilities", lp:GetAttribute("Utility")) then
			lp:SetAttribute("Utility", nil)
			return true, true
		end

	elseif category == "Emotes" then
		if M.IsFake("Emotes", name) then
			local slot = (type(arg3) == "string" and arg3:match("^Emote%d+$")) and arg3 or firstFreeEmoteSlot()
			if not slot then return true, false end
			lp:SetAttribute(slot, name)
			trace("equipped emote", name, "into", slot, "| attribute now:", tostring(lp:GetAttribute(slot)))
			return true, true
		elseif name == "" and M.IsFake("Emotes", arg3) then
			-- unequip: arg3 is the emote's name; clear every slot holding it
			for i = 1, 8 do
				if lp:GetAttribute("Emote" .. i) == arg3 then lp:SetAttribute("Emote" .. i, "") end
			end
			return true, true
		end

	elseif category == "Cosmetics" then
		if M.IsFake("Cosmetics", name) then
			return true, equipCosmetic(name)
		elseif name == "Default" and type(arg3) == "string" then
			-- slot buttons: (Default, "Cosmetic1", currentName) / (Default, "Unusual") / (Default, "Character");
			-- the Skins picker's None button: (Default, baseItemName)
			if type(arg4) == "string" and M.IsFake("Cosmetics", arg4) then
				return true, unequipCosmetic(arg4)
			elseif arg3 == "Unusual" or arg3 == "Character" then
				if anyFakeEquipped(function(o) return o.kind == arg3 end) then
					return true, unequipCosmetic(nil, arg3)
				end
			elseif not arg3:match("^Cosmetic%d$") then
				if anyFakeEquipped(function(o) return o.kind == "Variant" and o.base == arg3 end) then
					return true, unequipCosmetic(nil, arg3)
				end
			end
		elseif name == "" and lastCosmetic and M.IsFake("Cosmetics", lastCosmetic) then
			local ok = unequipCosmetic(lastCosmetic)
			lastCosmetic = nil
			return true, ok
		end
	end

	return false
end

-- Events.Emote:FireServer(...) is what the game's own emote control sends. The slot argument format is not confirmed:
-- a number 1-6, "Emote1".."Emote6" and a digit string are accepted; anything else is traced and sent on unchanged.
local function slotFromArg(a)
	local n
	if type(a) == "number" then
		n = a
	elseif type(a) == "string" then
		n = tonumber(a:match("^Emote(%d+)$") or a:match("^(%d+)$"))
	end
	if n and n % 1 == 0 and n >= 1 and n <= CONFIG.emoteSlots then return n end
	return nil
end

local function handleEmoteFire(...)
	if not CONFIG.useGameRemote then return false end
	local parts = table.pack(...)
	for i = 1, parts.n do parts[i] = typeof(parts[i]) .. ":" .. tostring(parts[i]) end
	trace("Events.Emote fired by the game with args:", parts.n == 0 and "(none)" or table.concat(parts, ", "))

	if parts.n == 0 then
		-- the game's own stop call: HUD.Center.Emote fires Events.Emote:FireServer() while Character.Emoting is true
		if emoteApi.isPlaying and emoteApi.isPlaying() then
			trace("  no arguments = the game's stop call; stopping the local emote")
			task.defer(function() emoteApi.stop("game stop call") end)
			return true, nil
		end
		trace("  no arguments and no local emote playing; sent to the server unchanged")
		return false
	end

	local slot = slotFromArg((...))
	if not slot then
		trace("  first argument is not a recognised slot; sent to the server unchanged")
		return false
	end
	local name = lp:GetAttribute("Emote" .. slot)
	if type(name) == "string" and name ~= "" and M.IsFake("Emotes", name) then
		trace("  slot", slot, "holds unlocked emote", name, "-> playing locally, not sent to the server")
		task.defer(function()
			if emoteApi.trigger then emoteApi.trigger(slot, "game remote") end
		end)
		return true, nil
	end
	trace("  slot", slot, "holds", tostring(name), "-> not one of ours; sent to the server unchanged")
	return false
end

-- Events.UseUsable:FireServer(<usable name>) is what the usable wheel sends (seen in a real capture).
local function handleUsableFire(name)
	if not CONFIG.usables then return false end
	if type(name) ~= "string" or not M.IsFake("Usables", name) then return false end
	trace("UseUsable", name, "-> ours, handled locally and not sent to the server")
	task.defer(function()
		if usableApi.use then usableApi.use(name) end
	end)
	return true, nil
end

local function handleRemote(kind, ...)
	if kind == "Equip" then return handleEquip(...) end
	if kind == "Emote" then return handleEmoteFire(...) end
	if kind == "Usable" then return handleUsableFire(...) end
	return false
end

local function installRemoteHook()
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
		twarn("[Unlock All] no hookmetamethod / getnamecallmethod: items unlock, but equipping and the game's emote control stay server-checked")
		return false
	end
	genv.LegacyUnlockEquipHandle = nil -- an older hook from this session, if any, now passes everything through
	genv.LegacyUnlockRemoteHandle = handleRemote
	if genv.LegacyUnlockRemoteHooked then return true end

	local events = rs:WaitForChild("Events")
	local equipRemote = events:WaitForChild("UI"):WaitForChild("Equip")
	local emoteRemote = events:WaitForChild("Emote", 10)
	local useRemote = events:WaitForChild("UseUsable", 10)
	if not useRemote then trace("Events.UseUsable not found; usables are not hooked") end
	if not emoteRemote then trace("Events.Emote not found; only Equip is hooked") end
	genv.LegacyUnlockRemoteHooked = true

	local old
	local function hook(self, ...)
		local kind, method
		if self == equipRemote then
			method = getnamecallmethod()
			if method == "InvokeServer" then kind = "Equip" end
		elseif emoteRemote and self == emoteRemote then
			method = getnamecallmethod()
			if method == "FireServer" then kind = "Emote" end
		elseif useRemote and self == useRemote then
			method = getnamecallmethod()
			if method == "FireServer" then kind = "Usable" end
		end
		if kind then
			local impl = genv.LegacyUnlockRemoteHandle
			if impl then
				local ok, handled, result = pcall(impl, kind, ...)
				if ok and handled then return result end
				if not ok then warn("[Unlock All] " .. kind .. " handler error: " .. tostring(handled)) end
			end
		end
		-- the handler made its own method calls, which overwrite the stored namecall method; restore it before the real call
		if method and type(setnamecallmethod) == "function" then setnamecallmethod(method) end
		return old(self, ...)
	end
	old = hookmetamethod(game, "__namecall", (type(newcclosure) == "function" and newcclosure(hook)) or hook)
	return true
end

-- put locally equipped fake items back to sensible defaults
local function revertLocalEquips()
	if M.IsFake("Skins", lp:GetAttribute("Skin")) then lp:SetAttribute("Skin", "Player") end
	if M.IsFake("CarryAnimations", lp:GetAttribute("CarryAnimation")) then lp:SetAttribute("CarryAnimation", "") end
	if M.IsFake("Lights", lp:GetAttribute("Light")) then
		lp:SetAttribute("Light", rs.Items.Lights:FindFirstChild("Flashlight") and "Flashlight" or nil)
	end
	if M.IsFake("Utilities", lp:GetAttribute("Utility")) then lp:SetAttribute("Utility", nil) end
	for i = 1, 8 do
		if M.IsFake("Emotes", lp:GetAttribute("Emote" .. i)) then lp:SetAttribute("Emote" .. i, "") end
	end
	local eq = equippedFolder()
	if eq then
		for key, value in pairs(eq:GetAttributes()) do
			if M.IsFake("Cosmetics", tostring(value)) then eq:SetAttribute(key, nil) end
		end
	end
end

-- ===================== effects =====================

local applied = { statValue = nil, skinOverride = false, savedSkin = nil }
local writingSkin = false
local playing = nil -- emote name currently playing locally
local movingFor = 0

local function clearSkinEffects(char)
	if applied.statValue then
		applied.statValue:Destroy()
		applied.statValue = nil
	end
	if applied.skinOverride then
		applied.skinOverride = false
		if char and char.Parent then
			writingSkin = true
			char:SetAttribute("Skin", applied.savedSkin)
			writingSkin = false
		end
	end
end

local function applySkinEffects()
	local char = lp.Character
	if not char then return end
	clearSkinEffects(char)

	local skin = lp:GetAttribute("Skin")
	if not M.IsFake("Skins", skin) then return end
	local fx = SKIN_EFFECTS[skin]
	if not fx then return end

	if fx.characterSkin then
		applied.savedSkin = char:GetAttribute("Skin")
		applied.skinOverride = true
		writingSkin = true
		char:SetAttribute("Skin", skin)
		writingSkin = false
	end

	if fx.speed then
		local changes = char:FindFirstChild("StatChanges") or char:WaitForChild("StatChanges", 5)
		local speed = changes and (changes:FindFirstChild("Speed") or changes:WaitForChild("Speed", 5))
		if speed then
			local value = Instance.new("NumberValue")
			value.Name = "LocalSkinSpeed"
			value.Value = fx.speed
			value.Parent = speed
			applied.statValue = value
		else
			warn("[Unlock All] Character.StatChanges.Speed not found, " .. skin .. " speed not applied")
		end
	end
end

local function watchCharacter(char)
	if not char then return end
	track(char:GetAttributeChangedSignal("Skin"):Connect(function()
		if writingSkin or not applied.skinOverride then return end
		-- the server wrote its own value; remember it and put ours back
		applied.savedSkin = char:GetAttribute("Skin")
		task.defer(function()
			local skin = lp:GetAttribute("Skin")
			if applied.skinOverride and type(skin) == "string" then
				writingSkin = true
				char:SetAttribute("Skin", skin)
				writingSkin = false
			end
		end)
	end))
	task.spawn(applySkinEffects)
end

local emoteToken = 0 -- bumped on every play and stop so late callbacks can tell they are stale
local playingConn = nil

local function listenerSource(c)
	local fn = c.Function
	if type(fn) ~= "function" then return nil end
	local ok, src = pcall(debug.info, fn, "s")
	return ok and type(src) == "string" and src or nil
end

local function findEmoteListener()
	local events = rs:FindFirstChild("Events")
	local charEvents = events and events:FindFirstChild("Character")
	local remote = charEvents and charEvents:FindFirstChild("Emote")
	if not remote or not remote:IsA("RemoteEvent") then return nil end
	local ok, list = pcall(getconnections, remote.OnClientEvent)
	if not ok or type(list) ~= "table" then return nil end
	for _, c in ipairs(list) do
		local src = listenerSource(c)
		if src and src:find("FX", 1, true) then return c, #list end
	end
	if #list == 1 then
		trace("no listener source contains FX; using the only listener, source =", tostring(listenerSource(list[1])))
		return list[1], 1
	end
	for i, c in ipairs(list) do
		trace("listener " .. i .. " source =", tostring(listenerSource(c)))
	end
	return nil, #list
end

-- The game's handler looks the character up in a table it holds as an upvalue, keyed by the Tag attribute.
-- If the Tag is missing from that table, or the rig has no TorsoRot, the handler returns without doing or saying anything.
local function getRendererEntry(listener, tag)
	local fn = listener.Function
	if type(fn) ~= "function" then return nil, "listener has no .Function" end
	if type(debug.getupvalues) ~= "function" then return nil, "debug.getupvalues not available in this executor" end
	local ok, ups = pcall(debug.getupvalues, fn)
	if not ok or type(ups) ~= "table" then return nil, "debug.getupvalues failed" end
	for _, v in pairs(ups) do
		if type(v) == "table" then
			local okIdx, entry = pcall(function() return v[tag] end)
			if okIdx and entry ~= nil then return entry end
		end
	end
	return nil, "no upvalue table of the handler holds this Tag"
end

local function entryCharacter(entry)
	if entry == nil then return nil end
	local ok, c = pcall(function() return entry.Character end)
	if ok and typeof(c) == "Instance" then return c end
	return nil
end

local function emoteModule(name)
	local folder = rs.Items:FindFirstChild("Emotes")
	return folder and folder:FindFirstChild(name)
end

local function emoteTracks(hum, name)
	local out = {}
	local mod = emoteModule(name)
	if not (hum and mod) then return out end
	for _, t in ipairs(hum:GetPlayingAnimationTracks()) do
		if t.Animation and t.Animation:IsDescendantOf(mod) then table.insert(out, t) end
	end
	return out
end

-- The handler plays the animation first and only then calls ClientFunction, reads Sound and rotates the torso.
-- A module without those would stop it halfway, so fill in harmless local defaults when they are missing.
local function prepareEmoteModule(name)
	local mod = emoteModule(name)
	if not mod then return end
	local ok, data = pcall(require, mod)
	if not ok or type(data) ~= "table" then
		trace("require of emote module failed:", tostring(data))
		return
	end
	if type(data.ClientFunction) ~= "function" then
		pcall(function() data.ClientFunction = function() end end)
		trace(name, "had no ClientFunction; set a no-op locally, now", type(data.ClientFunction))
	end
	if data.Sound == nil then
		pcall(function() data.Sound = 0 end)
		trace(name, "had no Sound; set 0 locally, now", tostring(data.Sound))
	end
end

-- calls the game's own client handler: (characterTag, emoteName), or (characterTag, nil) to stop
local function runEmoteHandler(name)
	local char = lp.Character
	local tag = char and char:GetAttribute("Tag")
	if tag == nil then
		twarn("[Unlock All] character has no Tag attribute yet")
		return false
	end
	local listener = findEmoteListener()
	if not listener then
		twarn("[Unlock All] emote client handler (PlayerScripts.FX) not found")
		return false
	end
	-- calling .Function directly runs it in this thread, so an error inside the game's handler is reported here
	local ok, err
	if type(listener.Function) == "function" then
		ok, err = pcall(listener.Function, tag, name)
	elseif type(listener.Fire) == "function" then
		ok, err = pcall(listener.Fire, listener, tag, name)
	else
		twarn("[Unlock All] emote listener has neither .Function nor :Fire")
		return false
	end
	if not ok then twarn("[Unlock All] emote handler error: " .. tostring(err)) end
	return ok, listener, tag
end

local emoteSpeedValue = nil

local function clearEmoteSpeed()
	if emoteSpeedValue then
		emoteSpeedValue:Destroy()
		emoteSpeedValue = nil
	end
end

-- Evidence: Movement treats a StatChanges.Speed child named EmoteSpeed as "emoting" (no sprint, different facing) and
-- resets it to 1 when Downed. Each emote module has a SpeedMult. That EmoteSpeed.Value equals SpeedMult is an inference.
-- Movement combines the Speed values additively: 1 + sum(value - 1) per child except Crouch, clamped to 0 .. 2.5.
local function applyEmoteSpeed(name)
	clearEmoteSpeed()
	if not CONFIG.emoteSpeed then return end
	local char = lp.Character
	local changes = char and char:FindFirstChild("StatChanges")
	local speed = changes and changes:FindFirstChild("Speed")
	if not speed then
		trace("emote speed: Character.StatChanges.Speed not found")
		return
	end
	if speed:FindFirstChild("EmoteSpeed") then
		trace("emote speed: an EmoteSpeed value already exists, left alone")
		return
	end
	local mod = emoteModule(name)
	local ok, data = pcall(require, mod)
	local mult = ok and type(data) == "table" and data.SpeedMult or nil
	if type(mult) ~= "number" then
		trace("emote speed:", name, "has no numeric SpeedMult")
		return
	end
	local v = Instance.new("NumberValue")
	v.Name = "EmoteSpeed"
	v.Value = mult
	v.Parent = speed
	emoteSpeedValue = v
	trace("emote speed: added EmoteSpeed =", mult)
end

-- Observed in a real emote (Stride, from emote_capture): within 0.1 s of the server's broadcast it set
-- Character.EmoteLength = ServerTick, Character.Emoting = true, StatChanges.Speed.EmoteSpeed = 0.3, cleared Crouching,
-- PlayerScripts.MouseLockOffset (2, 0.5, 0) -> (0, 0, 0), and tweened Player.CameraMin/MaxZoomDistance 6 -> 10 in about 0.5 s.
-- Stopping reversed all of it. Whether other emotes use the same camera values is unknown.
local emoteFx = { saved = nil, token = 0, lengthSet = false, povSwitched = false }

local function tweenZoom(toMin, toMax, dur, onDone)
	emoteFx.token += 1
	local my = emoteFx.token
	local fromMin, fromMax = lp.CameraMinZoomDistance, lp.CameraMaxZoomDistance
	task.spawn(function()
		local t0 = os.clock()
		while emoteFx.token == my do
			local a = math.min((os.clock() - t0) / dur, 1)
			local e = 1 - (1 - a) * (1 - a)
			local mn = fromMin + (toMin - fromMin) * e
			local mx = fromMax + (toMax - fromMax) * e
			if toMax >= fromMax then
				lp.CameraMaxZoomDistance = mx
				lp.CameraMinZoomDistance = mn
			else
				lp.CameraMinZoomDistance = mn
				lp.CameraMaxZoomDistance = mx
			end
			if a >= 1 then
				if onDone then onDone() end
				break
			end
			task.wait()
		end
	end)
end

local function mouseLockOffsetValue()
	local ps = lp:FindFirstChild("PlayerScripts")
	local v = ps and ps:FindFirstChild("MouseLockOffset")
	if v and v:IsA("ValueBase") then return v end
	return nil
end

-- First person: the game's WeaponController (a child of the Character) has a ThirdPerson BindableEvent whose handler runs its
-- own "TPCamera" switch with Zoom = the argument, and Character.Client.OnClientEvent is wired to the same handler, which
-- the character script itself calls with "FPCamera" to go back to first person (or to the saved preference).
local function fireThirdPerson(zoom)
	local char = lp.Character
	local controller = char and char:FindFirstChild("WeaponController")
	local event = controller and controller:FindFirstChild("ThirdPerson")
	if event and event:IsA("BindableEvent") then
		event:Fire(zoom)
		return true
	end
	return false
end

local function fireFirstPersonRestore()
	local char = lp.Character
	local remote = char and char:FindFirstChild("Client")
	if not (remote and remote:IsA("RemoteEvent") and type(getconnections) == "function") then return false end
	local ok, list = pcall(getconnections, remote.OnClientEvent)
	if not ok or type(list) ~= "table" then return false end
	local fallback
	for _, c in ipairs(list) do
		if type(c.Function) == "function" then
			fallback = fallback or c.Function
			local okSrc, src = pcall(debug.info, c.Function, "s")
			if okSrc and type(src) == "string" and src:find("WeaponController", 1, true) then
				fallback = c.Function
				break
			end
		end
	end
	if not fallback then return false end
	local ok2, err = pcall(fallback, "FPCamera")
	if not ok2 then trace("emote camera: FPCamera call failed:", tostring(err)) end
	return ok2
end

local function applyEmoteCamera()
	if not CONFIG.emoteCamera then return end
	local char = lp.Character
	if CONFIG.emoteFromFirstPerson and char and char:GetAttribute("FirstPerson") == true then
		if fireThirdPerson(CONFIG.emoteZoom) then
			emoteFx.povSwitched = true
			trace("emote camera: was in first person; fired WeaponController.ThirdPerson with zoom", CONFIG.emoteZoom)
			task.delay(0.5, function()
				local offset = mouseLockOffsetValue()
				if emoteFx.povSwitched and offset then pcall(function() offset.Value = Vector3.new() end) end
			end)
			return
		end
		trace("emote camera: WeaponController.ThirdPerson not found; using the zoom tween only")
	end
	local offset = mouseLockOffsetValue()
	if not emoteFx.saved then
		emoteFx.saved = { min = lp.CameraMinZoomDistance, max = lp.CameraMaxZoomDistance, offset = offset and offset.Value }
	end
	if offset then pcall(function() offset.Value = Vector3.new() end) end
	tweenZoom(CONFIG.emoteZoom, CONFIG.emoteZoom, 0.5)
	trace("emote camera: zoom ->", CONFIG.emoteZoom, "| MouseLockOffset", offset and "zeroed" or "not found")
end

local function restoreEmoteCamera(instant)
	if emoteFx.povSwitched then
		emoteFx.povSwitched = false
		local restored = fireFirstPersonRestore()
		trace("emote camera: back to your saved view via FPCamera:", tostring(restored))
		return
	end
	local saved = emoteFx.saved
	if not saved then return end
	local offset = mouseLockOffsetValue()
	if offset and saved.offset ~= nil then pcall(function() offset.Value = saved.offset end) end
	if instant then
		emoteFx.token += 1
		lp.CameraMaxZoomDistance = saved.max
		lp.CameraMinZoomDistance = saved.min
		emoteFx.saved = nil
	else
		tweenZoom(saved.min, saved.max, 0.5, function() emoteFx.saved = nil end)
	end
	trace("emote camera: restored")
end

local function applyEmoteState()
	if not CONFIG.emoteState then return end
	local char = lp.Character
	if not char then return end
	local game_ = workspace:FindFirstChild("Game")
	local stats = game_ and game_:FindFirstChild("Stats")
	local serverTick = stats and stats:GetAttribute("ServerTick")
	if type(serverTick) == "number" then
		char:SetAttribute("EmoteLength", serverTick)
		emoteFx.lengthSet = true
	end
	if char:GetAttribute("Crouching") == true then char:SetAttribute("Crouching", false) end
	trace("emote state: EmoteLength =", tostring(serverTick))
end

local function clearEmoteState()
	if emoteFx.lengthSet then
		emoteFx.lengthSet = false
		if lp.Character then lp.Character:SetAttribute("EmoteLength", nil) end
	end
end

local function stopEmote(reason, instant)
	if not playing then return end
	trace("stop:", playing, "reason:", reason or "requested")
	emoteToken += 1
	if playingConn then
		playingConn:Disconnect()
		playingConn = nil
	end
	playing = nil
	movingFor = 0
	clearEmoteSpeed()
	clearEmoteState()
	restoreEmoteCamera(instant)
	runEmoteHandler(nil)
end

local function playEmote(name)
	if not emoteModule(name) then
		twarn("[Unlock All] unknown emote " .. tostring(name))
		return
	end
	if playing then stopEmote("replaced by " .. name, true) end
	prepareEmoteModule(name)

	local ok, listener, tag = runEmoteHandler(name)
	if not ok then
		trace("play", name, "-> handler call failed")
		return
	end
	emoteToken += 1
	local my = emoteToken
	playing = name
	movingFor = 0
	applyEmoteSpeed(name)
	applyEmoteState()
	applyEmoteCamera()

	task.spawn(function()
		task.wait(0.15)
		if emoteToken ~= my then return end

		local entry, why = getRendererEntry(listener, tag)
		local rigChar = entryCharacter(entry)
		local rigHum = rigChar and rigChar:FindFirstChild("Humanoid")
		local ownHum = lp.Character and lp.Character:FindFirstChild("Humanoid")
		local tracks = emoteTracks(rigHum, name)
		local where = "renderer rig"
		if #tracks == 0 then
			tracks = emoteTracks(ownHum, name)
			where = "LocalPlayer.Character"
		end

		trace("play", name, "tag =", tostring(tag))
		trace("  renderer entry:", entry ~= nil and "found" or ("NOT found (" .. tostring(why) .. ")"))
		trace("  entry.Character:", rigChar and rigChar:GetFullName() or "nil",
			"| same as LocalPlayer.Character:", tostring(rigChar ~= nil and rigChar == lp.Character))
		trace("  TorsoRot present:", tostring(rigChar ~= nil and rigChar:FindFirstChild("TorsoRot") ~= nil),
			"| Emoting attribute (rig / character):",
			tostring(rigChar and rigChar:GetAttribute("Emoting")), "/", tostring(lp.Character and lp.Character:GetAttribute("Emoting")))

		if #tracks == 0 then
			twarn("[Unlock All] the emote handler ran for " .. name .. " but no animation track from that emote is playing")
			if CONFIG.debugEmotes then
				for label, hum in pairs({ rig = rigHum, character = ownHum }) do
					local names = {}
					for _, t in ipairs(hum and hum:GetPlayingAnimationTracks() or {}) do
						table.insert(names, tostring(t.Animation and t.Animation.Name))
					end
					trace("  playing tracks on " .. label .. ":", table.concat(names, ", "))
				end
			end
			playing = nil
			return
		end

		local t = tracks[1]
		trace("  playing track found on " .. where .. ": AnimationId =", tostring(t.Animation.AnimationId),
			"| Looped =", tostring(t.Looped), "| IsPlaying =", tostring(t.IsPlaying))
		-- a non-looping emote ends by itself; clean up with the game's own stop call so TorsoRot and Emoting reset
		playingConn = t.Stopped:Connect(function()
			if emoteToken == my and playing == name then stopEmote("animation ended") end
		end)
	end)
end

local MOVE_KEYS = { Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D }

local function moveInputHeld()
	if uis:GetFocusedTextBox() then return false end
	for _, key in ipairs(MOVE_KEYS) do
		if uis:IsKeyDown(key) then return true end
	end
	return false
end

local function triggerSlot(slot, source)
	local name = lp:GetAttribute("Emote" .. slot)
	trace(source, "-> slot Emote" .. slot, "=", tostring(name), "| playing =", tostring(playing))
	if type(name) ~= "string" or name == "" then
		trace(source, "-> Emote" .. slot .. " is empty")
		return
	end
	if not (CONFIG.includeRealEmotes or M.IsFake("Emotes", name)) then
		trace(source, "->", name, "is an emote you really own; includeRealEmotes is off")
		return
	end
	if playing == name then stopEmote("same slot triggered again") else playEmote(name) end
end

emoteApi.trigger = triggerSlot
emoteApi.stop = function(reason) stopEmote(reason) end
emoteApi.isPlaying = function() return playing ~= nil end

local function buildEmoteBar()
	if not CONFIG.emoteButtons then return end
	local parent = (type(gethui) == "function" and gethui()) or lp:FindFirstChildOfClass("PlayerGui")
	if not parent then
		trace("emote buttons: no gui parent available")
		return
	end
	local old = parent:FindFirstChild("UnlockAllEmoteBar")
	if old then old:Destroy() end

	local gui = Instance.new("ScreenGui")
	gui.Name = "UnlockAllEmoteBar"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 50
	gui.Parent = parent
	state.gui = gui

	local list = Instance.new("Frame")
	list.BackgroundTransparency = 1
	list.AnchorPoint = Vector2.new(0, 0.5)
	list.Position = UDim2.new(0, 10, 0.5, 0)
	list.Size = UDim2.new(0, 150, 0, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	list.Parent = gui
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 4)
	layout.Parent = list

	for i = 1, CONFIG.emoteSlots do
		local button = Instance.new("TextButton")
		button.Name = "Emote" .. i
		button.Size = UDim2.new(1, 0, 0, 30)
		button.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
		button.BackgroundTransparency = 0.25
		button.TextColor3 = Color3.fromRGB(255, 255, 255)
		button.Font = Enum.Font.GothamMedium
		button.TextSize = 14
		button.LayoutOrder = i
		button.Parent = list

		local keyName = CONFIG.emoteKeys[i] and CONFIG.emoteKeys[i].Name or "-"
		local function refresh()
			local name = lp:GetAttribute("Emote" .. i)
			local filled = type(name) == "string" and name ~= ""
			button.Visible = filled
			button.Text = filled and (keyName .. ": " .. name) or ""
		end
		refresh()
		track(lp:GetAttributeChangedSignal("Emote" .. i):Connect(refresh))
		track(button.Activated:Connect(function() triggerSlot(i, "button " .. i) end))
	end
	trace("emote buttons built under", parent:GetFullName())
end

-- ===================== usables =====================
-- Seen in a real capture: the wheel fires Events.UseUsable(name). Cola then equips for about 1.8 s and the game's Cola module
-- adds StatChanges.Speed.ColaBoost = 1.4 for 3.5 s. A deployable is the Items.Usables.<Name>.Item model cloned into
-- workspace.Game.Effects.Deployables; the Speed Pad adds StatChanges.Speed.SpeedPad = 1.3 for about 2 s per touch.
-- Not seen: the deployables' own Handler scripts (server side), so only the Cola and Speed Pad effects are rebuilt here and
-- the other deployables (Barrier, Beacon, Floodlight, Landmine, Sensor, Teleporter) are visual only. Lifespans below come
-- from each item's own description text.
local DEPLOY_SECONDS = { Barrier = 180, Beacon = 180, Floodlight = 180, Landmine = 120, Sensor = 180, SpeedPad = 60, Teleporter = 120 }

local deployed = {} -- { model, name, expires }
local padValue, padExpire = nil, 0

local function statSpeedFolder()
	local char = lp.Character
	local changes = char and char:FindFirstChild("StatChanges")
	return changes and changes:FindFirstChild("Speed")
end

local function useCola()
	local function apply()
		local speed = statSpeedFolder()
		if not speed then
			trace("cola: Character.StatChanges.Speed not found")
			return
		end
		if speed:FindFirstChild("ColaBoost") then
			trace("cola: a ColaBoost value already exists, left alone")
			return
		end
		local v = Instance.new("NumberValue")
		v.Name = "ColaBoost"
		v.Value = CONFIG.colaBoost
		v.Parent = speed
		game:GetService("Debris"):AddItem(v, CONFIG.colaSeconds)
		trace("cola: ColaBoost =", CONFIG.colaBoost, "for", CONFIG.colaSeconds, "s")
	end
	if CONFIG.colaDelay > 0 then task.delay(CONFIG.colaDelay, apply) else apply() end
end

-- The game's DeployableBuilder looks through the values of Player.Cosmetics.Equipped for a cosmetic whose Original is the
-- usable, and clones that cosmetic's Item instead of the usable's own Item.
local function equippedSkinFor(usableName)
	local cosmetics = lp:FindFirstChild("Cosmetics")
	local equipped = cosmetics and cosmetics:FindFirstChild("Equipped")
	local folder = rs.Items:FindFirstChild("Cosmetics")
	if not (equipped and folder) then return nil end
	for _, value in pairs(equipped:GetAttributes()) do
		local mod = type(value) == "string" and folder:FindFirstChild(value) or nil
		local original = mod and mod:FindFirstChild("Original")
		if original and original.Value and original.Value.Name == usableName then
			return mod
		end
	end
	return nil
end

-- placement copied from DeployableBuilder.UseFunction: 6 studs ahead (minus half the item's depth), ground found 5 studs down
local function placeDeployable(name)
	local usable = rs.Items.Usables:FindFirstChild(name)
	local item = usable and usable:FindFirstChild("Item")
	local itemBox = item and item:FindFirstChild("BoundingBox")
	local char = lp.Character
	local root = char and char.PrimaryPart
	local gameFolder = workspace:FindFirstChild("Game")
	local effects = gameFolder and gameFolder:FindFirstChild("Effects")
	local folder = effects and effects:FindFirstChild("Deployables")
	local map = gameFolder and gameFolder:FindFirstChild("Map")
	local mapParts = map and map:FindFirstChild("Parts")
	if not (itemBox and root and folder and mapParts) then
		trace("deployable", name, ": missing", tostring(itemBox ~= nil), tostring(root ~= nil), tostring(folder ~= nil), tostring(mapParts ~= nil), "(Item.BoundingBox, root, Effects.Deployables, Map.Parts)")
		return false
	end
	local look = root.CFrame.LookVector
	local origin = root.Position + look * 6 - look * itemBox.Size.Z / 2
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { mapParts }
	local hit = workspace:Raycast(origin, Vector3.new(0, -5, 0), params)
	if not hit then
		trace("deployable", name, ": no map ground within 5 studs below the spot ahead; not placed")
		return false
	end

	local source, skin = item, nil
	if CONFIG.useEquippedSkins then
		skin = equippedSkinFor(name)
		local skinItem = skin and skin:FindFirstChild("Item")
		if skinItem and skinItem:FindFirstChild("BoundingBox") then
			source = skinItem
		else
			if skin then trace("deployable", name, ": equipped skin", skin.Name, "has no Item.BoundingBox; using the default model") end
			skin = nil
		end
	end
	local clone = source:Clone()
	if skin then
		-- the game copies the usable's own Item attributes onto a skinned clone
		for k, v in pairs(item:GetAttributes()) do clone:SetAttribute(k, v) end
		trace("deployable", name, ": using equipped skin", skin.Name)
	end
	clone.Name = name
	local box = clone:FindFirstChild("BoundingBox")
	if not box then
		clone:Destroy()
		return false
	end
	box.CFrame = CFrame.new(hit.Position + box.Size * Vector3.new(0, 0.5, 0)) * CFrame.new(Vector3.new(), look * Vector3.new(1, 0, 1))
	clone:SetAttribute("Owner", lp.Name)
	clone:SetAttribute("Team", char:GetAttribute("Team"))
	clone:SetAttribute("LocalOnly", true)
	clone.Parent = folder -- the Handler script inside stays disabled; it is not ours to run

	table.insert(deployed, { model = clone, name = name, expires = os.clock() + (DEPLOY_SECONDS[name] or 120) })
	while #deployed > CONFIG.deployableLimit do
		local oldest = table.remove(deployed, 1)
		if oldest.model.Parent then oldest.model:Destroy() end
	end
	trace("deployable", name, "placed locally for", DEPLOY_SECONDS[name] or 120, "s")
	return true
end

function usableApi.use(name)
	if name == "Cola" then
		useCola()
		return
	end
	local usable = rs.Items.Usables:FindFirstChild(name)
	if usable and usable:FindFirstChild("Item") then
		placeDeployable(name)
		return
	end
	trace("usable", name, "has nothing to apply or spawn here")
end

local function stepUsables()
	local now = os.clock()
	for i = #deployed, 1, -1 do
		local d = deployed[i]
		if now >= d.expires or not d.model.Parent then
			if d.model.Parent then d.model:Destroy() end
			table.remove(deployed, i)
		end
	end

	local char = lp.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local speed = statSpeedFolder()
	local inside = false
	if root and speed then
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { root }
		for _, d in ipairs(deployed) do
			if d.name == "SpeedPad" then
				local box = d.model:FindFirstChild("BoundingBox")
				-- the trigger zone of the real pad is in its server script; this region (the box plus 4 studs of height) is an assumption
				if box and #workspace:GetPartBoundsInBox(box.CFrame * CFrame.new(0, 2, 0), box.Size + Vector3.new(0, 4, 0), params) > 0 then
					inside = true
					break
				end
			end
		end
	end
	if inside then
		padExpire = now + CONFIG.padLingerSeconds
		if not (padValue and padValue.Parent) and not speed:FindFirstChild("SpeedPad") then
			padValue = Instance.new("NumberValue")
			padValue.Name = "SpeedPad"
			padValue.Value = CONFIG.padBoost
			padValue.Parent = speed
			trace("speed pad: SpeedPad =", CONFIG.padBoost)
		end
	end
	if padValue and (not padValue.Parent or now >= padExpire) then
		padValue:Destroy()
		padValue = nil
	end
end

function usableApi.cleanup()
	for _, d in ipairs(deployed) do
		if d.model.Parent then d.model:Destroy() end
	end
	deployed = {}
	if padValue then
		padValue:Destroy()
		padValue = nil
	end
end

local function startUsables()
	if not CONFIG.usables then return end
	track(runService.Heartbeat:Connect(stepUsables))
	track(lp.CharacterAdded:Connect(function()
		padValue = nil -- destroyed with the old character
	end))
end

local function startEffects()
	startUsables()
	if CONFIG.skinEffects then
		track(lp:GetAttributeChangedSignal("Skin"):Connect(function()
			task.spawn(applySkinEffects)
		end))
		track(lp.CharacterAdded:Connect(function(char)
			applied.statValue = nil -- destroyed with the old character
			applied.skinOverride = false
			watchCharacter(char)
		end))
		if lp.Character then watchCharacter(lp.Character) end
	end

	if type(getconnections) ~= "function" then
		twarn("[Unlock All] no getconnections: emote keys disabled")
		return
	end

	buildEmoteBar()

	do
		local names, slots = {}, {}
		for i, key in ipairs(CONFIG.emoteKeys) do
			table.insert(names, "Emote" .. i .. "=" .. key.Name)
			table.insert(slots, "Emote" .. i .. "=" .. tostring(lp:GetAttribute("Emote" .. i)))
		end
		trace("emote keys armed:", table.concat(names, " "), "| slots now:", table.concat(slots, " "))
	end

	track(lp.CharacterAdded:Connect(function()
		-- the old character's emote is gone with it; the toggle must not think it is still running
		emoteToken += 1
		if playingConn then
			playingConn:Disconnect()
			playingConn = nil
		end
		playing = nil
		movingFor = 0
		emoteSpeedValue = nil -- destroyed with the old character
		emoteFx.lengthSet = false
		emoteFx.povSwitched = false -- the new character starts in its own view
		restoreEmoteCamera(true)
	end))

	if CONFIG.emoteKeysEnabled then
		track(uis.InputBegan:Connect(function(input, processed)
			if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
			for slot, key in ipairs(CONFIG.emoteKeys) do
				if input.KeyCode == key then
					if processed then
						trace("key", key.Name, "ignored: the game or a text box already used this input")
						return
					end
					triggerSlot(slot, "key " .. key.Name)
					return
				end
			end
		end))
	end

	track(runService.Heartbeat:Connect(function(dt)
		if not playing then return end
		local crouchChar = lp.Character
		if CONFIG.stopEmoteOnCrouch and crouchChar and crouchChar:GetAttribute("Crouching") == true then
			stopEmote("crouch or slide")
			return
		end
		if not CONFIG.stopEmoteOnMove then return end
		local char = lp.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then
			stopEmote("no HumanoidRootPart")
			return
		end
		local moving
		if CONFIG.moveDetection == "velocity" then
			local v = root.AssemblyLinearVelocity
			moving = Vector3.new(v.X, 0, v.Z).Magnitude > CONFIG.moveSpeedThreshold
		else
			moving = moveInputHeld()
		end
		if moving then
			movingFor += dt
			if movingFor >= CONFIG.moveGraceSeconds then stopEmote("movement (" .. tostring(CONFIG.moveDetection) .. ")") end
		else
			movingFor = 0
		end
	end))
end

-- ===================== lifecycle =====================

function M.PlayEmote(name) playEmote(name) end
function M.StopEmote() stopEmote("called") end

function M.Enable()
	assert(lp, "[Unlock All] no LocalPlayer")
	if state.enabled then return true end
	state.enabled = true
	state.token += 1
	local token = state.token

	task.spawn(function()
		if CONFIG.localEquip then installRemoteHook() end
		startEffects()

		local total = 0
		for _, category in ipairs(categoryList()) do
			local set, failed = applyCategory(category, token)
			total += set
			watchCategory(category)
			print(("[Unlock All] %s: %d marked owned, %d failed"):format(category, set, failed))
		end

		if type(CONFIG.spoofLevel) == "number" and token == state.token then
			state.originalLevel = lp:GetAttribute("Level")
			lp:SetAttribute("Level", CONFIG.spoofLevel)
		end

		task.wait(1)
		report()
		print(("[Unlock All] finished, %d items. Equip from Menu > Inventory / Character Inventory; emote keys Z X C V B N."):format(total))
	end)
	return true
end

function M.Disable()
	state.enabled = false
	state.token += 1
	genv.LegacyUnlockEquipHandle = nil
	genv.LegacyUnlockRemoteHandle = nil -- the __namecall hook stays installed but passes everything through

	stopEmote("disabled")
	if usableApi.cleanup then usableApi.cleanup() end
	if state.gui then
		state.gui:Destroy()
		state.gui = nil
	end
	clearSkinEffects(lp.Character)
	for _, conn in ipairs(state.conns) do conn:Disconnect() end
	state.conns = {}

	revertLocalEquips()

	for category, names in pairs(state.added) do
		local holder = lp:FindFirstChild(category)
		if holder then
			for i, name in ipairs(names) do
				if holder:GetAttribute(name) == valueFor(category, name) then
					pcall(holder.SetAttribute, holder, name, nil)
				end
				if i % CONFIG.writesPerStep == 0 then task.wait() end
			end
		end
	end
	state.added = {}
	state.fake = {}
	lastCosmetic = nil

	if state.originalLevel ~= nil then
		lp:SetAttribute("Level", state.originalLevel)
		state.originalLevel = nil
	end
	genv.LegacyUnlockAll = nil
	return "Unlock All is disabled."
end

genv.LegacyUnlockAll = M
return M.Enable()
