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
    if not integer(minimum, 1, 250) or not integer(total, 1, 250) then
        log("Disabled: PlayerTiers needs integer player thresholds (1–250) and totals (1–250).")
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
local NAVIGATION = "/Script/NavigationSystem.Default__NavigationSystemV1"
local NAV_QUERY_EXTENT = { X = 100, Y = 100, Z = 400 }
local MIN_DISTANCE_SQ = 600 ^ 2
local MOVE_NONE, MOVE_WALKING, MOVE_NAV_WALKING = 0, 1, 2 -- EMovementMode
local round

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function logWorld(source, actor, world)
    local actorName = valid(actor) and actor:GetFullName() or "<invalid>"
    if valid(world) then
        log("EXTERMINATOR_WORLD source=%s actor=%q world=%q world_addr=0x%X",
            source, actorName, world:GetFullName(), world:GetAddress())
    else
        log("EXTERMINATOR_WORLD source=%s actor=%q world=<invalid> world_addr=none", source, actorName)
    end
end

local function initializeMovement(actor, primary)
    local movement, originalMovement = actor.CharacterMovement, primary.CharacterMovement
    if not valid(movement) or movement.MovementMode ~= MOVE_NONE or not valid(originalMovement) then return end
    local mode = originalMovement.MovementMode
    if mode == MOVE_WALKING or mode == MOVE_NAV_WALKING then
        movement:SetMovementMode(mode, 0)
        log("EXTERMINATOR_MOVE_INIT actor=%q mode=%d", actor:GetFullName(), mode)
    end
end

local function logMovement(sample, role, actor)
    if not valid(actor) then
        log("EXTERMINATOR_MOVE sample_ms=%d role=%s actor=<invalid>", sample, role)
        return
    end
    local location, velocity = actor:K2_GetActorLocation(), actor:GetVelocity()
    local movement, controller = actor.CharacterMovement, actor.Controller
    log("EXTERMINATOR_MOVE sample_ms=%d role=%s actor=%q pos=(%.1f,%.1f,%.1f) velocity=(%.1f,%.1f,%.1f) movement_mode=%s max_speed=%s path_status=%s",
        sample, role, actor:GetFullName(), location.X, location.Y, location.Z, velocity.X, velocity.Y, velocity.Z,
        tostring(valid(movement) and movement.MovementMode or "none"),
        tostring(valid(movement) and movement:GetMaxSpeed() or "none"),
        tostring(valid(controller) and controller:GetMoveStatus() or "none"))
end

local function sampleMovement(current, primary, delay)
    ExecuteInGameThreadWithDelay(delay, function()
        if round ~= current or current.finished then return end
        logMovement(delay, "primary", primary)
        for _, actor in ipairs(current.extra) do logMovement(delay, "extra", actor) end
    end)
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

local function clearPosition(location, used)
    for _, origin in ipairs(used) do
        if (location.X - origin.X)^2 + (location.Y - origin.Y)^2 + (location.Z - origin.Z)^2 < MIN_DISTANCE_SQ then
            return false
        end
    end
    return true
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
    if not valid(state) or not state:IsA(STATE) then return end
    local standalone = UEHelpers.GetKismetSystemLibrary():IsStandalone(mode)
    if standalone and (tiers[1] or 1) == 1 then return end
    round = { state = state, extra = {}, standalone = standalone }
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
    local players = current.standalone and 1 or playerCount(state)
    local threshold, requested = 0, 1
    for minimum, total in pairs(tiers) do
        if minimum <= players and minimum > threshold then
            threshold, requested = minimum, total
        end
    end
    if requested == 1 then return end
    current.started = true

    local world = primary:GetWorld()
    -- UE4SS may wrap the same UWorld in distinct Lua objects.
    local worldAddress = valid(world) and world:GetAddress()
    local points = FindAllOf("BP_AIPatrolPoints_C") or {}
    local used = { primary:K2_GetActorLocation() }
    local class = primary:GetClass()
    local nav = StaticFindObject(NAVIGATION)
    local hasNavigation = valid(nav)
    local centerOffset = primary.CapsuleComponent:GetScaledCapsuleHalfHeight() + 2
    local projected = {}
    local sameWorld, tooClose, spawnFailed, controllerFailed, navFailed = 0, 0, 0, 0, 0
    for _, point in ipairs(points) do
        if #current.extra >= requested - 1 then break end
        local pointWorld = valid(point) and point:GetWorld() or nil
        if worldAddress and valid(pointWorld) and pointWorld:GetAddress() == worldAddress then
            sameWorld = sameWorld + 1
            if not hasNavigation
                    or not nav:K2_ProjectPointToNavigation(state, point:K2_GetActorLocation(), projected, nil, nil, NAV_QUERY_EXTENT) then
                navFailed = navFailed + 1
            else
                -- The navigation surface is at foot level, but the spawn origin is the capsule center.
                local location = { X = projected.X, Y = projected.Y, Z = projected.Z + centerOffset }
                if not clearPosition(location, used) then
                    tooClose = tooClose + 1
                else
                    -- The pawn's BeginPlay/possession can replace the game's single primary reference.
                    local rotation = point:K2_GetActorRotation()
                    local actor = world:SpawnActor(class, location, { Pitch = 0, Yaw = rotation.Yaw, Roll = 0 })
                    if state.ExterminatorRef ~= primary then state.ExterminatorRef = primary end
                    if valid(actor) then
                        if not valid(actor.Controller) then actor:SpawnDefaultController() end
                        if valid(actor.Controller) then
                            actor:SetReplicates(true)
                            actor:SetReplicateMovement(true)
                            -- Vanilla GameState sets this before the arrival events; stun checks it.
                            actor.Arrived = true
                            actor:SetHasArrived_Int()
                            initializeMovement(actor, primary)
                            actor.Controller:SetHasArrivedAI_Int()
                            current.extra[#current.extra + 1] = actor
                            used[#used + 1] = actor:K2_GetActorLocation()
                        else
                            controllerFailed = controllerFailed + 1
                            actor:K2_DestroyActor()
                        end
                    else
                        spawnFailed = spawnFailed + 1
                    end
                    if state.ExterminatorRef ~= primary then state.ExterminatorRef = primary end
                end
            end
        end
    end
    local active = #current.extra + 1
    if active > 1 then
        sampleMovement(current, primary, 5000)
        sampleMovement(current, primary, 15000)
    end
    if active < requested then
        if sameWorld == 0 then
            logWorld("primary", primary, world)
            for _, point in ipairs(points) do
                logWorld("patrol", point, valid(point) and point:GetWorld() or nil)
            end
        end
        log("EXTERMINATORS requested=%d active=%d players=%d patrol_points=%d same_world=%d too_close=%d spawn_failed=%d controller_failed=%d nav_failed=%d",
            requested, active, players, #points, sameWorld, tooClose, spawnFailed, controllerFailed, navFailed)
    else
        log("EXTERMINATORS requested=%d active=%d players=%d", requested, active, players)
    end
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
    if not valid(StaticFindObject(ARRIVED)) then return false end
    -- A Blueprint UFunction can be visible before UE has linked its script entry point.
    local registered, err = pcall(RegisterHook, ARRIVED, arrived)
    if not registered then
        log("Arrival hook deferred: %s", err)
        return false
    end
    log("Ready: using PlayerTiers")
    return true
end

if not install() then NotifyOnNewObject(EXTERMINATOR, install) end
