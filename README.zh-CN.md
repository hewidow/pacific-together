<div align="center">

# Pacific Together

**和朋友一起玩 Pacific Drive。** 一人驾驶、一人坐副驾，一起搜刮——同一辆车、同一趟旅程、同一片奥林匹克禁区。

[English](README.md) | **简体中文**

[![Latest release](https://img.shields.io/github/v/release/ikeepcalm/pacific-together?include_prereleases&label=download&color=e8a33d)](https://github.com/ikeepcalm/pacific-together/releases)
[![Players](https://img.shields.io/badge/players-2-4c9a52)](#features)
[![Game version](https://img.shields.io/badge/Pacific%20Drive-v1.15.0%20(Steam)-2b6cb0)](https://store.steampowered.com/app/1458140/Pacific_Drive/)
[![Platform](https://img.shields.io/badge/platform-Windows-555)](#install)
[![License](https://img.shields.io/badge/license-MIT-777)](LICENSE)
[![Patreon](https://img.shields.io/badge/support-Patreon-f96854?logo=patreon&logoColor=white)](https://www.patreon.com/cw/ikeepcalm)

![客机（绿色）和主机（琥珀色），从对方的游戏画面看到的彼此](docs/images/two-players.png)

</div>

> **抢先体验。** 模组已可完整游玩，但仍在打磨——偶尔会有小问题，请参阅[已知问题](#已知问题)。如果在途中出问题，按 **F9** 打开救援菜单（启动器的**热键**标签页可以修改这个键以及其他模组按键）。启动器页脚提供 **English / 中文** 语言切换，会同时切换启动器界面、本机的救援菜单和随附的 README/GUIDE 文档。

版本 **0.9.7.1** 使用协议 **10**；双方玩家必须使用相同的 0.9.7.1 下载版本。

## 功能

- 🚗 **一辆车，两名玩家。** 主机驾驶，客机坐在副驾驶座，可以在座位上启动引擎或换挡。燃料、电池、损坏、零件和储物空间共享——两人都能修理、加油和更换零件。
- 🎒 **一起搜刮。** 容器、可拾取物、废弃车辆和车库储物空间共享，物品在两人之间传递时保留状态。
- 🌩️ **同一片禁区。** 风暴、不稳定性、传送门和大多数异常现象对两人同时发生。
- 🧭 **一整趟旅程。** 一起穿越路口、返回车库。任务、无线电、研究、升级和日志共享；客机也能使用车库工作站。
- 🧍 **看到彼此。** 每名玩家都有戴兜帽的身体和发光的脸（主机和客机造型不同）、手持工具，以及带生命值的名牌。**鼠标中键**会放置朋友可见的标记（可在启动器的**热键**标签页修改）。
- ❤️ **各自的生命值和背包。** 客机自己承受伤害和辐射。客机死亡后物品会留在箱子里，并在车旁重生。主机保留客机的背包，供下次使用。
- 🔗 **轻松加入。** 通过 Steam 邀请好友，或通过 IP 地址加入。通过 Steam 联机不需要端口转发。
- 💾 **存档安全。** 世界和存档由主机持有。客机在别人的游戏中游玩时，自己的存档受到保护，安装器在改动任何内容前也会先备份存档。
- 🌐 **界面语言。** 启动器页脚可以选择 English 或中文，立即切换启动器文字；本机的救援菜单和随附文档也会随之切换。

## 安装

**你需要：** Steam 上的 Pacific Drive，更新到最新版本（v1.15.0），Windows 系统。**双方玩家**都要安装模组，并且需要**相同的模组版本**。

1. **下载** [Releases](https://github.com/ikeepcalm/pacific-together/releases) 中的最新 zip，解压到任意位置（例如桌面）。
2. **关闭游戏。** 打开 **`PacificTogether.exe`**。它会找到你的游戏文件夹，确认路径是否正确。
3. 选择 **Host（主机）** 并点击 **Install & play（安装并启动）**。*通过 Steam 联机时双方都选择 Host——这里的 "Host" 只是表示"不需要 IP 地址"。*

Windows 可能会警告启动器来自未知发布者：点击**更多信息 → 仍要运行**。

## 和朋友一起玩

**通过 Steam（最简单）**

1. 主机启动游戏并**加载存档**。
2. 客机也启动游戏，然后接受主机的 **Steam 邀请**，或在 Steam 好友列表中右键主机并选择 **加入游戏**。

**通过 IP 地址**

1. 在启动器中，主机选择 **Host**；客机选择 **Join** 并输入主机的 IP 地址。
2. 主机加载存档；客机在主菜单连接。
3. 主机可能需要在路由器上转发 **UDP 7777** 端口（或者双方都使用局域网或 Radmin、ZeroTier 之类的 VPN）。

## 操作

| 按键 | 作用 |
|---|---|
| **E**（副驾驶车门） | 上车（客机） |
| **E**（在座位上对着副驾驶车门） | 下车（客机） |
| **E**（对着钥匙、换挡杆或收音机） | 在副驾驶座上启动/停止引擎、切换 P/D 或开关收音机 |
| **鼠标中键** | 给朋友标记位置（可在启动器的**热键**标签页修改） |
| **F9** | 救援菜单（单人游玩时也能打开；可在启动器的**热键**标签页改键）：传送到朋友身边、重新同步、重置控制，或完成卡住的剧情任务 |
| **F8** | 重置客机卡住的控制（坐着时也会让客机下车；可在启动器中修改） |
| **Esc**（主机） | 暂停双方的游戏 |

表格中的每个模组按键都可以在启动器的**热键**标签页中修改。启动器会保存你的选择并把 `keybinds.txt` 写入已安装的模组；改键后请重启游戏。每个动作需要独立的按键，每位玩家的按键只影响自己的电脑。热键页还会显示某个按键是否已被其他程序注册为全局热键；鼠标键不做检测。

## 已知问题

- 只有主机可以驾驶和规划路线。改装和购买异象提示仅限主机，Chrono Dilator 在联机中也会关闭。
- 客机捡起的锚有时会被重复存入。
- 部分异常现象客机暂时看不到，天气或时间也可能在两名玩家之间不同。
- 客机单独完成的教程步骤不会为主机计数。
- 主机和客机 DLC 不一致时的游玩尚未测试。
- **F9**（救援菜单）可能被其他程序的全局热键占用，导致游戏收不到按键（KOOK 的截图热键默认是 **F9**）。请在那个程序中修改或关闭该热键。笔记本电脑的顶排 F 键可能还需要同时按 **Fn**。你也可以在启动器的**热键**标签页选择其他救援键。

遇到其他问题？请[提交 issue](https://github.com/ikeepcalm/pacific-together/issues)。在**两台**电脑的启动器中点击 **Copy logs（复制日志）**，把 zip 连同当时正在做什么一起附上。请在重启游戏前操作，因为日志会被覆盖。

## 卸载

打开 `PacificTogether.exe` 并点击 **Uninstall（卸载）**。存档不会被改动。卸载会删除整个 `ue4ss` 文件夹，因此也会移除其他 UE4SS 模组。每次安装前都会先把存档备份到启动器旁边的 `backup\PacificDrive-saves-backup-<date>.zip`。

## 支持模组

Pacific Together 永远免费。如果你喜欢它并希望它继续发展，可以在 **[Patreon](https://www.patreon.com/cw/ikeepcalm)** 支持开发 ❤️

## 致谢

- 基于 [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) 构建。
- Pacific Drive 由 Ironwood Studios 制作。这是粉丝项目，与 Ironwood Studios 没有关联，也未获其认可。模组不包含游戏文件。

## 面向开发者

- 源代码使用 MIT 许可。
- 版本历史：[CHANGELOG.md](CHANGELOG.md)（中文摘译见 [CHANGELOG.zh.md](CHANGELOG.zh.md)）。
- 编译与发布命令速查：[BUILDING.md](BUILDING.md)。
- 安装、构建和测试流程：[docs/DEVELOPING.md](docs/DEVELOPING.md) 和 [docs/TESTING.md](docs/TESTING.md)。
- 计划范围与待办：[docs/PLAN.md](docs/PLAN.md) 和 [docs/TASKS.md](docs/TASKS.md)。发布步骤：[docs/RELEASING.md](docs/RELEASING.md)。
