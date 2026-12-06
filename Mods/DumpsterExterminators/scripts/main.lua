local function log(message, ...)
    print(string.format("[DumpsterExterminators] " .. message .. "\n", ...))
end

local scriptDir = assert(debug.getinfo(1, "S").source:match("^@(.*[/\\])"))
local loadConfig, err = loadfile(scriptDir .. "config.lua", "t", {})
local ok, config = false, err
if loadConfig then ok, config = pcall(loadConfig) end
local function integer(value, low, high)
    return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
end
local tiers = ok and type(config) == "table" and config.PlayerTiers
if type(tiers) ~= "table" then
    log("Disabled: expected PlayerTiers = { [minimum players] = total exterminators } in config.lua.")
    return
end
local enabled = false
for minimum, total in pairs(tiers) do
    if not integer(minimum, 2, 250) or not integer(total, 1, 250) then
        log("Disabled: PlayerTiers needs integer player thresholds (2–250) and totals (1–250).")
        return
    end
    if total > 1 then enabled = true end
end
if not enabled then return end
config = nil

local UEHelpers = require("UEHelpers")
local EXTERMINATOR = "/Game/BP/Characters/BP_Exterminator.BP_Exterminator_C"
local STATE = "/Game/BP/BP_GameState.BP_GameState_C"
local ARRIVED = EXTERMINATOR .. ":SetHasArrived_Int"
local MIN_DISTANCE_SQ = 600 ^ 2
local round

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function playerCount(state)
    local count = 0
    for i = 1, #state.PlayerArray do
        local player = state.PlayerArray[i]
        if valid(player) and not player.bIsInactive and not player.bOnlySpectator then
            count = count + 1
        end
    end
    return count
end

local function distanceSq(a, b)
    return (a.X - b.X)^2 + (a.Y - b.Y)^2 + (a.Z - b.Z)^2
end

local function cleanup(context)
    local current = round
    if not current or context:get() ~= current.state or current.finished then return end
    current.finished = true
    for _, actor in ipairs(current.extra) do
        if valid(actor) then
            local controller = actor.Controller
            actor:K2_DestroyActor()
            if valid(controller) then controller:K2_DestroyActor() end
        end
    end
end

local settlementHooks = false
RegisterInitGameStatePostHook(function(context)
    local mode = context:get()
    local state = mode.GameState
    round = nil
    if not valid(state) or not state:IsA(STATE) or UEHelpers.GetKismetSystemLibrary():IsStandalone(mode) then return end
    round = { state = state, extra = {} }
    if not settlementHooks then
        RegisterHook(STATE .. ":RaccoonsWinThisLevel", cleanup)
        RegisterHook(STATE .. ":RaccoonsLoseThisLevel", cleanup)
        settlementHooks = true
    end
end)

local function addExterminators(current, primary)
    local state = current.state
    if round ~= current or current.finished or not valid(primary) or not valid(state)
            or state.ExterminatorRef ~= primary or state.InBossFight or not valid(state.CageReference) then return end
    local players = playerCount(state)
    local threshold, requested = 0, 1
    for minimum, total in pairs(tiers) do
        if minimum <= players and minimum > threshold then
            threshold, requested = minimum, total
        end
    end
    if requested == 1 then return end
    current.started = true

    local world = primary:GetWorld()
    local points = FindAllOf("BP_AIPatrolPoints_C") or {}
    local used = { primary:K2_GetActorLocation() }
    local class = primary:GetClass()
    for _, point in ipairs(points) do
        if #current.extra >= requested - 1 then break end
        if valid(point) and point:GetWorld() == world then
            local location = point:K2_GetActorLocation()
            local clear = true
            for _, origin in ipairs(used) do
                if distanceSq(location, origin) < MIN_DISTANCE_SQ then clear = false; break end
            end
            if clear then
                -- The pawn's BeginPlay/possession can replace the game's single primary reference.
                local rotation = point:K2_GetActorRotation()
                local actor = world:SpawnActor(class, { X = location.X, Y = location.Y, Z = location.Z },
                    { Pitch = rotation.Pitch, Yaw = rotation.Yaw, Roll = rotation.Roll })
                if state.ExterminatorRef ~= primary then state.ExterminatorRef = primary end
                if valid(actor) then
                    if not valid(actor.Controller) then actor:SpawnDefaultController() end
                    if valid(actor.Controller) then
                        actor:SetReplicates(true)
                        actor:SetHasArrived_Int()
                        actor.Controller:SetHasArrivedAI_Int()
                        current.extra[#current.extra + 1] = actor
                        used[#used + 1] = location
                    else
                        actor:K2_DestroyActor()
                    end
                end
                if state.ExterminatorRef ~= primary then state.ExterminatorRef = primary end
            end
        end
    end
    log("EXTERMINATORS requested=%d active=%d players=%d", requested, #current.extra + 1, players)
end

local function arrived(context)
    local current = round
    if not current or current.finished or current.started or current.pending then return end
    local primary = context:get()
    if not valid(current.state) or current.state.ExterminatorRef ~= primary then return end
    current.pending = true
    ExecuteInGameThread(function()
        current.pending = false
        addExterminators(current, primary)
    end)
end

local function install()
    RegisterHook(ARRIVED, arrived)
    log("Ready: using PlayerTiers")
end
if valid(StaticFindObject(ARRIVED)) then
    install()
else
    NotifyOnNewObject(EXTERMINATOR, function()
        install()
        return true
    end)
end
