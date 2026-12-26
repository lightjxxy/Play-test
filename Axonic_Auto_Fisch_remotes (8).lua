-- Join Discord For More Open Sources https://discord.gg/axonic

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local UserInputService = game:GetService("UserInputService")

local VirtualInputManager
pcall(function()
    VirtualInputManager = game:GetService("VirtualInputManager")
end)

local VirtualUser
pcall(function()
    VirtualUser = game:GetService("VirtualUser")
end)

local LocalPlayer = Players.LocalPlayer
local Environment = (type(getgenv) == "function" and getgenv()) or _G

if type(Environment.AxonicFischCleanup) == "function" then
    pcall(Environment.AxonicFischCleanup)
end

local ThisRun = {}
Environment.AxonicFischRun = ThisRun

local function IsCurrentRun()
    return Environment.AxonicFischRun == ThisRun
end
local client = ReplicatedStorage:WaitForChild("client")
local legacyControllers = client:WaitForChild("legacyControllers")
local shared = ReplicatedStorage:WaitForChild("shared")
local modules = shared:WaitForChild("modules")
local libraryFolder = modules:WaitForChild("library")
local fishingFolder = modules:WaitForChild("fishing")

local FishingRodController = require(legacyControllers:WaitForChild("FishingRodController"))
local ReelController = require(legacyControllers:WaitForChild("ReelController"))
local DataController = require(legacyControllers:WaitForChild("DataController"))
local QuickAccessHandlers = legacyControllers:WaitForChild("QuickAccessController"):WaitForChild("TargetHandlers")
local RodTargetHandler = require(QuickAccessHandlers:WaitForChild("rod"))
local Backpack = require(client:WaitForChild("modules"):WaitForChild("ui"):WaitForChild("Backpack"))
local LegacyLocalPlayerData = require(client:WaitForChild("modules"):WaitForChild("legacyLocalPlayerData"))
local BiteTypes = require(fishingFolder:WaitForChild("BiteTypes"))
local RodLibrary = require(libraryFolder:WaitForChild("rods"))
local StatsFolder = LegacyLocalPlayerData.fetch():WaitForChild("Stats")
local EquippedRodValue = StatsFolder:WaitForChild("rod")
pcall(function()
    DataController.PlayerDataReplicator:WaitForLoaded()
end)
pcall(function()
    DataController.InventoryReplicator:WaitForLoaded()
end)
local RodState = BiteTypes.RodState

local UIS = UserInputService
local env = Environment
local Gui, ClosePopup, HubGui, MainGui, GameGui
local RoamingGui, RoamingOverlay, RoamingToggle, RoamingCleanup, RecordBreakerSet
local Connections = {}
local State = {
    AutoFish = false,
    AutoFishThread = 0,
    CatchSpeed = "Adaptive",
    CastPower = 85,
    BarSizeBonus = 0,
    RecordBreaker = false,
    AutoEquipRod = false,
    AutoEquipRodThread = 0,
    AntiStuck = true,
    AntiStuckSeconds = 18,
}
local Runtime = {
    LastRodState = nil,
    RodStateSince = os.clock(),
    LastCast = 0,
    LastCastMethod = "Idle",
    AutoFishPhase = "Idle",
    CastStartedAt = 0,
    CooldownUntil = 0,
    SawShake = false,
    SawReel = false,
    LastShakeVisibleAt = 0,
    LastShakeClickAt = 0,
    ShakeClicks = 0,
    CastInputHeld = false,
    OriginalMinigameSpeedMulti = LocalPlayer:GetAttribute("MinigameSpeedMulti"),
    LastCatchAt = os.clock(),
    AntiStuckRetries = 0,
}
local function RestoreMinigameSpeed()
    pcall(function()
        LocalPlayer:SetAttribute("MinigameSpeedMulti", Runtime.OriginalMinigameSpeedMulti)
    end)
end

local ReelBindName = "AxonicFischReel_" .. tostring(math.random(100000, 999999))
local function GetOwnedRods()
    local Options = {}

    local Success = pcall(function()
        DataController.PlayerDataReplicator:WaitForLoaded()
        local Rods = DataController.PlayerDataReplicator:Index({"Rods"}) or {}

        for Name in pairs(Rods) do
            if type(Name) == "string" and type(RodLibrary[Name]) == "table" then
                table.insert(Options, Name)
            end
        end
    end)

    if not Success or #Options == 0 then
        return {"No Rods"}
    end

    table.sort(Options)
    return Options
end

local function RodScore(Name)
    local Data = RodLibrary[Name]

    if type(Data) ~= "table" then
        return -math.huge
    end

    return (tonumber(Data.Luck) or 0) * 1000
        + (tonumber(Data.LureSpeed) or 0) * 10
        + (tonumber(Data.Resilience) or 0)
        + (tonumber(Data.Control) or 0) * 100
end

local function FindBestOwnedRod()
    local BestName
    local BestScore = -math.huge

    for _, Name in ipairs(GetOwnedRods()) do
        if Name ~= "No Rods" then
            local Score = RodScore(Name)

            if Score > BestScore then
                BestName = Name
                BestScore = Score
            end
        end
    end

    return BestName
end

local function GetEquippedTool()
    local Character = LocalPlayer.Character

    if not Character then
        return nil
    end

    return Character:FindFirstChildOfClass("Tool")
end

local function IsRodEquipped(Name)
    local Tool = GetEquippedTool()
    return Tool ~= nil and Tool.Name == Name
end

local function FindRodTool(Name)
    local Character = LocalPlayer.Character

    if Character then
        local Tool = Character:FindFirstChild(Name)

        if Tool and Tool:IsA("Tool") then
            return Tool
        end
    end

    local PlayerBackpack = LocalPlayer:FindFirstChildOfClass("Backpack")

    if PlayerBackpack then
        local Tool = PlayerBackpack:FindFirstChild(Name)

        if Tool and Tool:IsA("Tool") then
            return Tool
        end
    end

    return nil
end

local Equipping = false
local function EquipRod(Name)
    if not Name or Name == "No Rods" or type(RodLibrary[Name]) ~= "table" then
        return false
    end

    if IsRodEquipped(Name) then
        return true
    end

    if Equipping then return false end
    Equipping = true
    local Success

    if EquippedRodValue.Value == Name then
        Success = pcall(function()
            Backpack.equipRod()
        end)
    else
        Success = pcall(function()
            RodTargetHandler.Select(Name)
        end)
    end

    if not Success then
        Equipping = false
        return false
    end

    local Deadline = os.clock() + 3

    while IsCurrentRun() and os.clock() < Deadline do
        if IsRodEquipped(Name) then
            Equipping = false
            return true
        end
        task.wait(0.05)
    end

    Equipping = false
    return IsRodEquipped(Name)
end

local function GetTargetRod()
    local tool = GetEquippedTool()
    if tool and type(RodLibrary[tool.Name]) == "table" then
        return tool.Name
    end
    local target = EquippedRodValue.Value
    if target and target ~= "" and target ~= "None" and type(RodLibrary[target]) == "table" then
        return target
    end
    return FindBestOwnedRod()
end

local function EnsureRod()
    local target = GetTargetRod()
    return target ~= nil and EquipRod(target)
end

local function IsPlayerNearby(range)
    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root then return true end

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local other = player.Character
            local otherRoot = other and other:FindFirstChild("HumanoidRootPart")
            if otherRoot and (otherRoot.Position - root.Position).Magnitude <= range then
                return true
            end
        end
    end

    return false
end

local function GetReelMode()
    if State.CatchSpeed ~= "Closet Fast" then
        return State.CatchSpeed
    end
    return IsPlayerNearby(200) and "Adaptive" or "Fast"
end

local function HandleReelAssist()
    if not IsCurrentRun() or not State.AutoFish then
        return
    end

    local Reel = ReelController.ActiveReel
    if not Reel or Reel.active == false then
        return
    end

    if type(Reel.fishPosition) == "number" then
        Reel.barPosition = math.clamp(Reel.fishPosition, 0, 1)
    end

    if Reel.core and Reel.core.rod then
        Reel.core.rod.CurrentVelocity = 0
        Reel.core.rod.CurrentAcceleration = 0
    end

    Reel.perfect = true

    local mode = GetReelMode()

    if mode == "Instant" or (mode == "Fast" and Reel.ready) then
        local Marker = mode == "Instant" and Reel or tostring(Reel.base_seed or Reel.start or Reel)

        if Runtime.LastFastFinish ~= Marker then
            Runtime.LastFastFinish = Marker
            local thread = State.AutoFishThread

            local selected = State.CatchSpeed
            local function finish()
                if IsCurrentRun()
                    and State.AutoFish
                    and State.AutoFishThread == thread
                    and State.CatchSpeed == selected
                    and GetReelMode() == mode
                    and ReelController.ActiveReel == Reel
                    and Reel.active ~= false
                then
                    pcall(Reel.EndMinigame, Reel, true)
                elseif Runtime.LastFastFinish == Marker then
                    Runtime.LastFastFinish = nil
                end
            end

            if mode == "Instant" or selected == "Closet Fast" then
                task.spawn(finish)
            else
                task.delay(0.30, finish)
            end
        end
    end
end

pcall(function()
    RunService:BindToRenderStep(ReelBindName, Enum.RenderPriority.Last.Value, HandleReelAssist)
end)

local function GetCastPower()
    return math.clamp(tonumber(State.CastPower) or 85, 10, 100)
end

local function IsGuiVisible(Object)
    if not Object or not Object:IsA("GuiObject") then
        return false
    end

    if Object.AbsoluteSize.X <= 1 or Object.AbsoluteSize.Y <= 1 then
        return false
    end

    local Current = Object

    while Current and Current ~= LocalPlayer:FindFirstChildOfClass("PlayerGui") do
        if Current:IsA("GuiObject") and Current.Visible == false then
            return false
        end

        if Current:IsA("LayerCollector") and Current.Enabled == false then
            return false
        end

        Current = Current.Parent
    end

    return true
end

local function GetShakeGui()
    local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

    if not PlayerGui then
        return nil
    end

    -- Fisch names the active lure minigame ScreenGui exactly "shakeui".
    -- Checking that object directly is dramatically cheaper than scanning every
    -- descendant in PlayerGui several times per second.
    local Gui = PlayerGui:FindFirstChild("shakeui")

    if not Gui then
        Runtime.CachedShakeVisible = false
        return nil
    end

    if Gui:IsA("LayerCollector") and Gui.Enabled == false then
        Runtime.CachedShakeVisible = false
        return nil
    end

    Runtime.CachedShakeVisible = true
    Runtime.LastShakeVisibleAt = os.clock()
    return Gui
end

local function FindShakeButton()
    local Gui = GetShakeGui()

    if not Gui then
        return nil
    end

    local Safezone = Gui:FindFirstChild("safezone")

    if not Safezone then
        return nil
    end

    -- LureShakeController parents the custom shake button directly to safezone.
    -- This avoids the expensive PlayerGui:GetDescendants() scan from v6.
    for _, Object in ipairs(Safezone:GetChildren()) do
        if Object:IsA("GuiButton") and IsGuiVisible(Object) then
            return Object
        end
    end

    return nil
end

local function IsShakeVisible()
    return GetShakeGui() ~= nil
end

local function GetSafeWorldClickPosition()
    local Camera = workspace.CurrentCamera
    if not Camera then return 800, 600 end
    local Size = Camera.ViewportSize
    local points = {{.82,.78},{.82,.60},{.70,.72},{.48,.78},{.85,.36},{.68,.28},{.92,.48}}
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    local offset = Runtime.CastPointOffset or 0
    local fallbackX, fallbackY
    for i = 1, #points do
        local point = points[(i + offset - 1) % #points + 1]
        local X, Y = math.floor(Size.X * point[1]), math.floor(Size.Y * point[2])
        local blocked = false
        for _, screen in pairs({MainGui, Gui, HubGui, GameGui}) do
            if screen and screen.Parent and screen.Enabled then
                for _, frame in ipairs(screen:GetChildren()) do
                    if frame:IsA("Frame") and frame.Visible then
                        local p, z = frame.AbsolutePosition, frame.AbsoluteSize
                        if X >= p.X - 8 and X <= p.X + z.X + 8 and Y >= p.Y - 40 and Y <= p.Y + z.Y + 40 then
                            blocked = true
                        end
                    end
                end
            end
        end
        if not blocked and not fallbackX then fallbackX, fallbackY = X, Y end
        if not blocked and playerGui then
            local ok, objects = pcall(playerGui.GetGuiObjectsAtPosition, playerGui, X, Y)
            if ok then
                for _, object in ipairs(objects) do
                    if IsGuiVisible(object) and (object:IsA("GuiButton") or object:IsA("TextBox") or object.Active) then
                        blocked = true
                        break
                    end
                end
            end
        end
        if not blocked then return X, Y end
    end
    return fallbackX, fallbackY
end

local function SendLocalMouse(X, Y, IsDown)
    X = math.floor(tonumber(X) or 0)
    Y = math.floor(tonumber(Y) or 0)

    if VirtualInputManager then
        local Success = pcall(function()
            VirtualInputManager:SendMouseMoveEvent(X, Y, game)
            VirtualInputManager:SendMouseButtonEvent(X, Y, 0, IsDown == true, game, 0)
        end)

        if Success then
            Runtime.InputBridge = "VirtualInputManager"
            return true
        end
    end

    if VirtualUser then
        local Camera = workspace.CurrentCamera
        local CFrameValue = Camera and Camera.CFrame or CFrame.new()

        local Success = pcall(function()
            VirtualUser:CaptureController()

            if IsDown then
                VirtualUser:Button1Down(Vector2.new(X, Y), CFrameValue)
            else
                VirtualUser:Button1Up(Vector2.new(X, Y), CFrameValue)
            end
        end)

        if Success then
            Runtime.InputBridge = "VirtualUser"
            return true
        end
    end

    Runtime.InputBridge = "unavailable"
    return false
end

local function ReleaseCastInput()
    if not Runtime.CastInputHeld then return true end
    local method, tool = Runtime.CastInputMethod, Runtime.CastTool
    local x, y = Runtime.CastX, Runtime.CastY
    Runtime.CastInputHeld = false
    Runtime.CastInputMethod, Runtime.CastTool = nil, nil
    local ok = false
    if method == "Tool" and tool then
        ok = pcall(tool.Deactivate, tool)
    elseif method == "VirtualInputManager" and VirtualInputManager then
        ok = pcall(function()
            VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 0)
        end)
    elseif method == "VirtualUser" and VirtualUser then
        ok = pcall(function()
            local camera = workspace.CurrentCamera
            VirtualUser:Button1Up(Vector2.new(x,y), camera and camera.CFrame or CFrame.new())
        end)
    end
    if not ok and method ~= "Tool" and x and y then
        ok = SendLocalMouse(x, y, false)
    end
    return ok
end

local function BeginCastInput(method, tool, x, y, thread)
    if method ~= "Tool" and not x then return false end
    if method == "VirtualInputManager" then
        if not VirtualInputManager then return false end
        -- Allow the input position to reach the world before pressing.
        pcall(function() VirtualInputManager:SendMouseMoveEvent(x, y, game) end)
        RunService.Heartbeat:Wait()
    end
    if not IsCurrentRun() or not State.AutoFish or State.AutoFishThread ~= thread then return false end
    local ok = false
    if method == "VirtualInputManager" then
        ok = pcall(function() VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 0) end)
    elseif method == "VirtualUser" and VirtualUser then
        ok = pcall(function()
            local camera = workspace.CurrentCamera
            VirtualUser:CaptureController()
            VirtualUser:Button1Down(Vector2.new(x,y), camera and camera.CFrame or CFrame.new())
        end)
    elseif method == "Tool" and tool and tool.Parent == LocalPlayer.Character then
        ok = pcall(tool.Activate, tool)
    end
    if ok then
        Runtime.CastInputHeld = true
        Runtime.CastInputMethod = method
        Runtime.CastTool = tool
        Runtime.CastX, Runtime.CastY = x, y
    end
    return ok
end

local function ClickShakeButton()
    if not GetShakeGui() then
        return false
    end

    local Now = os.clock()

    -- Fisch itself binds Return and ButtonA to the lure shake action at high
    -- priority. Using that existing local action is more reliable than chasing
    -- the moving button with the mouse and costs far less FPS.
    if Now - Runtime.LastShakeClickAt < 0.28 then
        return true
    end

    local Success = false

    if VirtualInputManager then
        Success = pcall(function()
            VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Return, false, game)
            task.wait(0.015)
            VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Return, false, game)
        end)

        if Success then
            Runtime.InputBridge = "VirtualInputManager / Return"
        end
    end

    -- Mouse fallback only if Return injection is unavailable. This still uses
    -- only local input and the exact button under Fisch's shakeui.safezone.
    if not Success then
        local Button = FindShakeButton()

        if Button then
            local Position = Button.AbsolutePosition
            local Size = Button.AbsoluteSize
            local X = Position.X + Size.X * 0.5
            local Y = Position.Y + Size.Y * 0.5

            local Down = SendLocalMouse(X, Y, true)
            task.wait(0.02)
            local Up = SendLocalMouse(X, Y, false)
            Success = Down and Up
        end
    end

    if Success then
        Runtime.LastShakeClickAt = os.clock()
        Runtime.ShakeClicks = Runtime.ShakeClicks + 1
        Runtime.LastShakeVisibleAt = Runtime.LastShakeClickAt
        Runtime.AutoFishPhase = "Shaking (" .. tostring(Runtime.ShakeClicks) .. ")"
        Runtime.LastCastMethod = "Fisch SHAKE action via local input"
        return true
    end

    Runtime.LastCastMethod = "SHAKE input bridge unavailable"
    return false
end


local function IsOwnGui(object)
    return (MainGui and object:IsDescendantOf(MainGui))
        or (Gui and object:IsDescendantOf(Gui))
        or (HubGui and object:IsDescendantOf(HubGui))
        or (GameGui and object:IsDescendantOf(GameGui))
        or (RoamingGui and object:IsDescendantOf(RoamingGui))
        or (RoamingOverlay and object:IsDescendantOf(RoamingOverlay))
end

local function CaptureTallGuiObjects()
    local Result = {}
    local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

    if not PlayerGui then
        return Result
    end

    for _, Object in ipairs(PlayerGui:GetDescendants()) do
        if Object:IsA("GuiObject") then
            local Size = Object.AbsoluteSize
            if Size.Y >= 70 and Size.Y <= 420 and Size.X >= 3 and Size.X <= 70 and Size.Y >= Size.X * 3.0 and not IsOwnGui(Object) and IsGuiVisible(Object) then
                Result[Object] = true
            end
        end
    end

    return Result
end

local function ScoreCastMeter(Object, Baseline)
    if not Object or not Object.Parent then
        return -1
    end

    local Size = Object.AbsoluteSize
    if Size.Y < 70 or Size.Y > 420 or Size.X < 3 or Size.X > 70 or Size.Y < Size.X * 3.0 then
        return -1
    end

    if IsOwnGui(Object) or not IsGuiVisible(Object) then return -1 end

    local Score = Baseline and Baseline[Object] and 0 or 12
    local Name = tostring(Object.Name):lower()
    for _, Key in ipairs({"cast", "power", "charge", "meter", "bar"}) do
        if Name:find(Key, 1, true) then
            Score = Score + 7
        end
    end

    if Object:FindFirstChildWhichIsA("GuiObject", true) then
        Score = Score + 2
    end

    return Score
end

local function FindCastMeter(Baseline, Timeout, Running)
    local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if not PlayerGui then
        return nil
    end

    local Deadline = os.clock() + (Timeout or 0.55)
    local Best, BestScore

    repeat
        if not Running() then return nil end
        Best, BestScore = nil, -1
        for _, Object in ipairs(PlayerGui:GetDescendants()) do
            if Object:IsA("GuiObject") then
                local Score = ScoreCastMeter(Object, Baseline)
                if Score > BestScore then
                    Best, BestScore = Object, Score
                end
            end
        end

        if Best and BestScore >= 10 then
            Runtime.CastMeter = Best
            return Best
        end

        task.wait(0.075)
    until os.clock() >= Deadline

    return nil
end

local function GetCastMeterRatio(Meter, Previous)
    if not Meter or not Meter.Parent or not IsGuiVisible(Meter) then
        return nil
    end

    local H = math.max(1, Meter.AbsoluteSize.Y)
    local BestRatio = nil
    local FullRatio = false

    -- Usually the white/green fill is a child whose height grows inside a tall container.
    for _, Object in ipairs(Meter:GetDescendants()) do
        if Object:IsA("GuiObject") and IsGuiVisible(Object) then
            local Size = Object.AbsoluteSize
            if Size.Y >= 2 and Size.Y <= H * 1.05 and Size.X >= math.max(2, Meter.AbsoluteSize.X * 0.22) then
                local Ratio = math.clamp(Size.Y / H, 0, 1)
                if Previous and Previous[Object] and Previous[Object] < 0.995 and Previous[Object] >= 0.70 and Ratio >= 0.995 then
                    FullRatio = true
                end
                if Previous then Previous[Object] = Ratio end
                if Ratio < 0.995 and (not BestRatio or Ratio > BestRatio) then
                    BestRatio = Ratio
                end
            end
        end
    end

    if FullRatio then return 1 end

    -- Sometimes the visible fill itself is the new tall object.
    if not BestRatio then
        local Parent = Meter.Parent
        if Parent and Parent:IsA("GuiObject") and Parent.AbsoluteSize.Y > Meter.AbsoluteSize.Y + 2 then
            BestRatio = math.clamp(Meter.AbsoluteSize.Y / math.max(1, Parent.AbsoluteSize.Y), 0, 1)
        end
    end

    return BestRatio
end

local function HoldUntilCastPower(TargetPower, Baseline, Started, Thread)
    local function Running()
        return IsCurrentRun() and State.AutoFish and State.AutoFishThread == Thread and Runtime.CastInputHeld
    end
    local Target = math.clamp((tonumber(TargetPower) or 85) / 100, 0.10, 1.00)
    local Meter = FindCastMeter(Baseline, 0.50, Running)

    if Meter then
        local Deadline = os.clock() + 1.65
        local LastRatio = nil
        local Previous = {}

        while os.clock() < Deadline and Running() do
            local Ratio = GetCastMeterRatio(Meter, Previous)
            if Ratio then
                Runtime.LastCastMeterRatio = Ratio
                LastRatio = Ratio
                if Ratio >= Target - 0.012 then
                    Runtime.LastCastMethod = string.format("meter release %.0f%%", Ratio * 100)
                    return true
                end
            end
            task.wait(0.012)
        end

        if LastRatio then
            Runtime.LastCastMethod = string.format("meter timeout %.0f%%", LastRatio * 100)
        end
    end

    -- Safe fallback for rare UI layouts where the meter isn't exposed as a normal GuiObject.
    local FallbackDeadline = os.clock() + 0.10 + 0.78 * Target
    while Running() and os.clock() < FallbackDeadline do
        task.wait(0.025)
    end
    if not Running() then return false end
    Runtime.LastCastMethod = "timed fallback"
    return false
end

local function GetLiveRodState()
    local Tool = GetEquippedTool()
    local Values = Tool and Tool:FindFirstChild("values")
    local StateValue = Values and Values:FindFirstChild("state")

    if StateValue and tonumber(StateValue.Value) then
        return tonumber(StateValue.Value)
    end

    local Rod = FishingRodController:GetRod()
    return Rod and tonumber(Rod.State) or nil
end

local function PerformLocalInputCast()
    local Target = GetTargetRod()

    if not Target or Target == "" or Target == "None" or Target == "No Rods" then
        Runtime.LastCastMethod = "No selected rod"
        Runtime.AutoFishPhase = "Waiting for rod"
        return false
    end

    if not IsRodEquipped(Target) then
        Runtime.AutoFishPhase = "Equipping rod"

        if not EquipRod(Target) then
            Runtime.LastCastMethod = "Equip module waiting"
            return false
        end
    end

    local Tool = FindRodTool(Target)

    if not Tool or Tool.Parent ~= LocalPlayer.Character then
        Runtime.LastCastMethod = "Rod tool unavailable"
        Runtime.AutoFishPhase = "Waiting for rod tool"
        return false
    end

    if UserInputService:GetFocusedTextBox() then
        Runtime.AutoFishPhase = "Waiting for text box"
        Runtime.LastCastMethod = "Cast paused while typing"
        return false
    end

    local Thread = State.AutoFishThread
    local function running()
        return IsCurrentRun() and State.AutoFish and State.AutoFishThread == Thread
    end
    -- If a manual throw is already active, let the existing SHAKE/reel loop handle it.
    local initialState = GetLiveRodState()
    if initialState and (initialState == RodState.Searching or initialState == RodState.Luring) then
        Runtime.CastStartedAt = os.clock()
        Runtime.AutoFishPhase = "Waiting for SHAKE"
        Runtime.LastCastMethod = "Rod already active"
        return true
    end
    Runtime.AutoFishPhase = "Casting"
    Runtime.LastCastMethod = "Cast remote"
    Runtime.ShakeClicks = 0
    Runtime.LastShakeClickAt = 0
    Runtime.SawShake = false
    Runtime.SawReel = false
    if not running() then return false end
    local invoked, invokeError = pcall(function()
        game:GetService("ReplicatedStorage"):WaitForChild("packages"):WaitForChild("Net"):WaitForChild("RF/FishingRod/Cast"):InvokeServer(100, true)
    end)
    if not running() then return false end
    if not invoked then
        warn("[Axonic Fisch] Cast remote failed:", invokeError)
        Runtime.CooldownUntil = os.clock() + .35
        Runtime.AutoFishPhase = "Cast remote failed"
        return false
    end
    Runtime.AutoFishPhase = "Checking throw"
    local deadline = os.clock() + 1.25
    local lastLive
    repeat
        if not running() then return false end
        local live = GetLiveRodState()
        lastLive = live
        local reel = ReelController.ActiveReel
        if GetShakeGui() or (reel and reel.active ~= false) or (live and live ~= RodState.Equipped and live ~= RodState.Casting and (live ~= initialState or live == RodState.Searching or live == RodState.Luring)) then
            Runtime.LastCast = os.clock()
            Runtime.CastStartedAt = Runtime.LastCast
            Runtime.AutoFishPhase = "Waiting for SHAKE"
            Runtime.LastCastMethod = "Cast remote"
            return true
        end
        task.wait(.05)
    until os.clock() >= deadline
    if lastLive == nil then
        Runtime.CastStartedAt = os.clock()
        Runtime.AutoFishPhase = "Waiting for SHAKE"
        Runtime.LastCastMethod = "Cast remote / unverified"
        return true
    end
    Runtime.CooldownUntil = os.clock() + .35
    Runtime.AutoFishPhase = "Throw not registered"
    Runtime.LastCastMethod = "Cast remote - retry"
    return false
end

local function ResetStuckCast(Reason)
    ReleaseCastInput()

    local LiveState = GetLiveRodState()

    -- If a bobber is actually out, one quick normal click retracts it.
    -- If the cast never registered and the rod is already Equipped, skip
    -- the extra click so we do not accidentally create a tiny throw.
    if LiveState and LiveState ~= RodState.Equipped then
        local X, Y = GetSafeWorldClickPosition()
        if X then
            SendLocalMouse(X, Y, true)
            task.wait(0.035)
            SendLocalMouse(X, Y, false)
        end
    end

    Runtime.CastStartedAt = 0
    Runtime.SawShake = false
    Runtime.SawReel = false
    Runtime.CooldownUntil = os.clock() + 0.55
    Runtime.AntiStuckRetries = Runtime.AntiStuckRetries + 1
    Runtime.AutoFishPhase = "Anti-stuck reset"
    Runtime.LastCastMethod = tostring(Reason or "No fishing progress") .. " - recasting"
end

local function AutoFishStep()
    local Now = os.clock()
    local Target = GetTargetRod()

    if not Target or Target == "" or Target == "None" or Target == "No Rods" then
        Runtime.AutoFishPhase = "No rod selected"
        Runtime.LastCastMethod = "Waiting for rod"
        return
    end

    if not IsRodEquipped(Target) then
        ReleaseCastInput()
        Runtime.AutoFishPhase = "Equipping rod"

        if EnsureRod() then
            Runtime.LastCastMethod = "Rod equipped through Fisch module"
        else
            Runtime.LastCastMethod = "Equip module waiting"
        end

        return
    end

    local Reel = ReelController.ActiveReel

    if Reel and Reel.active ~= false then
        ReleaseCastInput()
        Runtime.SawReel = true
        Runtime.AutoFishPhase = "Reeling"
        HandleReelAssist()
        return
    end

    if Runtime.SawReel then
        Runtime.SawReel = false
        Runtime.SawShake = false
        Runtime.CastStartedAt = 0
        Runtime.LastCatchAt = Now
        Runtime.CooldownUntil = Now + 0.85
        Runtime.AutoFishPhase = "Catch finished"
        Runtime.LastCastMethod = "Cycle complete"
        return
    end

    local ShakeGui = GetShakeGui()

    if ShakeGui then
        ReleaseCastInput()
        Runtime.SawShake = true
        Runtime.AutoFishPhase = "Shaking"
        ClickShakeButton()
        return
    end

    if Runtime.SawShake then
        -- SHAKE disappears before the reel controller becomes active.
        Runtime.AutoFishPhase = "Waiting for reel"

        if Now - Runtime.LastShakeVisibleAt < 3.5 then
            return
        end
    end

    if Now < Runtime.CooldownUntil then
        Runtime.AutoFishPhase = "Cooldown"
        return
    end

    if Runtime.CastStartedAt > 0 then
        local Elapsed = Now - Runtime.CastStartedAt
        local LiveState = GetLiveRodState()

        if State.AntiStuck then
            -- If the throw never actually entered Searching/Luring (for example
            -- the bobber landed on sand), retry quickly instead of waiting forever.
            if Elapsed >= 3.0
                and LiveState
                and (LiveState == RodState.Equipped or LiveState == RodState.Casting)
            then
                ResetStuckCast("Throw did not register")
                return
            end

            if Elapsed >= math.max(8, tonumber(State.AntiStuckSeconds) or 18) then
                ResetStuckCast("No SHAKE/reel progress")
                return
            end
        else
            if Elapsed >= 35 then
                Runtime.CastStartedAt = 0
                Runtime.SawShake = false
                Runtime.LastCastMethod = "Cast timed out - retrying"
            else
                Runtime.AutoFishPhase = Runtime.SawShake and "Waiting for reel" or "Waiting for SHAKE"
                return
            end
        end

        if Runtime.CastStartedAt > 0 then
            Runtime.AutoFishPhase = Runtime.SawShake and "Waiting for reel" or "Waiting for SHAKE"
            return
        end
    end

    PerformLocalInputCast()
end


local function setAutoFish(value)
    State.AutoFish = value
    State.AutoFishThread = State.AutoFishThread + 1
    local thread = State.AutoFishThread
    ReleaseCastInput()
    Runtime.LastRodState = nil
    Runtime.RodStateSince = os.clock()
    Runtime.LastCast = 0
    Runtime.CastAttempt = 0
    Runtime.CastPointOffset = 0
    Runtime.LastFastFinish = nil
    Runtime.AutoFishPhase = value and "Starting" or "Idle"
    Runtime.CastStartedAt = 0
    Runtime.CooldownUntil = 0
    Runtime.SawShake = false
    Runtime.SawReel = false
    Runtime.LastShakeClickAt = 0
    Runtime.ShakeClicks = 0
    if not value then
        RestoreMinigameSpeed()
        return
    end
    task.spawn(function()
        EnsureRod()
        while IsCurrentRun() and State.AutoFish and State.AutoFishThread == thread do
            local ok, err = pcall(AutoFishStep)
            if not ok then
                if State.AutoFishThread == thread then
                    ReleaseCastInput()
                    Runtime.AutoFishPhase = "Fishing error"
                    Runtime.LastCastMethod = tostring(err)
                end
                warn("[Axonic Fisch]", err)
            end
            task.wait(ok and .08 or .20)
        end
    end)
end

local function setAutoEquip(value)
    State.AutoEquipRod = value
    State.AutoEquipRodThread = State.AutoEquipRodThread + 1
    local thread = State.AutoEquipRodThread
    if not value then return end
    task.spawn(function()
        while IsCurrentRun() and State.AutoEquipRod and State.AutoEquipRodThread == thread do
            local target = GetTargetRod()
            if target and target ~= "" and target ~= "None" and not IsRodEquipped(target) then
                pcall(EquipRod, target)
            end
            task.wait(.45)
        end
    end)
end

local function make(class, props, parent)
    local obj = Instance.new(class)
    for k, v in pairs(props) do obj[k] = v end
    obj.Parent = parent
    return obj
end

local function connect(signal, callback)
    local c = signal:Connect(callback)
    table.insert(Connections, c)
    return c
end

-- Anti-AFK: only while auto fishing is active
local function AntiAfkPulse()
    if not VirtualUser or not IsCurrentRun() or not State.AutoFish then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
end

connect(LocalPlayer.Idled, AntiAfkPulse)

-- Bar size adjuster: adds to the reel's "barSize" modifier, tracking what was already added per reel
local BarBoost = {Reel = nil, Applied = 0}
connect(RunService.Heartbeat, function()
    if not IsCurrentRun() then return end
    local reel = ReelController.ActiveReel
    if not reel or reel.active == false then return end

    local modifiers = reel._active_modifiers
    if not (modifiers and modifiers.barSize) then return end

    if BarBoost.Reel ~= reel then
        BarBoost.Reel = reel
        BarBoost.Applied = 0
    end

    local wanted = math.clamp(tonumber(State.BarSizeBonus) or 0, 0, 1)
    local difference = wanted - BarBoost.Applied
    if math.abs(difference) > 1e-4 then
        local ok = pcall(reel.AddModifier, reel, "barSize", "add", difference)
        if ok then BarBoost.Applied = wanted end
    end
end)

task.spawn(function()
    while IsCurrentRun() do
        task.wait(60)
        AntiAfkPulse()
    end
end)

local theme = {
    Window = Color3.fromRGB(13, 13, 15),
    Header = Color3.fromRGB(17, 17, 20),
    Card = Color3.fromRGB(20, 20, 24),
    Button = Color3.fromRGB(22, 22, 26),
    Hover = Color3.fromRGB(29, 30, 35),
    Border = Color3.fromRGB(40, 41, 47),
    BorderBright = Color3.fromRGB(64, 66, 75),
    Text = Color3.fromRGB(242, 243, 246),
    Muted = Color3.fromRGB(156, 158, 167),
    Faint = Color3.fromRGB(98, 100, 109),
    Active = Color3.fromRGB(118, 121, 136),
}

local function round(obj, n)
    make("UICorner", {CornerRadius = UDim.new(0, n)}, obj)
end
local function outline(obj, color, transparency)
    make("UIStroke", {Color = color or theme.Border, Thickness = 1, Transparency = transparency or .27}, obj)
end
local function label(parent, text, x, y, w, h, size, color, font)
    return make("TextLabel", {
        Position = UDim2.fromOffset(x,y), Size = UDim2.fromOffset(w,h),
        BackgroundTransparency = 1, Text = text, TextSize = size,
        TextColor3 = color or theme.Text, Font = font or Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, parent)
end
local function button(parent, text, x, y, w, h)
    local b = make("TextButton", {
        Position = UDim2.fromOffset(x,y), Size = UDim2.fromOffset(w,h),
        BackgroundColor3 = theme.Button, BorderSizePixel = 0, AutoButtonColor = false,
        Text = text, Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.Text,
    }, parent)
    round(b,3)
    outline(b)
    b.MouseEnter:Connect(function() b.BackgroundColor3 = theme.Hover end)
    b.MouseLeave:Connect(function() b.BackgroundColor3 = theme.Button end)
    return b
end

local function startupScale(viewport)
    return math.min(1, math.max(.12, math.min((viewport.X-48)/1226, (viewport.Y-32)/455)))
end

local function recordBreakerModule()
    local CONFIG = {
        PressKey = Enum.KeyCode.F,   -- F is hardcoded in the module's input table, independent of the keybind setting
        LeadSeconds = 0.03,          -- UNCALIBRATED: input injection latency compensation
        StallSeconds = 0.25,         -- notch frozen this long => no active check
        SearchInterval = 0.5,
        HoldSeconds = 0.03,          -- key down duration (module reacts on InputState.Begin only)
        FallbackCritWindowDeg = nil, -- UNSET: if the crit gradient scale cannot be read, nothing fires
        Debug = true,
    }

    local playerGui = LocalPlayer:WaitForChild("PlayerGui")

    local function log(...)
        if CONFIG.Debug then print("[RB-AutoCrit]", ...) end
    end

    local function wrap180(angle)
        return (angle + 180) % 360 - 180
    end

    local function findDisc()
        for _, inst in ipairs(playerGui:GetDescendants()) do
            if inst.Name == "disc" and inst:IsA("GuiObject")
                and inst:FindFirstChild("notch") and inst:FindFirstChild("highlightv2") then
                return inst
            end
        end
        return nil
    end

    local function readCritWindowDeg(highlight)
        local crit = highlight:FindFirstChild("crit")
        local gradient = crit and crit:FindFirstChild("UIGradient")
        if not gradient then return CONFIG.FallbackCritWindowDeg end
        local ok, scale = pcall(function() return gradient.Scale end)
        if not ok then return CONFIG.FallbackCritWindowDeg end
        if typeof(scale) == "number" then
            return scale * 360
        elseif typeof(scale) == "Vector2" then
            return scale.X * 360
        end
        return CONFIG.FallbackCritWindowDeg
    end

    local keyIsDown = false

    local function releaseKey()
        if keyIsDown then
            keyIsDown = false
            pcall(function()
                VirtualInputManager:SendKeyEvent(false, CONFIG.PressKey, false, game)
            end)
        end
    end

    local function pressKey()
        if keyIsDown then return end
        keyIsDown = true
        local ok = pcall(function()
            VirtualInputManager:SendKeyEvent(true, CONFIG.PressKey, false, game)
        end)
        if not ok then
            keyIsDown = false
            return
        end
        task.delay(CONFIG.HoldSeconds, releaseKey)
    end

    local disc, notch, highlight
    local nextSearch = 0
    local lastRotation, lastChangeClock, speedDegPerSec = nil, 0, nil
    local fired, warnedWindow = false, false

    local function resetTracking()
        lastRotation, speedDegPerSec, fired = nil, nil, false
    end

    local function step(dt)
        if not IsCurrentRun() or not State.RecordBreaker then return end

        local now = os.clock()

        if not (disc and disc.Parent and notch and notch.Parent and highlight and highlight.Parent) then
            disc, notch, highlight = nil, nil, nil
            resetTracking()
            if now < nextSearch then return end
            nextSearch = now + CONFIG.SearchInterval
            disc = findDisc()
            if not disc then return end
            notch = disc.notch
            highlight = disc.highlightv2
            log("disc found:", disc:GetFullName())
        end

        local rotation = notch.Rotation % 360

        if lastRotation == nil then
            lastRotation = rotation
            lastChangeClock = now
            return
        end

        if rotation ~= lastRotation then
            local delta = wrap180(rotation - lastRotation)
            local elapsed = now - lastChangeClock
            if delta <= 0 or delta > 90 or elapsed <= 0 then
                fired = false
                speedDegPerSec = nil
            else
                speedDegPerSec = delta / elapsed
            end
            lastRotation = rotation
            lastChangeClock = now
        end

        if (now - lastChangeClock) > CONFIG.StallSeconds then
            fired = false
            speedDegPerSec = nil
            return
        end

        if fired or not speedDegPerSec then return end

        local critWindow = readCritWindowDeg(highlight)
        if not critWindow or critWindow <= 0 then
            if not warnedWindow then
                warnedWindow = true
                warn("[RB-AutoCrit] crit window not readable from highlightv2.crit.UIGradient.Scale; not firing. Set CONFIG.FallbackCritWindowDeg.")
            end
            return
        end

        local target = highlight.Rotation % 360
        local predicted = rotation + speedDegPerSec * CONFIG.LeadSeconds
        local remaining = wrap180(target - predicted)
        local halfWindow = critWindow / 2
        local halfFrameStep = speedDegPerSec * dt * 0.5

        if remaining <= halfFrameStep and remaining >= -halfWindow then
            fired = true
            pressKey()
            log(("fired: target=%.1f notch=%.1f speed=%.1f deg/s remaining=%.2f critWindow=%.2f"):format(
                target, rotation, speedDegPerSec, remaining, critWindow))
            if speedDegPerSec * dt > critWindow then
                log("warning: notch moves more than the crit window per frame; crits will be luck-dependent")
            end
        end
    end

    local stepConnection
    RecordBreakerSet = function(value)
        value = value and true or false
        State.RecordBreaker = value
        if value then
            if not VirtualInputManager then
                warn("[RB-AutoCrit] VirtualInputManager unavailable; the F key cannot be sent.")
            end
            if not stepConnection then
                stepConnection = connect(RunService.RenderStepped, step)
            end
        else
            if stepConnection then
                stepConnection:Disconnect()
                stepConnection = nil
            end
            releaseKey()
            resetTracking()
            disc, notch, highlight = nil, nil, nil
        end
    end
end

local function roamingWindow()
    local RED = Color3.fromRGB(255, 60, 60)
    local REFRESH_SECONDS = 5
    local PANEL_W, PANEL_H = 300, 340
    local selected, selectedCategory, highlight
    local refreshAcc = 0

    local function getFolder()
        local active = workspace:FindFirstChild("active")
        return active and active:FindFirstChild("roamingFish")
    end

    local function getOrigin()
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if root then return root.Position end
        local camera = workspace.CurrentCamera
        return camera and camera.CFrame.Position
    end

    local function isFinite(v)
        return v.X == v.X and v.Y == v.Y and v.Z == v.Z
            and math.abs(v.X) < 1e7 and math.abs(v.Y) < 1e7 and math.abs(v.Z) < 1e7
    end

    local function getPosition(inst)
        local part
        if inst:IsA("BasePart") then
            part = inst
        elseif inst:IsA("Model") then
            part = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
            if part then
                local ok, cf = pcall(inst.GetPivot, inst)
                if ok and isFinite(cf.Position) then return cf.Position end
            end
        else
            part = inst:FindFirstChildWhichIsA("BasePart", true)
        end
        if part and isFinite(part.Position) then return part.Position end
        return nil
    end

    local function snapshot()
        local folder = getFolder()
        if not folder then return nil end
        local origin = getOrigin()
        local categories = {}
        for _, category in ipairs(folder:GetChildren()) do
            local entries = {}
            for _, fish in ipairs(category:GetChildren()) do
                local position = getPosition(fish)
                table.insert(entries, {
                    Instance = fish,
                    Name = fish.Name,
                    Distance = (position and origin) and (position - origin).Magnitude or math.huge,
                })
            end
            if #entries > 0 then
                table.sort(entries, function(a, b)
                    if a.Distance ~= b.Distance then return a.Distance < b.Distance end
                    return a.Name < b.Name
                end)
                table.insert(categories, {Name = category.Name, Fish = entries})
            end
        end
        table.sort(categories, function(a, b) return a.Name < b.Name end)
        return categories
    end

    -- Overlay (line + arrow head + label), separate from the list window
    local parent = LocalPlayer:WaitForChild("PlayerGui")
    local oldOverlay = parent:FindFirstChild("AxonicFischRoamingOverlay")
    if oldOverlay then oldOverlay:Destroy() end
    local oldWindow = parent:FindFirstChild("AxonicFischRoaming")
    if oldWindow then oldWindow:Destroy() end

    local overlay = make("ScreenGui", {Name = "AxonicFischRoamingOverlay", IgnoreGuiInset = true,
        ResetOnSpawn = false, DisplayOrder = 101, ZIndexBehavior = Enum.ZIndexBehavior.Sibling}, parent)
    RoamingOverlay = overlay
    local function redFrame(w, h)
        return make("Frame", {AnchorPoint = Vector2.new(.5, .5), Size = UDim2.fromOffset(w, h),
            BackgroundColor3 = RED, BorderSizePixel = 0, Visible = false}, overlay)
    end
    local line = redFrame(10, 2)
    local armA = redFrame(16, 3)
    local armB = redFrame(16, 3)
    armA.AnchorPoint, armB.AnchorPoint = Vector2.new(0, .5), Vector2.new(0, .5)
    local tag = make("TextLabel", {AnchorPoint = Vector2.new(.5, .5), Size = UDim2.fromOffset(220, 16),
        BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = RED,
        TextStrokeTransparency = .35, Text = "", Visible = false}, overlay)

    local function hideOverlay()
        line.Visible, armA.Visible, armB.Visible, tag.Visible = false, false, false, false
    end

    local function clearSelection()
        selected, selectedCategory = nil, nil
        if highlight then highlight:Destroy(); highlight = nil end
        hideOverlay()
    end

    local function teleportTo(inst)
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        local position = getPosition(inst)
        if not root or not position or (humanoid and humanoid.Health <= 0) then return false end
        local rotation = root.CFrame - root.CFrame.Position
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        root.CFrame = CFrame.new(position + Vector3.new(0, 5, 0)) * rotation
        return true
    end

    local function select(inst, categoryName)
        clearSelection()
        selected, selectedCategory = inst, categoryName
        local adornee = ((inst:IsA("Model") or inst:IsA("BasePart")) and inst)
            or inst:FindFirstChildWhichIsA("BasePart", true)
        local camera = workspace.CurrentCamera
        if adornee and camera then
            local ok, created = pcall(function()
                local h = Instance.new("Highlight")
                h.FillColor, h.OutlineColor = RED, RED
                h.FillTransparency, h.OutlineTransparency = .35, 0
                h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                h.Adornee = adornee
                h.Parent = camera
                return h
            end)
            if ok then highlight = created end
        end
    end

    local function updateOverlay()
        if not selected then return end
        local camera = workspace.CurrentCamera
        if not selected:IsDescendantOf(workspace) or not camera then
            clearSelection()
            return
        end
        local position = getPosition(selected)
        if not position then hideOverlay(); return end

        local viewport = camera.ViewportSize
        local center = viewport / 2
        local p = camera:WorldToViewportPoint(position)
        local v = Vector2.new(p.X, p.Y)
        if v.X ~= v.X or v.Y ~= v.Y then hideOverlay(); return end
        if p.Z <= 0 then v = center - (v - center) end

        local dir = v - center
        if dir.Magnitude < 1 then dir = Vector2.new(0, 1) end
        local margin = 40
        local sx = (center.X - margin) / math.max(1, math.abs(dir.X))
        local sy = (center.Y - margin) / math.max(1, math.abs(dir.Y))
        local k = (p.Z <= 0) and math.min(sx, sy) or math.min(1, sx, sy)
        local tip = center + dir * k

        local delta = tip - center
        local length = delta.Magnitude
        local angle = math.deg(math.atan2(delta.Y, delta.X))

        line.Visible = length > 24
        if line.Visible then
            local mid = center + delta / 2
            line.Position = UDim2.fromOffset(mid.X, mid.Y)
            line.Size = UDim2.fromOffset(length, 2)
            line.Rotation = angle
        end
        for i, arm in ipairs({armA, armB}) do
            arm.Position = UDim2.fromOffset(tip.X, tip.Y)
            arm.Rotation = angle + 180 + (i == 1 and 28 or -28)
            arm.Visible = true
        end

        local origin = getOrigin()
        local studs = origin and math.floor((position - origin).Magnitude + .5)
        tag.Text = selected.Name .. " [" .. tostring(selectedCategory) .. "]" .. (studs and ("  " .. studs .. " studs") or "")
        tag.Position = UDim2.fromOffset(math.clamp(tip.X, 110, math.max(110, viewport.X - 110)),
            math.clamp(tip.Y - 18, 12, math.max(12, viewport.Y - 12)))
        tag.Visible = true
    end
    connect(RunService.RenderStepped, updateOverlay)

    -- List window
    local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
    local gui = make("ScreenGui", {Name = "AxonicFischRoaming", IgnoreGuiInset = true, ResetOnSpawn = false,
        DisplayOrder = 103, Enabled = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling}, parent)
    RoamingGui = gui
    local panel = make("Frame", {Position = UDim2.fromOffset(math.max(0, viewport.X - PANEL_W - 16), 60),
        Size = UDim2.fromOffset(PANEL_W, PANEL_H), BackgroundColor3 = theme.Window, BorderSizePixel = 0}, gui)
    round(panel, 7)
    outline(panel, theme.BorderBright)
    local header = make("Frame", {Size = UDim2.new(1, 0, 0, 44), BackgroundColor3 = theme.Header, BorderSizePixel = 0}, panel)
    round(header, 7)
    make("Frame", {Position = UDim2.fromOffset(0, 7), Size = UDim2.new(1, 0, 1, -7), BackgroundColor3 = theme.Header, BorderSizePixel = 0}, header)
    make("Frame", {Position = UDim2.new(0, 0, 1, -1), Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = theme.Border, BorderSizePixel = 0}, header)
    label(header, "Roaming Fish", 15, 5, 220, 20, 15, theme.Text, Enum.Font.GothamBold)
    label(header, "workspace.active.roamingFish", 15, 25, 225, 13, 10, theme.Muted)
    local close = button(header, "×", 262, 9, 27, 27)
    close.Activated:Connect(function() gui.Enabled = false end)
    local dragHandle = make("TextButton", {Size = UDim2.new(1, -48, 1, 0), BackgroundTransparency = 1, Text = "", Active = true}, header)

    local dragStart, startPos, dragTouch
    dragHandle.InputBegan:Connect(function(input)
        local kind = input.UserInputType
        if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
        dragStart, startPos = input.Position, panel.Position
        dragTouch = kind == Enum.UserInputType.Touch and input or nil
    end)
    connect(UIS.InputChanged, function(input)
        if not dragStart or (input.UserInputType ~= Enum.UserInputType.MouseMovement and input ~= dragTouch) then return end
        local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
        if not vp then return end
        local d = input.Position - dragStart
        panel.Position = UDim2.fromOffset(
            math.clamp(startPos.X.Offset + d.X, 0, math.max(0, vp.X - PANEL_W)),
            math.clamp(startPos.Y.Offset + d.Y, 0, math.max(0, vp.Y - 44)))
    end)
    connect(UIS.InputEnded, function(input)
        if input == dragTouch or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragStart, dragTouch = nil, nil
        end
    end)

    local status = label(panel, "", 15, 52, 190, 20, 10, theme.Muted)
    status.TextTruncate = Enum.TextTruncate.AtEnd
    local refreshButton = button(panel, "REFRESH", 215, 52, 70, 20)
    refreshButton.TextSize = 10
    local list = make("ScrollingFrame", {Position = UDim2.fromOffset(12, 80), Size = UDim2.fromOffset(PANEL_W - 24, PANEL_H - 92),
        BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, ScrollBarImageColor3 = theme.BorderBright,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y}, panel)
    make("UIListLayout", {SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4)}, list)

    local function rebuild()
        refreshAcc = 0
        local categories = snapshot()
        local canvas = list.CanvasPosition
        for _, child in ipairs(list:GetChildren()) do
            if not child:IsA("UIListLayout") then child:Destroy() end
        end

        if selected and not selected:IsDescendantOf(workspace) then clearSelection() end

        if not categories then
            status.Text = "roamingFish folder not found"
            return
        end

        local order, total = 0, 0
        for _, category in ipairs(categories) do
            order = order + 1
            local header = label(list, string.upper(category.Name) .. "  (" .. #category.Fish .. ")", 0, 0, PANEL_W - 40, 18, 10, theme.Faint, Enum.Font.GothamBold)
            header.LayoutOrder = order
            for _, entry in ipairs(category.Fish) do
                total = total + 1
                order = order + 1
                local isSelected = selected == entry.Instance
                local row = make("TextButton", {Size = UDim2.new(1, -8, 0, 26), LayoutOrder = order, Text = "",
                    AutoButtonColor = false, BorderSizePixel = 0,
                    BackgroundColor3 = isSelected and Color3.fromRGB(70, 20, 22) or theme.Button}, list)
                round(row, 3)
                outline(row, isSelected and RED or theme.Border, isSelected and 0 or nil)
                label(row, entry.Name, 8, 0, 160, 26, 12, isSelected and RED or theme.Text, Enum.Font.GothamMedium).TextTruncate = Enum.TextTruncate.AtEnd
                local dist = label(row, entry.Distance == math.huge and "?" or (math.floor(entry.Distance + .5) .. " studs"),
                    160, 0, 92, 26, 11, theme.Muted)
                dist.TextXAlignment = Enum.TextXAlignment.Right
                row.MouseEnter:Connect(function()
                    if selected ~= entry.Instance then row.BackgroundColor3 = theme.Hover end
                end)
                row.MouseLeave:Connect(function()
                    if selected ~= entry.Instance then row.BackgroundColor3 = theme.Button end
                end)
                row.Activated:Connect(function()
                    if selected == entry.Instance then
                        clearSelection()
                    else
                        select(entry.Instance, category.Name)
                        pcall(teleportTo, entry.Instance)
                    end
                    rebuild()
                end)
            end
        end

        status.Text = total == 0 and "No roaming fish right now" or (total .. " fish  |  updates every " .. REFRESH_SECONDS .. "s")
        list.CanvasPosition = canvas
    end

    refreshButton.Activated:Connect(rebuild)
    connect(RunService.Heartbeat, function(dt)
        if not gui.Enabled then return end
        refreshAcc = refreshAcc + dt
        if refreshAcc >= REFRESH_SECONDS then rebuild() end
    end)

    RoamingToggle = function()
        gui.Enabled = not gui.Enabled
        if gui.Enabled then rebuild() end
    end
    RoamingCleanup = clearSelection
end

local function mainWindow()
    local parent = LocalPlayer:WaitForChild("PlayerGui")
    local old = parent:FindFirstChild("AxonicFischOpenSource")
    if old then old:Destroy() end
    local gui = make("ScreenGui", {Name = "AxonicFischOpenSource", IgnoreGuiInset = true,
        ResetOnSpawn = false, DisplayOrder = 102, ZIndexBehavior = Enum.ZIndexBehavior.Sibling}, parent)
    MainGui = gui
    local panel = make("Frame", {
        AnchorPoint = Vector2.new(.5,.5), Position = UDim2.new(0,176,.5,0),
        Size = UDim2.fromOffset(320, 424), BackgroundColor3 = theme.Window, BorderSizePixel = 0,
    }, gui)
    round(panel,7)
    outline(panel,theme.BorderBright)
    local scale = make("UIScale", {Scale = 1}, panel)
    local header = make("Frame", {Size = UDim2.new(1,0,0,49), BackgroundColor3 = theme.Header, BorderSizePixel = 0}, panel)
    round(header,7)
    make("Frame", {Position=UDim2.fromOffset(0,7), Size=UDim2.new(1,0,1,-7), BackgroundColor3=theme.Header, BorderSizePixel=0},header)
    make("Frame", {Position=UDim2.new(0,0,1,-1),Size=UDim2.new(1,0,0,1),BackgroundColor3=theme.Border,BorderSizePixel=0},header)
    label(header,"Axonic",15,6,220,20,15,theme.Text,Enum.Font.GothamBold)
    label(header,"FISCH  /  Open Source",15,26,225,13,10,theme.Muted)
    local close = button(header,"×",280,11,27,27)
    close.Activated:Connect(function() gui.Enabled = false end)
    local dragHandle = make("TextButton", {Size=UDim2.new(1,-48,1,0), BackgroundTransparency=1, Text="", Active=true}, header)
    local dragStart, startPosition, touchInput
    dragHandle.InputBegan:Connect(function(input)
        local kind = input.UserInputType
        if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
        dragStart, startPosition = input.Position, panel.AbsolutePosition + panel.AbsoluteSize/2
        touchInput = kind == Enum.UserInputType.Touch and input or nil
    end)
    local sliderInput, activeSlide
    local function row(y,h)
        local f = make("Frame", {Position=UDim2.fromOffset(15,y),Size=UDim2.fromOffset(290,h),BackgroundColor3=theme.Card,BorderSizePixel=0},panel)
        round(f,3)
        outline(f)
        return f
    end
    label(panel,"AUTO FISHING",15,58,250,13,10,theme.Faint,Enum.Font.GothamBold)
    local function toggle(y,name,field,callback)
        local f = row(y,34)
        label(f,name,12,0,220,34,12,theme.Text,Enum.Font.GothamMedium)
        local switch = make("TextButton", {Position=UDim2.fromOffset(243,8),Size=UDim2.fromOffset(35,18),BackgroundColor3=theme.Button,Text="",AutoButtonColor=false,BorderSizePixel=0},f)
        round(switch,9)
        outline(switch,theme.BorderBright)
        local dot = make("Frame", {Position=UDim2.fromOffset(3,3),Size=UDim2.fromOffset(12,12),BackgroundColor3=theme.Muted,BorderSizePixel=0},switch)
        round(dot,6)
        switch.Activated:Connect(function()
            callback(not State[field])
            switch.BackgroundColor3 = State[field] and theme.Active or theme.Button
            dot.BackgroundColor3 = State[field] and theme.Text or theme.Muted
            dot.Position = UDim2.fromOffset(State[field] and 20 or 3,3)
        end)
    end
    toggle(78,"Auto Fish","AutoFish",setAutoFish)
    local speed = row(118,34)
    label(speed,"Catch Speed",12,0,140,34,12)
    local choice = button(speed,State.CatchSpeed,166,5,112,24)
    local menu = make("Frame", {Position=UDim2.fromOffset(181,149),Size=UDim2.fromOffset(112,102),BackgroundColor3=theme.Window,BorderSizePixel=0,Visible=false,ZIndex=20},panel)
    round(menu,4)
    outline(menu,theme.BorderBright)
    for i, name in ipairs({"Adaptive","Fast","Instant","Closet Fast"}) do
        local item = button(menu,name,3,3+(i-1)*24,106,23)
        item.ZIndex=21
        item.Activated:Connect(function()
            State.CatchSpeed = name
            choice.Text = name
            menu.Visible = false
        end)
    end
    choice.Activated:Connect(function() menu.Visible = not menu.Visible end)
    local power = row(158,53)
    label(power,"Cast Power",12,2,220,21,12)
    local number = label(power,tostring(State.CastPower),238,2,40,21,12,theme.Muted,Enum.Font.GothamMedium)
    number.TextXAlignment = Enum.TextXAlignment.Right
    local track = make("TextButton", {Position=UDim2.fromOffset(12,27),Size=UDim2.fromOffset(266,19),BackgroundTransparency=1,Text="",AutoButtonColor=false},power)
    local bar = make("Frame",{Position=UDim2.new(0,0,.5,-2),Size=UDim2.new(1,0,0,4),BackgroundColor3=theme.Border,BorderSizePixel=0},track)
    round(bar,2)
    local fill = make("Frame",{Size=UDim2.fromScale((State.CastPower-10)/90,1),BackgroundColor3=theme.Active,BorderSizePixel=0},bar)
    round(fill,2)
    local thumb = make("Frame",{AnchorPoint=Vector2.new(.5,.5),Position=UDim2.fromScale((State.CastPower-10)/90,.5),Size=UDim2.fromOffset(10,10),BackgroundColor3=theme.Text,BorderSizePixel=0},bar)
    round(thumb,5)
    local function slide(x)
        local alpha = math.clamp((x-track.AbsolutePosition.X)/math.max(1,track.AbsoluteSize.X),0,1)
        State.CastPower = math.floor(10+alpha*90+.5)
        local a = (State.CastPower-10)/90
        number.Text=tostring(State.CastPower)
        fill.Size=UDim2.fromScale(a,1)
        thumb.Position=UDim2.fromScale(a,.5)
    end
    track.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            sliderInput = input
            activeSlide = slide
            slide(input.Position.X)
        end
    end)
    toggle(217,"Auto Equip Rod","AutoEquipRod",setAutoEquip)
    local roam = row(257,34)
    label(roam,"Roaming Fish",12,0,170,34,12,theme.Text,Enum.Font.GothamMedium)
    local roamButton = button(roam,"OPEN",198,5,80,24)
    roamButton.Activated:Connect(function()
        if RoamingToggle then RoamingToggle() end
    end)
    local barRow = row(297,53)
    label(barRow,"Bar Size Adjuster",12,2,200,21,12)
    local barNumber = label(barRow,string.format("%.2f",State.BarSizeBonus),218,2,60,21,12,theme.Muted,Enum.Font.GothamMedium)
    barNumber.TextXAlignment = Enum.TextXAlignment.Right
    local barTrack = make("TextButton", {Position=UDim2.fromOffset(12,27),Size=UDim2.fromOffset(266,19),BackgroundTransparency=1,Text="",AutoButtonColor=false},barRow)
    local barBar = make("Frame",{Position=UDim2.new(0,0,.5,-2),Size=UDim2.new(1,0,0,4),BackgroundColor3=theme.Border,BorderSizePixel=0},barTrack)
    round(barBar,2)
    local barFill = make("Frame",{Size=UDim2.fromScale(State.BarSizeBonus,1),BackgroundColor3=theme.Active,BorderSizePixel=0},barBar)
    round(barFill,2)
    local barThumb = make("Frame",{AnchorPoint=Vector2.new(.5,.5),Position=UDim2.fromScale(State.BarSizeBonus,.5),Size=UDim2.fromOffset(10,10),BackgroundColor3=theme.Text,BorderSizePixel=0},barBar)
    round(barThumb,5)
    local function slideBar(x)
        local alpha = math.clamp((x-barTrack.AbsolutePosition.X)/math.max(1,barTrack.AbsoluteSize.X),0,1)
        State.BarSizeBonus = math.floor(alpha*100+.5)/100
        barNumber.Text = string.format("%.2f",State.BarSizeBonus)
        barFill.Size = UDim2.fromScale(State.BarSizeBonus,1)
        barThumb.Position = UDim2.fromScale(State.BarSizeBonus,.5)
    end
    barTrack.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            sliderInput = input
            activeSlide = slideBar
            slideBar(input.Position.X)
        end
    end)
    toggle(357,"Record Breaker Minigame","RecordBreaker",function(value)
        if RecordBreakerSet then RecordBreakerSet(value) else State.RecordBreaker = false end
    end)
    local status = label(panel,"Ready",15,397,290,19,10,theme.Muted)
    status.TextTruncate = Enum.TextTruncate.AtEnd
    local statusElapsed = 0
    connect(RunService.Heartbeat, function(dt)
        statusElapsed = statusElapsed + dt
        if statusElapsed < .125 then return end
        statusElapsed = 0
        local value = State.AutoFish and (Runtime.AutoFishPhase .. " | " .. Runtime.LastCastMethod) or "Ready"
        if status.Text ~= value then status.Text = value end
    end)
    connect(UIS.InputChanged,function(input)
        if sliderInput and (input == sliderInput or (sliderInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)) then
            if activeSlide then activeSlide(input.Position.X) end
        end
        if not dragStart or (input.UserInputType ~= Enum.UserInputType.MouseMovement and input ~= touchInput) then return end
        local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
        if not viewport then return end
        local delta = input.Position-dragStart
        local half = panel.AbsoluteSize/2
        panel.Position = UDim2.fromOffset(math.clamp(startPosition.X+delta.X,math.min(half.X,viewport.X/2),math.max(viewport.X-half.X,viewport.X/2)),math.clamp(startPosition.Y+delta.Y,math.min(half.Y,viewport.Y/2),math.max(viewport.Y-half.Y,viewport.Y/2)))
    end)
    connect(UIS.InputEnded,function(input)
        if input == sliderInput or input.UserInputType == Enum.UserInputType.MouseButton1 then sliderInput=nil end
        if input == touchInput or input.UserInputType == Enum.UserInputType.MouseButton1 then dragStart=nil; touchInput=nil end
    end)
    connect(UIS.InputBegan,function(input,processed)
        if not processed and input.KeyCode == Enum.KeyCode.RightShift then gui.Enabled = not gui.Enabled end
    end)
    local previous
    local function fit()
        local camera = workspace.CurrentCamera
        local viewport = camera and camera.ViewportSize
        if not viewport or viewport == previous then return end
        local first = previous == nil
        previous = viewport
        scale.Scale = startupScale(viewport)
        if first then
            panel.Position = UDim2.new(0,16+160*scale.Scale,.5,0)
        end
        local half = Vector2.new(160,212)*scale.Scale
        local x = viewport.X*panel.Position.X.Scale+panel.Position.X.Offset
        local y = viewport.Y*panel.Position.Y.Scale+panel.Position.Y.Offset
        panel.Position = UDim2.fromOffset(math.clamp(x,math.min(half.X+6,viewport.X/2),math.max(viewport.X-half.X-6,viewport.X/2)),math.clamp(y,math.min(half.Y+6,viewport.Y/2),math.max(viewport.Y-half.Y-6,viewport.Y/2)))
    end
    fit()
    connect(RunService.RenderStepped,fit)
end

local function popup()
    local parent = LocalPlayer:WaitForChild("PlayerGui")
    local old = parent:FindFirstChild("AxonicFischDiscord")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "AxonicFischDiscord"
    gui.IgnoreGuiInset = true
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 100
    gui.Parent = parent
    Gui = gui

    local width, height = 360, 372

    local panel = make("Frame", {
        AnchorPoint = Vector2.new(1, .5),
        Position = UDim2.new(1, -14, .5, 0),
        Size = UDim2.fromOffset(width, height),
        BackgroundColor3 = theme.Window,
        BorderSizePixel = 0,
        ClipsDescendants = true
    }, gui)
    round(panel, 7)
    outline(panel, theme.BorderBright, .34)

    local scale = make("UIScale", {Scale = 1}, panel)

    local header = make("Frame", {
        Size = UDim2.new(1, 0, 0, 49),
        BackgroundColor3 = theme.Header,
        BorderSizePixel = 0
    }, panel)

    round(header, 7)

    make("Frame", {
        Position = UDim2.fromOffset(0, 7),
        Size = UDim2.new(1, 0, 1, -7),
        BackgroundColor3 = theme.Header,
        BorderSizePixel = 0
    }, header)

    make("Frame", {
        Position = UDim2.new(0, 0, 1, -1),
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = theme.Border,
        BorderSizePixel = 0
    }, header)

    label(header, "Axonic", 15, 6, 220, 20, 15, theme.Text, Enum.Font.GothamBold)
    label(header, "FISCH  /  Open Source", 15, 26, 225, 13, 10, theme.Muted)

    local dragHandle = make("TextButton", {
        Size = UDim2.new(1, -48, 1, 0),
        BackgroundTransparency = 1,
        Text = "",
        Active = true,
        AutoButtonColor = false,
        ZIndex = 2
    }, header)

    local close = make("TextButton", {
        Position = UDim2.new(1, -40, 0, 11),
        Size = UDim2.fromOffset(27, 27),
        BackgroundColor3 = theme.Button,
        Text = "×",
        TextSize = 15,
        Font = Enum.Font.GothamMedium,
        TextColor3 = theme.Muted,
        AutoButtonColor = false,
        BorderSizePixel = 0,
        ZIndex = 3
    }, header)
    round(close, 3)
    outline(close, theme.Border, .3)

    local popupConnections = {}

    local function popupConnect(signal, callback)
        local c = signal:Connect(callback)
        table.insert(popupConnections, c)
        return c
    end

    local function closePopup()
        for _, c in ipairs(popupConnections) do
            c:Disconnect()
        end
        table.clear(popupConnections)
        if gui.Parent then gui:Destroy() end
        if Gui == gui then Gui = nil end
        if ClosePopup == closePopup then ClosePopup = nil end
    end
    ClosePopup = closePopup

    close.MouseEnter:Connect(function()
        close.BackgroundColor3 = theme.Hover
    end)

    close.MouseLeave:Connect(function()
        close.BackgroundColor3 = theme.Button
    end)

    close.Activated:Connect(closePopup)

    local dragging = false
    local dragStart, startPosition, touchInput

    dragHandle.InputBegan:Connect(function(input)
        local kind = input.UserInputType
        if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end

        dragging = true
        dragStart = input.Position
        startPosition = panel.Position
        touchInput = kind == Enum.UserInputType.Touch and input or nil
    end)

    popupConnect(UIS.InputChanged, function(input)
        if not dragging or not panel.Parent then return end
        if input.UserInputType ~= Enum.UserInputType.MouseMovement and input ~= touchInput then return end

        local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
        if not viewport then return end

        local delta = input.Position - dragStart
        local hw, hh = panel.AbsoluteSize.X * .5, panel.AbsoluteSize.Y * .5
        local x = viewport.X * startPosition.X.Scale + startPosition.X.Offset + delta.X
        local y = viewport.Y * startPosition.Y.Scale + startPosition.Y.Offset + delta.Y

        panel.Position = UDim2.fromOffset(
            math.clamp(x, math.min(panel.AbsoluteSize.X + 8, viewport.X * .5), math.max(panel.AbsoluteSize.X + 8, viewport.X - 8)),
            math.clamp(y, math.min(hh + 8, viewport.Y * .5), math.max(viewport.Y - hh - 8, viewport.Y * .5))
        )
    end)

    popupConnect(UIS.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input == touchInput then
            dragging = false
            touchInput = nil
        end
    end)

    label(panel, "OPEN-SOURCE SCRIPTS", 15, 59, 220, 14, 10, theme.Faint, Enum.Font.GothamBold)

    for i, name in ipairs({"Blox Fruits", "Steal An Egg", "Murder Mystery 2", "RIVALS", "Fisch", "Shoot Animals", "Pet Simulator 99"}) do
        local row = make("Frame", {
            Position = UDim2.fromOffset(15, 79 + (i - 1) * 33),
            Size = UDim2.new(1, -30, 0, 29),
            BackgroundColor3 = theme.Card,
            BorderSizePixel = 0
        }, panel)

        round(row, 3)
        outline(row, theme.Border, .27)
        label(row, name, 13, 0, 285, 29, 12, theme.Text, Enum.Font.GothamMedium)
    end

    label(panel, "discord.gg/axonic", 15, 316, 180, 13, 10, theme.Muted)

    local copy = make("TextButton", {
        Position = UDim2.fromOffset(15, 336),
        Size = UDim2.new(1, -30, 0, 28),
        BackgroundColor3 = theme.Button,
        BorderSizePixel = 0,
        Text = "COPY DISCORD",
        TextSize = 11,
        TextColor3 = theme.Text,
        Font = Enum.Font.GothamMedium,
        AutoButtonColor = false
    }, panel)

    round(copy, 4)
    outline(copy, theme.BorderBright, .3)

    copy.MouseEnter:Connect(function()
        copy.BackgroundColor3 = theme.Hover
    end)

    copy.MouseLeave:Connect(function()
        copy.BackgroundColor3 = theme.Button
    end)

    copy.Activated:Connect(function()
        local clipboard = setclipboard or toclipboard
        local copied = type(clipboard) == "function" and pcall(clipboard, "https://discord.gg/axonic")
        copy.Text = copied and "COPIED" or "discord.gg/axonic"
    end)

    local lastViewport

    local function fit()
        local camera = workspace.CurrentCamera
        local viewport = camera and camera.ViewportSize
        if not viewport or viewport == lastViewport then return end

        lastViewport = viewport
        scale.Scale = startupScale(viewport)
        if not dragging then
            panel.Position = UDim2.new(1, -14, .5, 0)
        end
    end

    fit()
    popupConnect(RunService.RenderStepped, function()
        if gui.Parent then fit() end
    end)
end

local function hubPopup()
    local parent = LocalPlayer:WaitForChild("PlayerGui")
    local old = parent:FindFirstChild("AxonicHubPromo")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "AxonicHubPromo"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 101
    gui.Parent = parent
    HubGui = gui

    local function make(class, props, parentObj)
        local obj = Instance.new(class)
        for k, v in pairs(props) do obj[k] = v end
        obj.Parent = parentObj
        return obj
    end

    local panel = make("Frame", {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -14, 1, -14),
        Size = UDim2.new(1, -28, 0, 108),
        BackgroundColor3 = Color3.fromRGB(13, 13, 15),
        BorderSizePixel = 0
    }, gui)
    make("UICorner", {CornerRadius = UDim.new(0, 7)}, panel)
    make("UIStroke", {Color = Color3.fromRGB(64, 66, 75), Transparency = .34}, panel)
    make("UISizeConstraint", {MaxSize = Vector2.new(264, 108)}, panel)

    make("TextLabel", {
        Position = UDim2.fromOffset(12, 8),
        Size = UDim2.new(1, -48, 0, 21),
        BackgroundTransparency = 1,
        Text = "Try Axonic Hub",
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        TextColor3 = Color3.fromRGB(242, 243, 246),
        TextXAlignment = Enum.TextXAlignment.Left
    }, panel)

    make("TextLabel", {
        Position = UDim2.fromOffset(12, 31),
        Size = UDim2.new(1, -24, 0, 26),
        BackgroundTransparency = 1,
        Text = "Get access to more features.",
        Font = Enum.Font.Gotham,
        TextSize = 11,
        TextColor3 = Color3.fromRGB(156, 158, 167),
        TextXAlignment = Enum.TextXAlignment.Left
    }, panel)

    local close = make("TextButton", {
        Position = UDim2.new(1, -35, 0, 8),
        Size = UDim2.fromOffset(25, 25),
        BackgroundColor3 = Color3.fromRGB(22, 22, 26),
        BorderSizePixel = 0,
        Text = "×",
        Font = Enum.Font.GothamMedium,
        TextSize = 15,
        TextColor3 = Color3.fromRGB(156, 158, 167),
        AutoButtonColor = false
    }, panel)
    make("UICorner", {CornerRadius = UDim.new(0, 3)}, close)
    close.Activated:Connect(function()
        gui:Destroy()
        if HubGui == gui then HubGui = nil end
    end)

    local load = make("TextButton", {
        Position = UDim2.fromOffset(12, 66),
        Size = UDim2.new(1, -24, 0, 30),
        BackgroundColor3 = Color3.fromRGB(22, 22, 26),
        BorderSizePixel = 0,
        Text = "Load Script",
        Font = Enum.Font.GothamMedium,
        TextSize = 12,
        TextColor3 = Color3.fromRGB(242, 243, 246),
        AutoButtonColor = false
    }, panel)
    make("UICorner", {CornerRadius = UDim.new(0, 4)}, load)
    make("UIStroke", {Color = Color3.fromRGB(64, 66, 75), Transparency = .3}, load)

    load.MouseEnter:Connect(function()
        load.BackgroundColor3 = Color3.fromRGB(29, 30, 35)
    end)
    load.MouseLeave:Connect(function()
        load.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
    end)

    local loading = false
    load.Activated:Connect(function()
        if loading then return end
        loading = true
        load.Text = "Loading..."
        local ok, loader = pcall(function()
            return assert(loadstring(game:HttpGet("https://raw.githubusercontent.com/Kenniel123/AxonicHubLoader/refs/heads/main/AxonicHubLoader")))
        end)
        if not ok then
            loading = false
            if gui.Parent then load.Text = "Failed - Retry" end
            warn("[Axonic] Loader failed:", loader)
            return
        end
        if not gui.Parent then return end
        if type(env.AxonicFischCleanup) == "function" then
            env.AxonicFischCleanup()
        end
        local success, err = pcall(loader)
        if not success then warn("[Axonic] Hub failed:", err) end
    end)
end

local function decodeArtwork(value)
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local lookup = {}
    for i = 1, #alphabet do lookup[alphabet:sub(i,i)] = i - 1 end
    value = value:gsub("%s", "")
    local chunks = table.create(math.ceil(#value / 4))
    for i = 1, #value, 4 do
        local a,b,c,d = value:sub(i,i),value:sub(i+1,i+1),value:sub(i+2,i+2),value:sub(i+3,i+3)
        local n = lookup[a]*262144 + lookup[b]*4096 + (lookup[c] or 0)*64 + (lookup[d] or 0)
        local x,y,z = math.floor(n/65536)%256, math.floor(n/256)%256,n%256
        chunks[#chunks+1] = c == "=" and string.char(x) or d == "=" and string.char(x,y) or string.char(x,y,z)
    end
    return table.concat(chunks)
end

local artworkUrl = "https://raw.githubusercontent.com/Kenniel123/Hammer-Bound-Photo/refs/heads/main/Hammer%20Bound%20Photo"

local function showHammerBoundArtwork(image)
    local fetched, payload = pcall(game.HttpGet, game, artworkUrl)
    if not fetched or type(payload) ~= "string" then
        return false
    end
    payload = payload:gsub("\r", "")
    local pngData, pixelData = payload:match("^(.-)\n%-%-PIXELS%-%-\n(.*)$")
    if not pngData or not pixelData or not image.Parent then
        return false
    end

    local asset = getcustomasset or getsynasset
    if type(asset) == "function" and type(writefile) == "function" then
        local ok, uri = pcall(function()
            local name = "Axonic_HammerBound_Christmas.png"
            local bytes = decodeArtwork(pngData)
            assert(bytes:sub(1,8) == "\137PNG\r\n\26\n", "Invalid PNG data")
            writefile(name, bytes)
            return asset(name)
        end)
        if ok and type(uri) == "string" and uri ~= "" and image.Parent then
            image.Image = uri
            return true
        end
    end
    if not image.Parent then return false end
    local editable
    local ok = pcall(function()
        local data = decodeArtwork(pixelData)
        assert(#data == 768 + 320*180, "Invalid pixel data")
        editable = game:GetService("AssetService"):CreateEditableImage({Size = Vector2.new(320,180)})
        assert(editable, "EditableImage unavailable")
        local pixels = buffer.create(320*180*4)
        for i=0,320*180-1 do
            local color = data:byte(769+i)*3+1
            local r,g,b = data:byte(color,color+2)
            buffer.writeu32(pixels,i*4,r+g*256+b*65536+4278190080)
        end
        editable:WritePixelsBuffer(Vector2.zero, Vector2.new(320,180), pixels)
        assert(image.Parent, "Popup closed")
        image.ImageContent = Content.fromObject(editable)
    end)
    if ok then
        image.Destroying:Connect(function() if editable then editable:Destroy() end end)
        return true
    end
    if editable then pcall(function() editable:Destroy() end) end
    return false
end
local function gamePopup()
    local pg=LocalPlayer:WaitForChild("PlayerGui")
    local old=pg:FindFirstChild("AxonicHammerBoundPromo")
    if old then old:Destroy() end
    local gui=make("ScreenGui",{Name="AxonicHammerBoundPromo",ResetOnSpawn=false,DisplayOrder=103,IgnoreGuiInset=true},pg)
    GameGui=gui

    local width,height=474,232
    local panel=make("Frame",{
        AnchorPoint=Vector2.new(.5,.5),
        Position=UDim2.fromScale(.5,.5),
        Size=UDim2.fromOffset(width,height),
        BackgroundColor3=theme.Window,
        BorderSizePixel=0,
        ClipsDescendants=true
    },gui)
    round(panel,7)
    outline(panel,theme.BorderBright)
    local scale=make("UIScale",{Scale=1},panel)

    local header=make("Frame",{Size=UDim2.new(1,0,0,49),BackgroundColor3=theme.Header,BorderSizePixel=0},panel)
    round(header,7)
    make("Frame",{Position=UDim2.fromOffset(0,7),Size=UDim2.new(1,0,1,-7),BackgroundColor3=theme.Header,BorderSizePixel=0},header)
    make("Frame",{Position=UDim2.new(0,0,1,-1),Size=UDim2.new(1,0,0,1),BackgroundColor3=theme.Border,BorderSizePixel=0},header)
    label(header,"Play my Roblox game!",15,6,250,20,15,theme.Text,Enum.Font.GothamBold)
    label(header,"Hammer Bound  /  Christmas Update  /  16+",15,26,340,13,10,theme.Muted)

    local close=make("TextButton",{Position=UDim2.new(1,-40,0,11),Size=UDim2.fromOffset(27,27),BackgroundColor3=theme.Button,BorderSizePixel=0,Text="×",TextColor3=theme.Muted,TextSize=15,Font=Enum.Font.GothamMedium,AutoButtonColor=false},header)
    round(close,3)
    outline(close,theme.Border,.3)
    close.MouseEnter:Connect(function() close.BackgroundColor3=theme.Hover end)
    close.MouseLeave:Connect(function() close.BackgroundColor3=theme.Button end)
    close.Activated:Connect(function() gui:Destroy(); GameGui=nil end)

    local iconCard=make("Frame",{Position=UDim2.fromOffset(15,73),Size=UDim2.fromOffset(186,105),BackgroundColor3=theme.Card,BorderSizePixel=0,ClipsDescendants=true},panel)
    round(iconCard,5)
    outline(iconCard,theme.Border,.27)
    local icon=make("ImageLabel",{Position=UDim2.fromOffset(0,0),Size=UDim2.fromScale(1,1),BackgroundTransparency=1,Image="",ScaleType=Enum.ScaleType.Fit},iconCard)
    make("UICorner",{CornerRadius=UDim.new(0,5)},icon)
    task.spawn(function()
        if not showHammerBoundArtwork(icon) and icon.Parent then
            local message=label(iconCard,"Artwork unavailable on this client",8,0,170,105,11,theme.Muted)
            message.TextWrapped=true
            message.TextXAlignment=Enum.TextXAlignment.Center
        end
    end)

    label(panel,"Hammer Bound",219,68,220,22,16,theme.Text,Enum.Font.GothamBold)
    local desc=label(panel,"Fight players with giant hammers, enjoy the Christmas update, and check out the new limited hammer.",219,95,235,50,12,theme.Muted,Enum.Font.Gotham)
    desc.TextWrapped=true
    desc.TextYAlignment=Enum.TextYAlignment.Top
    label(panel,"Support the game and join up if you want to try it out.",219,145,220,18,11,theme.Faint,Enum.Font.Gotham)

    local url="https://www.roblox.com/games/90816524951513/Hammer-Bound"
    local play=button(panel,"Play Game",219,174,108,32)
    local copy=button(panel,"Copy Link",334,174,108,32)
    local busy=false
    play.Activated:Connect(function()
        if busy then return end
        busy=true
        play.Text="Joining..."
        local ok=pcall(TeleportService.Teleport, TeleportService, 90816524951513, LocalPlayer)
        if not ok then
            play.Text="Try Again"
            busy=false
        else
            task.delay(8,function()
                if play.Parent then
                    play.Text="Play Game"
                    busy=false
                end
            end)
        end
    end)
    copy.Activated:Connect(function()
        local fn=setclipboard or toclipboard
        if type(fn)=="function" and pcall(fn,url) then
            copy.Text="Copied"
            task.delay(1.2,function() if copy.Parent then copy.Text="Copy Link" end end)
        else
            copy.Text="Unavailable"
            task.delay(1.2,function() if copy.Parent then copy.Text="Copy Link" end end)
        end
    end)

    local previous
    local function fit()
        local v=workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
        if not v or v==previous then return end
        previous=v
        scale.Scale=startupScale(v)
    end
    fit()
    connect(RunService.RenderStepped,function() if gui.Parent then fit() end end)
end

Environment.AxonicFischCleanup = function()
    State.AutoFish = false
    State.AutoFishThread = State.AutoFishThread + 1
    State.AutoEquipRod = false
    State.AutoEquipRodThread = State.AutoEquipRodThread + 1
    ReleaseCastInput()
    RestoreMinigameSpeed()
    pcall(function() RunService:UnbindFromRenderStep(ReelBindName) end)
    for _, c in ipairs(Connections) do c:Disconnect() end
    table.clear(Connections)
    if ClosePopup then ClosePopup() end
    if MainGui then MainGui:Destroy(); MainGui = nil end
    if HubGui then HubGui:Destroy(); HubGui = nil end
    if GameGui then GameGui:Destroy(); GameGui = nil end
    if RecordBreakerSet then pcall(RecordBreakerSet, false); RecordBreakerSet = nil end
    if RoamingCleanup then pcall(RoamingCleanup); RoamingCleanup = nil end
    if RoamingGui then RoamingGui:Destroy(); RoamingGui = nil end
    if RoamingOverlay then RoamingOverlay:Destroy(); RoamingOverlay = nil end
    RoamingToggle = nil
    if Environment.AxonicFischRun == ThisRun then
        Environment.AxonicFischRun = nil
        Environment.AxonicFischCleanup = nil
    end
end

do
    local recordOk, recordError = pcall(recordBreakerModule)
    if not recordOk then warn(recordError) end
    local roamingOk, roamingError = pcall(roamingWindow)
    if not roamingOk then warn(roamingError) end
end
mainWindow()
for _, createPopup in ipairs({popup, hubPopup, gamePopup}) do
    local ok, err = pcall(createPopup)
    if not ok then warn(err) end
end