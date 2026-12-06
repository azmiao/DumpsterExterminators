local function ref(value)
    return { get = function() return value end }
end

local function boot(config)
    local game = { events = {}, pending = {}, log = {} }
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
        RegisterHook = function(path, fn) game.events[path:match(":([^:]+)$")] = fn end,
        ExecuteInGameThread = function(fn) game.pending[#game.pending + 1] = fn end,
        print = function(message) game.log[#game.log + 1] = message end,
    }, { __index = _G })
    local world = UObject({ spawned = {}, points = {} })
    local makeActor
    local class = UObject({})
    local function point(x)
        return UObject({
            GetWorld = function() return world end,
            K2_GetActorLocation = function() return { X = x, Y = 0, Z = 0 } end,
            K2_GetActorRotation = function() return { Yaw = 0 } end,
        })
    end
    makeActor = function(x)
        local actor = point(x)
        actor.GetClass = function() return class end
        actor.K2_DestroyActor = function(self) self.destroyed = true end
        actor.SpawnDefaultController = function(self)
            if not world.noController then
                self.Controller = UObject({
                    SetHasArrivedAI_Int = function(controller) controller.active = true end,
                    K2_DestroyActor = actor.K2_DestroyActor,
                })
            end
        end
        actor.SetReplicates = function(self, enabled) self.replicates = enabled end
        actor.SetHasArrived_Int = function(self)
            self.active = true
            game.emit("SetHasArrived_Int", self)
        end
        return actor
    end
    function world:SpawnActor(_, loc)
        local actor = makeActor(loc.X)
        self.state.ExterminatorRef = actor
        self.spawned[#self.spawned + 1] = actor
        return actor
    end
    game.round = function(count, standalone)
        local state = game.newRound(count, standalone)
        local primary = makeActor(0)
        state.CageReference = UObject({})
        state.ExterminatorRef = primary
        world.state = state
        return state, primary
    end
    game.world = world
    game.point = point
    env.StaticFindObject = function() return class end
    env.FindAllOf = function() return world.points end
    assert(loadfile("Mods/DumpsterExterminators/scripts/main.lua", "t", env))()
    return game
end

local game = boot()
local state, primary = game.round(6)
game.world.points = { game.point(50), game.point(1000), game.point(2000) }
state.PlayerArray[6].bOnlySpectator = true
game.emit("SetHasArrived_Int", primary)
game.drain()
assert(#game.world.spawned == 0, "a spectator must not trigger the six-player rule")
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
assert(extra.replicates and extra.active and extra.Controller.active, "spawned pawn and controller must be activated")
assert(state.ExterminatorRef == primary, "the game's singleton reference must continue pointing to the original")
game.emit("RaccoonsLoseThisLevel", state)
assert(extra.destroyed and extra.Controller.destroyed and not primary.destroyed,
    "settlement destroys the extra exterminator and its controller, not the original")

state, primary = game.round(6)
game.emit("SetHasArrived_Int", primary)
game.round(6, true)
game.drain()
assert(#game.world.spawned == 1, "pending spawns from an old world must not run after travel")

state, primary = game.round(6)
game.world.noController = true
game.emit("SetHasArrived_Int", primary)
game.drain()
assert(game.world.spawned[2].destroyed and game.world.spawned[3].destroyed and state.ExterminatorRef == primary,
    "failed possession must not leave unusable pawns or change the primary reference")

local function checkTiers(config, cases)
    local host = boot(config)
    host.world.points = { host.point(1000), host.point(2000), host.point(3000), host.point(4000) }
    for _, case in ipairs(cases) do
        local players, total = case[1], case[2]
        host.world.spawned = {}
        local _, original = host.round(players)
        host.emit("SetHasArrived_Int", original)
        host.drain()
        assert(#host.world.spawned + 1 == total, ("expected %d exterminators at %d players"):format(total, players))
    end
end

checkTiers(nil, { {5, 1}, {6, 2}, {11, 2}, {12, 3}, {16, 3}, {17, 4}, {21, 4}, {22, 5} })
checkTiers("return { PlayerTiers = { [12] = 2, [4] = 3, [8] = 1 } }",
    { {3, 1}, {4, 3}, {7, 3}, {8, 1}, {11, 1}, {12, 2}, {250, 2} })

local limited = boot()
local _, original = limited.round(17)
limited.world.points = { limited.point(1000), limited.point(2000) }
limited.emit("SetHasArrived_Int", original)
limited.drain()
assert(limited.log[#limited.log]:find("requested=4 active=3 players=17", 1, true),
    "shortfalls must report the requested and actual counts")

local disabled = boot("return { PlayerTiers = { [6] = 1 } }")
assert(not disabled.init, "one exterminator leaves the game untouched")
local invalid = boot("return { PlayerTiers = { [6] = 2.5 } }")
assert(not invalid.init and invalid.log[1]:find("Disabled", 1, true), "fractional counts are rejected")
print("Exterminator spawning, authority, failure and cleanup: PASS")
