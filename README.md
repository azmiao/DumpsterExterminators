# DumpsterExterminators

《[浣熊模拟器 / Dumpster Gang](https://store.steampowered.com/app/2870790)》Steam Windows 版的 UE4SS Lua Mod。与 [DumpsterMultiplayer](https://github.com/azmiao/DumpsterMutiPlayer) 配合使用：联机 Mod 负责建房，本 Mod 只负责对局内的灭杀员。

## 安装

1. 退出游戏。按 [UE4SS v4.0.0 安装文档](https://docs.ue4ss.com/installation-guide.html)安装运行时；已有 UE4SS 时不要覆盖现有配置。
2. 把 `Mods/DumpsterExterminators` 复制到房主的 UE4SS `Mods` 目录，在现有 `mods.txt` 添加 `DumpsterExterminators : 1`。不要替换原文件。
3. 修改 `Mods/DumpsterExterminators/scripts/config.lua` 后重启游戏。5 人以上联机仍需使用 `DumpsterMultiplayer` 的建房流程。

## 对局规则

- 默认实际参赛玩家达到 **5 人**时，原版灭杀员到场后尝试加入第 **2** 名。`MinPlayers` 接受 2–250；`ExterminatorCount` 是含原版角色在内的总数，接受 1–4，`1` 保持原版。
- 额外角色使用同关卡的原版巡逻点和笼子；没有可用巡逻点或笼子的关卡、Boss 阶段不增加。日志 `EXTERMINATORS requested=… active=…` 显示生成结果，不代表 AI 已完成追捕或送笼。

针对 Steam 构建 `27058657` 的实验版。建议先用 5 人测试，确认其他客户端能看到新增角色、两个角色都能追捕和送笼、救援与失败结算正常，并重开一局检查没有重复生成。多人实机尚未验证。

## 开发

从仓库根目录运行 `lua tests/exterminators.lua`（Lua 5.4）。GitHub Actions 在分支推送后打包，在 tag 推送后发布同一次构建的 ZIP。

[MIT 许可证](LICENSE)