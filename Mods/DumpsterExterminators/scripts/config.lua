-- [最低参赛人数] = 灭杀员总数（含原版）。选择已达到的最高门槛。
local tiers = {
    [1] = 1, -- 1–6 人（含单机）
    [7] = 2, -- 7 人及以上
}

return { PlayerTiers = tiers }
