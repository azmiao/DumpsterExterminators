local function ref(value)
    return { get = function() return value end }
end

local function boot(config, arrivalState)
    local game = { events = {}, pending = {}, delayed = {}, log = {}, arrivalState = arrivalState or "ready" }
    local stateClass = "/Game/BP/BP_GameState.BP_GameState_C"
    game.emit = function(name, object) game.events[name](ref(object)) end
    game.drain = function()
        while #game.pending > 0 do table.remove(game.pending, 1)() end
    end
    local function UObject(properties)
        properties.IsValid = function(self) return not self.destroyed end
        return properties
    end
    game.object = UObject
    game.newRound = function(count, standalone)
        local state = UObject({ PlayerArray = {}, IsA = function(_, name) return name == stateClass end })
        for i = 1, count do state.PlayerArray[i] = UObject({}) end
        game.init(ref({ GameState = state, standalone = standalone }))
        return state
    end
    local env = setmetatable({
        loadfile = config and function() return load(config, "@test-config.lua", "t", {}) end or loadfile,
        require = function(name)
            assert(name == "UEHelpers")
            return { GetKismetSystemLibrary = function()
                return { IsStandalone = function(_, mode) return mode.standalone end }
            end }
        end,
        RegisterInitGameStatePostHook = function(fn) game.init = fn end,
        RegisterHook = function(path, fn)
            local name = path:match(":([^:]+)$")
            if name == "SetHasArrived_Int" then
                if game.arrivalState ~= "ready" then error("UFunction::Func: 0x0") end
                assert(not game.events[name], "arrival hook must be installed only once")
            end
            game.events[name] = fn
        end,
        NotifyOnNewObject = function(_, fn) game.onNewExterminator = fn end,
        ExecuteInGameThread = function(fn) game.pending[#game.pending + 1] = fn end,
        ExecuteInGameThreadWithDelay = function(delay, fn) game.delayed[delay] = fn end,
        print = function(message) game.log[#game.log + 1] = message end,
    }, { __index = _G })
    local world = UObject({ spawned = {}, points = {}, projected = {} })
    function world:GetFullName() return "World /Game/Maps/Test.Test" end
    function world:GetAddress() return 0x1020 end
    local makeActor
    local class = UObject({})
    local function point(x, z)
        return UObject({
            GetFullName = function() return "Actor " .. x end,
            GetWorld = function() return world end,
            K2_GetActorLocation = function() return { X = x, Y = 0, Z = z or 0 } end,
            K2_GetActorRotation = function() return { Pitch = 30, Yaw = 45, Roll = -20 } end,
        })
    end
    makeActor = function(x, z)
        local actor = point(x, z)
        actor.Arrived = false
        actor.CapsuleComponent = { GetScaledCapsuleHalfHeight = function() return 88 end }
        actor.CharacterMovement = UObject({
            MovementMode = 1,
            GetMaxSpeed = function() return 420 end,
            SetMovementMode = function(self, mode) self.MovementMode = mode end,
        })
        actor.GetVelocity = function(self) return { X = self.speed or 0, Y = 0, Z = 0 } end
        actor.GetClass = function() return class end
        actor.K2_DestroyActor = function(self) self.destroyed = true end
        actor.SpawnDefaultController = function(self)
            if not world.noController then
                self.Controller = UObject({
                    SetHasArrivedAI_Int = function(controller)
                        controller.active = self.Arrived and self.active
                        controller.arrivalMode = self.CharacterMovement.MovementMode
                    end,
                    GetMoveStatus = function(controller) return controller.moveStatus or 1 end,
                    K2_DestroyActor = actor.K2_DestroyActor,
                })
            end
        end
        actor.SetReplicates = function(self, enabled) self.replicates = enabled end
        actor.SetReplicateMovement = function(self, enabled) self.replicatesMovement = enabled end
        actor.SetHasArrived_Int = function(self)
            self.active = self.Arrived
            game.emit("SetHasArrived_Int", self)
        end
        return actor
    end
    function world:SpawnActor(_, loc, rotation)
        if self.failedSpawnAt == loc.X then return nil end
        local actor = makeActor(loc.X, loc.Z)
        actor.CharacterMovement.MovementMode = self.spawnMode or 1
        actor.K2_GetActorRotation = function() return rotation end
        self.state.ExterminatorRef = actor
        self.spawned[#self.spawned + 1] = actor
        return actor
    end
    game.round = function(count, standalone)
        local state = game.newRound(count, standalone)
        local primary = makeActor(0, 90)
        state.CageReference = UObject({})
        state.ExterminatorRef = primary
        world.state = state
        return state, primary
    end
    game.world = world
    game.point = point
    local nav = UObject({
        K2_ProjectPointToNavigation = function(_, _, location, out, _, _, extent)
            local projected = world.projected[location.X] or { X = location.X, Z = 0 }
            if math.abs(location.X - projected.X) > extent.X or math.abs(location.Z - projected.Z) > extent.Z then
                return false
            end
            out.X, out.Y, out.Z = projected.X, location.Y, projected.Z
            return true
        end,
    })
    env.StaticFindObject = function(path)
        if path == "/Script/NavigationSystem.Default__NavigationSystemV1" then return not world.noNavigation and nav or nil end
        if path:match(":SetHasArrived_Int$") and game.arrivalState == "missing" then return nil end
        return class
    end
    env.FindAllOf = function() return world.points end
    assert(loadfile("Mods/DumpsterExterminators/scripts/main.lua", "t", env))()
    return game
end

local game = boot()
local state, primary = game.round(7)
game.world.points = { game.point(50), game.point(1000), game.point(2000) }
state.PlayerArray[6].bOnlySpectator = true
game.emit("SetHasArrived_Int", primary)
game.drain()
assert(#game.world.spawned == 0, "a spectator must not trigger the seven-player rule")
state.PlayerArray[6].bOnlySpectator = false
state.InBossFight = true
game.emit("SetHasArrived_Int", primary)
game.drain()
assert(#game.world.spawned == 0, "boss stages keep the native singleton")
state.InBossFight = false
game.emit("SetHasArrived_Int", primary)
game.emit("SetHasArrived_Int", primary)
game.drain()
local extra = assert(game.world.spawned[1])
assert(#game.world.spawned == 1 and extra:K2_GetActorLocation().X == 1000, "spawn exactly one extra at a clear point")
assert(extra.replicates and extra.replicatesMovement and extra.Arrived and extra.Controller.active,
    "the extra must be marked arrived before the pawn and controller arrival events")
assert(state.ExterminatorRef == primary, "the game's singleton reference must continue pointing to the original")
primary:SpawnDefaultController()
primary.speed, primary.Controller.moveStatus = 300, 3
game.delayed[5000]()
local movementLog = table.concat(game.log)
assert(movementLog:find('role=primary actor="Actor 0" pos=(0.0,0.0,90.0) velocity=(300.0,0.0,0.0) movement_mode=1 max_speed=420 path_status=3', 1, true)
    and movementLog:find('role=extra actor="Actor 1000" pos=(1000.0,0.0,90.0) velocity=(0.0,0.0,0.0) movement_mode=1 max_speed=420 path_status=1', 1, true),
    "movement diagnostic distinguishes a moving original from a stationary extra")
game.emit("RaccoonsLoseThisLevel", state)
assert(extra.destroyed and extra.Controller.destroyed and not primary.destroyed,
    "settlement destroys the extra exterminator and its controller, not the original")
game.delayed[15000]()
assert(table.concat(game.log) == movementLog, "a delayed sample must not inspect actors after settlement")

local function checkArrivalMode(primaryMode, spawnMode, expected)
    local host = boot()
    local _, primary = host.round(7)
    primary.CharacterMovement.MovementMode = primaryMode
    host.world.spawnMode = spawnMode
    host.world.points = { host.point(1000) }
    host.emit("SetHasArrived_Int", primary)
    host.drain()
    local extra = assert(host.world.spawned[1])
    assert(extra.Controller.arrivalMode == expected and primary.CharacterMovement.MovementMode == primaryMode,
        "AI startup must restore a disabled extra to the original's ground mode without changing the original")
end
checkArrivalMode(1, 0, 1)
checkArrivalMode(2, 0, 2)
checkArrivalMode(1, 3, 3)
checkArrivalMode(3, 0, 0)

local elevated = boot("return { PlayerTiers = { [12] = 3 } }")
local _, elevatedPrimary = elevated.round(12)
elevated.world.points = { elevated.point(1000, 450), elevated.point(650, 120), elevated.point(1900, 300) }
elevated.world.projected[650] = { X = 570, Z = 0 }
elevated.world.projected[1900] = { X = 1850, Z = 35 }
elevated.emit("SetHasArrived_Int", elevatedPrimary)
elevated.drain()
local grounded = assert(elevated.world.spawned[1])
local groundedLocation, groundedRotation = grounded:K2_GetActorLocation(), grounded:K2_GetActorRotation()
assert(#elevated.world.spawned == 1 and groundedLocation.X == 1850 and groundedLocation.Z == 125
    and groundedRotation.Pitch == 0 and groundedRotation.Yaw == 45 and groundedRotation.Roll == 0,
    "spawn upright at the projected surface plus capsule height, not at the elevated marker")
assert(elevated.log[#elevated.log]:find("too_close=1 spawn_failed=0 controller_failed=0 nav_failed=1", 1, true),
    "reject off-mesh points and check spacing after projection, even if fewer actors can spawn")

local noNav = boot()
local _, noNavPrimary = noNav.round(7)
noNav.world.noNavigation = true
noNav.world.points = { noNav.point(1000, 300) }
noNav.emit("SetHasArrived_Int", noNavPrimary)
noNav.drain()
assert(#noNav.world.spawned == 0 and noNav.log[#noNav.log]:find("nav_failed=1", 1, true),
    "without navigation, never fall back to spawning at the raw marker")

state, primary = game.round(7)
game.emit("SetHasArrived_Int", primary)
game.round(7, true)
game.drain()
assert(#game.world.spawned == 1, "pending spawns from an old world must not run after travel")

state, primary = game.round(7)
game.world.noController = true
game.emit("SetHasArrived_Int", primary)
game.drain()
assert(game.world.spawned[2].destroyed and game.world.spawned[3].destroyed and state.ExterminatorRef == primary,
    "failed possession must not leave unusable pawns or change the primary reference")
assert(game.log[#game.log]:find("patrol_points=3 same_world=3 too_close=1 spawn_failed=0 controller_failed=2", 1, true),
    "the shortfall must distinguish controller failures from spacing rejections")

local function checkTiers(config, cases, standalone)
    local host = boot(config)
    host.world.points = { host.point(1000), host.point(2000), host.point(3000), host.point(4000) }
    for _, case in ipairs(cases) do
        local players, total = case[1], case[2]
        host.world.spawned = {}
        local _, original = host.round(players, standalone)
        host.emit("SetHasArrived_Int", original)
        host.drain()
        assert(#host.world.spawned + 1 == total, ("expected %d exterminators at %d players"):format(total, players))
    end
end

checkTiers(nil, { {1, 1}, {6, 1}, {7, 2}, {11, 2}, {16, 2}, {250, 2} })
checkTiers(nil, { {1, 1} }, true)
local customFirstTiers = "return { PlayerTiers = { [1] = 2, [6] = 3, [12] = 4 } }"
checkTiers(customFirstTiers, { {1, 2}, {5, 2}, {6, 3}, {11, 3}, {12, 4} })
checkTiers(customFirstTiers, { {1, 2} }, true)
for _, initialState in ipairs({ "missing", "unlinked" }) do
    local host = boot(customFirstTiers, initialState)
    local _, original = host.round(1)
    host.world.points = { host.point(1000) }
    assert(not host.events.SetHasArrived_Int and host.onNewExterminator() == false,
        "an unready Blueprint must not abort startup or consume the instance notification")
    host.arrivalState = "ready"
    assert(host.onNewExterminator() == true, "a ready Blueprint installs the hook and consumes the notification")
    host.emit("SetHasArrived_Int", original)
    host.drain()
    assert(host.log[#host.log]:find("requested=2 active=2 players=1", 1, true),
        "deferred hook must still spawn the second exterminator in a one-player lobby")
end
checkTiers("return { PlayerTiers = { [12] = 2, [4] = 3, [8] = 1 } }",
    { {3, 1}, {4, 3}, {7, 3}, {8, 1}, {11, 1}, {12, 2}, {250, 2} })

local limited = boot(customFirstTiers)
local _, original = limited.round(17)
local foreign = limited.point(4000)
foreign.GetWorld = function() return limited.object({ GetAddress = function() return 0x3040 end }) end
limited.world.points = { limited.point(100), limited.point(1000), limited.point(2000), limited.point(3000), foreign }
limited.world.failedSpawnAt = 2000
limited.emit("SetHasArrived_Int", original)
limited.drain()
assert(limited.log[#limited.log]:find(
    "requested=4 active=3 players=17 patrol_points=5 same_world=4 too_close=1 spawn_failed=1 controller_failed=0", 1, true),
    "the shortfall must distinguish foreign points, spacing rejections and failed actor spawns")

local empty = boot()
local _, noPoints = empty.round(7)
empty.emit("SetHasArrived_Int", noPoints)
empty.drain()
assert(empty.log[#empty.log]:find("requested=2 active=1 players=7 patrol_points=0 same_world=0", 1, true),
    "a level without patrol points must report that no point was available")

local mismatch = boot()
local _, originalPawn = mismatch.round(7)
local foreignPoint, invalidPoint = mismatch.point(1000), mismatch.point(2000)
foreignPoint.GetWorld = function()
    return mismatch.object({ GetFullName = mismatch.world.GetFullName, GetAddress = function() return 0x3040 end })
end
invalidPoint.destroyed = true
mismatch.world.points = { foreignPoint, invalidPoint }
mismatch.emit("SetHasArrived_Int", originalPawn)
mismatch.drain()
local mismatchLog = table.concat(mismatch.log)
assert(mismatchLog:find('source=primary actor="Actor 0" world="World /Game/Maps/Test.Test" world_addr=0x1020', 1, true)
    and mismatchLog:find('source=patrol actor="Actor 1000" world="World /Game/Maps/Test.Test" world_addr=0x3040', 1, true)
    and mismatchLog:find('source=patrol actor="<invalid>" world=<invalid> world_addr=none', 1, true)
    and mismatchLog:find("requested=2 active=1 players=7 patrol_points=2 same_world=0", 1, true),
    "equal world names must not allow points with a different native address")

local wrapped = boot()
local _, wrappedPrimary = wrapped.round(7)
local sameAddress = wrapped.point(1000)
sameAddress.GetWorld = function()
    return wrapped.object({ GetAddress = wrapped.world.GetAddress })
end
wrapped.world.points = { sameAddress }
wrapped.emit("SetHasArrived_Int", wrappedPrimary)
wrapped.drain()
assert(wrapped.log[#wrapped.log]:find("requested=2 active=2 players=7", 1, true),
    "a distinct wrapper for the same native world must allow the extra spawn")

local noWorld = boot()
local _, noWorldPrimary = noWorld.round(7)
local noWorldPoint = noWorld.point(1000)
noWorldPrimary.GetWorld, noWorldPoint.GetWorld = function() return nil end, function() return nil end
noWorld.world.points = { noWorldPoint }
noWorld.emit("SetHasArrived_Int", noWorldPrimary)
noWorld.drain()
assert(noWorld.log[#noWorld.log]:find("requested=2 active=1 players=7 patrol_points=1 same_world=0", 1, true),
    "missing worlds must not match each other")

local disabled = boot("return { PlayerTiers = { [6] = 1 } }")
assert(not disabled.init, "one exterminator leaves the game untouched")
local invalid = boot("return { PlayerTiers = { [6] = 2.5 } }")
assert(not invalid.init and invalid.log[1]:find("Disabled", 1, true), "fractional counts are rejected")
print("Exterminator spawning, authority, failure and cleanup: PASS")
