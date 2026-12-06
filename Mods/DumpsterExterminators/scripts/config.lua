-- [最低参赛人数] = 灭杀员总数（含原版）。选择已达到的最高门槛。
local tiers = {
    [6] = 2,  -- 6–11 人
    [12] = 3, -- 12–16 人
}
-- 17–21 人为 4 名，此后每增加 5 名玩家再加 1 名灭杀员。
-- 如需手动设置后续档位或封顶，删除循环并直接编辑上表。
for players = 17, 250, 5 do
    tiers[players] = 4 + (players - 17) // 5
end

return { PlayerTiers = tiers }
