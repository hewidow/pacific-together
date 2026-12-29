# 编译与发布指南（Build & Releasing）

维护者用的命令清单。详细规范见 [DEVELOPING.md](../../DEVELOPING.md)、[TESTING.md](../../TESTING.md) 和 [RELEASING.md](../../RELEASING.md)。

## 环境要求

- Windows 10/11、Git、PowerShell（Windows 自带 5.1 即可）、Python（运行测试用）
- Pacific Drive（Steam，v1.15.0，构建号 21896301）
- 编译 native 层需要：
  - Visual Studio 2022 Build Tools（C++ 工作负载）：`winget install --id Microsoft.VisualStudio.2022.BuildTools --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"`
  - Rust：`winget install --id Rustlang.Rustup`，然后 `rustup default stable-msvc`
  - Ninja（CMake 配置时用；`winget install --id Ninja-build.Ninja`）
  - GitHub 账号已关联 Epic Games 并接受 `EpicGames` 组织邀请（UE4SS 的 `UEPseudo` 依赖是私有仓库）
  - GitHub CLI：`winget install --id GitHub.cli`，然后 `gh auth login`、`gh auth setup-git`
  - `git config --global core.longpaths true`（UE4SS 子模块路径超过 260 字符）
- 打包需要钉住的 UE4SS 压缩包放到 `local/cache/ue4ss/zDEV-UE4SS_v3.0.1-1181-g83330635.zip`（SHA-256 `82378CD7F679D055026286F11347355AC67C712F21EB892060C902BB0184B907`）：
  - 有 gh：`gh release download experimental-latest -R UE4SS-RE/RE-UE4SS -p "zDEV-UE4SS_v3.0.1-1181-g83330635.zip" -D local/cache/ue4ss`
  - 或从 <https://github.com/UE4SS-RE/RE-UE4SS/releases>（experimental 通道）下载同名文件放到该目录。

## 1. 获取代码

```powershell
git clone https://github.com/ikeepcalm/pacific-together.git
cd pacific-together
git remote -v
```

只在需要编译 C++ 时才拉子模块（`native/RE-UE4SS` 固定在上游 `8333063`，对应 UE4SS 版本 `UE4SS_v3.0.1-1181-g83330635`）：

```powershell
git -c url."https://github.com/".insteadOf="git@github.com:" submodule update --init --recursive
```

- 仓库很大、网速慢时可在前面加 `--depth 1`；子模块更新后若报 `could not get a repository handle`，删掉对应子模块目录和 `.git\modules\<path>` 再重试。
- `UEPseudo` 报 `Repository not found`：把 GitHub 账号关联 Epic 并接受 `EpicGames` 组织邀请，然后 `gh auth login`（HTTPS）、`gh auth setup-git`；可用 `gh api repos/Re-UE4SS/UEPseudo --jq .full_name` 验证访问权限。
- 只改 Lua、不编译 C++ 时可以跳过子模块：从匹配的 dev 预览 zip 解出 `game/ue4ss/Mods/PacificTogetherNative/dlls/main.dll`，放到 `mod/PacificTogetherNative/dlls/`。

## 2. 编译

### 2.1 native 层 + 模组 DLL

```powershell
tools\build-native.cmd
```

产物在 `mod/PacificTogetherNative/dlls/main.dll`（UE4SS + PacificTogetherNative 一起构建）。

### 2.2 只改 C++ 时快速重编

已有主 checkout 的 `native/build` 时，可以复用其编译/链接模板（默认 `-MainBuild native\build`）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-mod-fast.ps1
# 打包用的公共版（去掉测试专用函数）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-mod-fast.ps1 -Public -Root . -MainBuild native\build
```

### 2.3 只改 Lua

Lua 脚本在 `mod/PacificTogether/Scripts/`，会被直接复制进安装包。语法检查可用任意 Lua 5.3 解析器（本机有 `local/lua-check` 时：`node local/lua-check/parse-check.cjs mod\PacificTogether\Scripts`，不入库）。

### 2.4 只重新编译启动器

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\package\build-app.ps1 -Out local\launcher-check\PacificTogether.exe
```

使用 Windows 自带的 .NET Framework `csc.exe`，不需要 Visual Studio；脚本已带 `/codepage:65001`，可包含中文字符串。

截图自检（tab 0=游戏、1=更新内容、2=已知限制、3=测试指南、4=热键）：

```powershell
local\launcher-check\PacificTogether.exe --shot local\shot.png --tab 4 --lang zh --scale 1.25
```

（要读取文档标签页时，把 exe 放到和 `README.txt`、`GUIDE.md`、`CHANGELOG.md` 以及 `i18n\zh-CN\` 同级的目录，例如打包后的 `dist\...\`。）

### 2.5 测试

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\setup-test.ps1            # 生成 C:\PacificTogetherTest 隔离副本
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-test.ps1 -Scenario boot
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-suite.ps1             # 全量回归（发版前必须，见 docs/RELEASING.md）
```

## 3. 打包预览版

### 版本号

`mod/PacificTogether/Scripts/common.lua` 里的 `MOD_VERSION` 决定包名和安装版本：

- `MOD_VERSION = "<版本>"` → `PacificTogether-<版本>-dev-<短commit>`

打包前确认 `PROTOCOL_VERSION`（联机协议）和 native 的 `NATIVE_VERSION`（`dllmain.cpp`）是否需要一起改；同步 `CHANGELOG.md`、`docs/i18n/zh-CN/CHANGELOG.md`、`README.md`、`docs/i18n/zh-CN/README.md`、`tools/package/README.txt`、`tools/package/i18n/zh-CN/README.txt`、`tools/package/GUIDE.md`、`tools/package/i18n/zh-CN/GUIDE.md`、`docs/RELEASING.md` 与 `tools/package/app/Launcher.cs` 里的版本号。

### 提交后再打包

`package.ps1` 要求 `mod/` 没有未提交改动（保证包名和内容对应）：

```powershell
git add -A
git commit -m "说明本次修改"
```

### 打包

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\package\package.ps1
# 或指定 UE4SS zip：
powershell -NoProfile -ExecutionPolicy Bypass -File tools\package\package.ps1 -UE4SSZip <path>\zDEV-UE4SS_v3.0.1-1181-g83330635.zip
```

产物：

```text
dist\PacificTogether-<label>-<短commit>.zip          GitHub 用（含启动器）
dist\PacificTogether-<label>-<短commit>-nexus.zip    Nexus 用（不含启动器）
dist\PacificTogether-<label>-<短commit>\             未压缩目录
dist\SHA256SUMS.txt                                  两个 zip 的 SHA-256
```

脚本会解压钉住的 UE4SS、调用 `tools\build-mod-fast.ps1 -Public` 生成公共版 `main.dll`、复制中文文档到 `i18n\zh-CN\`、编译启动器、再用 `tar` 打 zip。修改 native 代码后请先按第 2 节更新构建产物。

### 校验安装包

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-launcher-package.ps1 `
  -Installer dist\PacificTogether-<版本>-dev-<短commit>.zip `
  -GameExe "D:\SteamLibrary\steamapps\common\Pacific Drive\PenDriverPro\Binaries\Win64\PenDriverPro-Win64-Shipping.exe"
```

该测试在隔离目录里验证 zip 结构、启动器、安装器、`join.txt` 等，不会改真实游戏或存档。它不会验证真实双人手玩，也不证明包里的 `main.dll` 来自当前 commit（`-Public` 构建由 `package.ps1` 负责）。

## 4. 发版前检查清单（摘要）

- 在合并后的候选提交上跑完整回归套件（`tools\run-suite.ps1`），记录 summary；新玩法检查要有失败的 mutation 验证；核心场景在 150 ms 延迟、2% 丢包下通过。
- 人工完整流程手玩 + 双账号 Steam 加入验证（历史通过不能代替新构建）。
- 更新 CHANGELOG；确认游戏版本/哈希与 [CLAUDE.md](../../../CLAUDE.md) 一致，确认钉住的 UE4SS 压缩包哈希。
- 1.0 前完成两小时 soak 和防火墙外崩溃上传证明。
- 生成 Release 说明、上传两个 zip 与 `SHA256SUMS.txt`，标记 prerelease（1.0 前）。

## 5. 常见报错

- `Resolve-Path : Cannot find path '...\local\cache\ue4ss\zDEV-UE4SS_v3.0.1-1181-g83330635.zip'`：按环境要求下载钉住的 UE4SS zip 到 `local/cache/ue4ss/`，或给 `package.ps1` 传 `-UE4SSZip`。
- `build the native layer first`：先运行 `tools\build-native.cmd` 生成 `mod\PacificTogetherNative\dlls\main.dll`。
- `mod/ has uncommitted changes; commit first...`：先提交 `mod/` 下改动再打包。
- 报“无法加载文件…未对文件进行数字签名”(UnauthorizedAccess)：PowerShell 默认执行策略禁止运行未签名脚本，按本文命令加 `-NoProfile -ExecutionPolicy Bypass`，或先执行 `Set-ExecutionPolicy -Scope Process Bypass`。
- `ninja not found`：`tools\build-mod-fast.ps1` 会依次查 `native\build\CMakeCache.txt` 的 `CMAKE_MAKE_PROGRAM`、PATH、VS 自带路径；也可以把 ninja 加入 PATH，或重新运行 `tools\build-native.cmd`。
- `UEPseudo` 仓库找不到：见第 1 节的 Epic 关联 / `gh auth setup-git` 步骤。
- 子模块拉取中断：`git submodule update --init --recursive --depth 1`；若仍有 `could not get a repository handle`，删除损坏的 `native\RE-UE4SS` 和 `.git\modules\native\RE-UE4SS` 后重试。
