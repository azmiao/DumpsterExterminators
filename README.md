# DumpsterExterminators

《[浣熊模拟器 / Dumpster Gang](https://store.steampowered.com/app/2870790)》Steam Windows 版的 UE4SS Lua Mod。与 [DumpsterMultiplayer](https://github.com/azmiao/DumpsterMutiPlayer) 配合使用：联机 Mod 负责建房，本 Mod 只负责对局内的灭杀员。

## 安装

1. 退出游戏。按 [UE4SS v4.0.0 安装文档](https://docs.ue4ss.com/installation-guide.html)安装运行时；已有 UE4SS 时不要覆盖现有配置。
2. 把 `Mods/DumpsterExterminators` 复制到房主的 UE4SS `Mods` 目录，在现有 `mods.txt` 添加 `DumpsterExterminators : 1`。不要替换原文件。
3. 修改 `Mods/DumpsterExterminators/scripts/config.lua` 后重启游戏。5 人以上联机仍需使用 `DumpsterMultiplayer` 的建房流程。

## 对局规则

- 默认按实际参赛人数选档：不足 **6 人**保留 **1** 名原版灭杀员，**6–11 人**为 **2** 名，**12–16 人**为 **3** 名，**17–21 人**为 **4** 名，此后每 5 人再增加一名。原版灭杀员到场时选档，不随玩家进出动态增减。
- `PlayerTiers` 的格式是 `{ [最低人数] = 灭杀员总数 }`，选已达到的最高门槛。键须为 2–250 的整数，值须为 1–250 的整数且包含原版那名；最后一档适用于更高人数。要手动分档或封顶，可删除默认循环，例如 `return { PlayerTiers = { [6] = 2, [12] = 3, [17] = 4 } }`；空表保持原版。升级时请用新配置替换旧的 `MinPlayers` / `ExterminatorCount` 配置。
- 额外角色使用同关卡的原版巡逻点和笼子。出生前会把巡逻点投影到导航网格，再按角色胶囊高度放置；投影失败的点不会使用。没有可用巡逻点或笼子的关卡、Boss 阶段不增加。日志 `EXTERMINATORS requested=… active=… players=…` 显示选档结果、实际在场数和参赛人数，不代表 AI 已完成追捕或送笼。配置总数是上限，不保证关卡有足够点位或能稳定运行。
- 未达到配置总数时，同一行还会记录 `patrol_points`（找到的点位）、`same_world`（有效且在当前世界）、`too_close`（投影后间距不足）、`spawn_failed`（角色生成失败）、`controller_failed`（未获得有效 AI 控制器）和 `nav_failed`（无法投影到导航网格）。
- 巡逻点以原生世界地址匹配，不会跨世界取点。若 `same_world=0`，`EXTERMINATOR_WORLD` 会逐条记录原版灭杀员和巡逻点各自的世界全名、地址。
- 如果第二名已出现但不走动，查看 `EXTERMINATOR_MOVE`。生成后约 5 秒和 15 秒会记录原版和新增角色的服务端位置、速度、移动模式和寻路状态；第二次采样前可尝试靠近第二名触发警觉。
- 新增灭杀员激活前会按原版流程标记为已到场，使其可按原版规则被击晕。

针对 Steam 构建 `27058657` 的实验版。建议先用 6 人测试，确认其他客户端能看到新增角色、两个角色都能追捕和送笼、救援与失败结算正常，并重开一局检查没有重复生成。多人实机尚未验证。

## 开发

从仓库根目录运行 `lua tests/exterminators.lua`（Lua 5.4）。GitHub Actions 在分支推送后打包，在 tag 推送后发布同一次构建的 ZIP。

[MIT 许可证](LICENSE)