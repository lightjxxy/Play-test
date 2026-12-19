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
	publicOnly = true, -- only items the menus list (Public == true)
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
	stopEmoteOnMove = true,
	moveSpeedThreshold = 3, -- studs/s on the ground plane
	moveGraceSeconds = 0.25,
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

local state = { added = {}, fake = {}, conns = {}, originalLevel = nil, enabled = false, token = 0 }
local M = {}

local function track(conn)
	table.insert(state.conns, conn)
	return conn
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

local function isPublic(mod)
	if not CONFIG.publicOnly then return true end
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
		if mod:IsA("ModuleScript") and holder:GetAttribute(mod.Name) == nil and isPublic(mod) then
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

local function installEquipHook()
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
		warn("[Unlock All] no hookmetamethod / getnamecallmethod: items unlock, but equipping stays server-checked")
		return false
	end
	genv.LegacyUnlockEquipHandle = handleEquip
	if genv.LegacyUnlockEquipHooked then return true end

	local equipRemote = rs:WaitForChild("Events"):WaitForChild("UI"):WaitForChild("Equip")
	genv.LegacyUnlockEquipHooked = true
	local old
	local function hook(self, ...)
		if self == equipRemote and getnamecallmethod() == "InvokeServer" then
			local impl = genv.LegacyUnlockEquipHandle
			if impl then
				local ok, handled, result = pcall(impl, ...)
				if ok and handled then return result end
				if not ok then warn("[Unlock All] equip handler error: " .. tostring(handled)) end
			end
		end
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

local function findEmoteListener()
	local events = rs:FindFirstChild("Events")
	local charEvents = events and events:FindFirstChild("Character")
	local remote = charEvents and charEvents:FindFirstChild("Emote")
	if not remote or not remote:IsA("RemoteEvent") then return nil end
	local ok, list = pcall(getconnections, remote.OnClientEvent)
	if not ok then return nil end
	for _, c in ipairs(list) do
		local okInfo, source = pcall(function() return debug.info(c.Function, "s") end)
		if okInfo and type(source) == "string" and source:find("FX", 1, true) then
			return c
		end
	end
	return nil
end

-- calls the game's own client handler: (characterTag, emoteName), or (characterTag, nil) to stop
local function runEmoteHandler(name)
	local char = lp.Character
	local tag = char and char:GetAttribute("Tag")
	if tag == nil then
		warn("[Unlock All] character has no Tag attribute yet")
		return false
	end
	local listener = findEmoteListener()
	if not listener then
		warn("[Unlock All] emote client handler (PlayerScripts.FX) not found")
		return false
	end
	local ok, err
	if type(listener.Fire) == "function" then
		ok, err = pcall(listener.Fire, listener, tag, name)
	else
		ok, err = pcall(listener.Function, tag, name)
	end
	if not ok then warn("[Unlock All] emote handler error: " .. tostring(err)) end
	return ok
end

local function stopEmote()
	if playing then
		runEmoteHandler(nil)
		playing = nil
		movingFor = 0
	end
end

local function playEmote(name)
	local folder = rs.Items:FindFirstChild("Emotes")
	if not folder or not folder:FindFirstChild(name) then
		warn("[Unlock All] unknown emote " .. tostring(name))
		return
	end
	if playing then stopEmote() end
	if runEmoteHandler(name) then
		playing = name
		movingFor = 0
	end
end

local function startEffects()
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
		warn("[Unlock All] no getconnections: emote keys disabled")
		return
	end

	track(uis.InputBegan:Connect(function(input, processed)
		if processed or input.UserInputType ~= Enum.UserInputType.Keyboard then return end
		for slot, key in ipairs(CONFIG.emoteKeys) do
			if input.KeyCode == key then
				local name = lp:GetAttribute("Emote" .. slot)
				if type(name) ~= "string" or name == "" then return end
				if not (CONFIG.includeRealEmotes or M.IsFake("Emotes", name)) then return end
				if playing == name then stopEmote() else playEmote(name) end
				return
			end
		end
	end))

	track(runService.Heartbeat:Connect(function(dt)
		if not playing or not CONFIG.stopEmoteOnMove then return end
		local char = lp.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then
			playing = nil
			return
		end
		local v = root.AssemblyLinearVelocity
		if Vector3.new(v.X, 0, v.Z).Magnitude > CONFIG.moveSpeedThreshold then
			movingFor += dt
			if movingFor >= CONFIG.moveGraceSeconds then stopEmote() end
		else
			movingFor = 0
		end
	end))
end

-- ===================== lifecycle =====================

function M.PlayEmote(name) playEmote(name) end
function M.StopEmote() stopEmote() end

function M.Enable()
	assert(lp, "[Unlock All] no LocalPlayer")
	if state.enabled then return true end
	state.enabled = true
	state.token += 1
	local token = state.token

	task.spawn(function()
		if CONFIG.localEquip then installEquipHook() end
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
	genv.LegacyUnlockEquipHandle = nil -- the __namecall hook stays installed but passes everything through

	stopEmote()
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
