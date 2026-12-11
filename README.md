# SaveSync

<p align="center">
  <img src="assets/icon.png" width="96" alt="SaveSync">
</p>

<p align="center">
  <b>GTA6 · larp 存档同步 / 键位迁移 / 存档体检与修复</b><br>
  在多套 larp 构建之间切换，存档和键位再也不用重配一遍。
</p>

<p align="center">
  <b>🔧 搬过存档、换过构建？进游戏先试存一次 —— 存不上就点「修复保存存档」。</b><br>
  <sub>larp 存档结构不合规时保存会静默失败，不报错也不写盘。<a href="#️-先做这一步确认你的存档能正常保存">详见下方三步排查</a></sub>
</p>

<p align="center">
  <img alt="platform" src="https://img.shields.io/badge/platform-Windows%2010%20%7C%2011%20x64-0078D4">
  <img alt="runtime" src="https://img.shields.io/badge/runtime-PowerShell%205.1%2B-5391FE">
  <img alt="license" src="https://img.shields.io/badge/license-SNCL--1.0-orange">
  <img alt="version" src="https://img.shields.io/badge/version-v2.0.1-brightgreen">
</p>

---

## 最近更新

### v2.0.1 —— 界面重做为主体型

> 只动界面，同步 / 体检 / 键位逻辑一行没改；存档数据格式完全向后兼容，v2.0.0 用户直接覆盖 exe 即可。

**外观**

- 整体改成**苹果式纯白 + 浅灰面板**：窗口底色 `#F5F5F7`，顶栏与状态栏纯白分隔，主色由近黑换成苹果蓝 `#0071E3`
- 按钮改为圆角 8px 的描边胶囊，主操作（「同步」「修复保存存档」）为实心蓝，悬停 / 按下有明确反馈
- 标签页改为**分段控件（segmented control）**：三个标签装在一只灰色药丸里，选中项白底浮起
- 三个页面的内容全部收进一张**白色圆角 12px 大卡片**，页面留白统一，不再出现"灰白方块 / 内容贴边"
- 输入框与下拉框圆角 9px、聚焦时描边变蓝；滚动条改为 10px 细窄滑块，去掉了系统灰色箭头
- 表格行高 32、表头字号收紧、选中行改为浅蓝底 `#EAF3FE`

**可用性**

- 修掉**表格里单选 / 勾选框被裁掉下半截**的老毛病：不再依赖系统 Aero 缺省模板（最小 21×21，在 32px 行里必被 DataGridCell 裁切），改成自绘矢量模板（16×16 圆环 + 圆点 / 16×16 方框 + 对勾）
- 修掉**选中行文字变白看不清**：行选中不再走系统蓝底白字，改为浅底深字
- 列表加载后**自动选中首行**并滚入视野，不再出现"圆点落在空行上、看不出选了谁"
- 按钮获得焦点时不再出现系统虚线框

**其它**

- 打包链路修正：`build\make-release.ps1` 支持 `-Exe` 显式指定，找不到 exe 时会明确报错而不是静默打出错包
- 发布包只含 `SaveSync.exe` + `README.md` + `LICENSE`（约 78 KB）；源码留在仓库 `src\`，想改自己 `git clone`
- exe 版本资源修正为 `FileVersion 2.0.1.0` / `Copyright = SNCL-1.0`，不再出现本机路径字样

### v2.0.0 —— 第一个正式版

- 存档同步：逐对象取最高版本 / 指定母本两种策略，预演 → 落位 → 一键回滚
- 存档体检与修复：**治「游戏里点保存没反应」**，自动搬出混进的 `saves.before-*`、合并重复 `vN`、修 ASAV 头
- 键位迁移：`controls.ini`（v1.3.x）⇄ `bindings.ini`（amd-4.6.x / v1.2.x）语义互转
- 导入导出：`.gtasaves` 整份存档包、`.gtakeys` 键位包
- 任意目录识别：扫描 / 深度扫描 / 选目录三种方式，兼容其它 larp 启动器目录名

---

## 这是什么

[larp](https://github.com/larpcity/larp) 是一个把 GTA6 桌面版跑在 Windows 上的模拟层。它有好几套构建同时存在于社区里 —— `larp amd-4.6.x`、`LarpCity v1.3.x`、`v1.2.x` …… 每套构建都有自己的游戏目录，存档、键位、设置各存各的。

于是日常变成了这样：

- 在 amd-4.6 里推了两小时主线，想换 v1.3.0 试试新功能 —— 存档不在那边，得手动找目录、挑版本、复制、祈祷别搞坏
- 两代构建的键位格式**根本不一样**（一个用 `MoveUp = W`，一个用 `sprint = SPACE`），换构建等于重新配一遍 60 多个键
- 好不容易把存档搬过去，游戏里点「保存游戏」却什么都不发生 —— 不报错、不写盘、日志一个字都没有

**SaveSync 把这三件事一次做完。** 一个双击就能跑的 exe（200 KB，内嵌 PowerShell 单文件），不联网、不装运行库、不碰游戏本体。

> 只操作 `data\7952987A\saves` 和键位 ini。每次写入前自动整份备份，随时一键回滚。

> **刚装好、刚搬过存档？先跳到下面的 [确认存档能保存](#️-先做这一步确认你的存档能正常保存) —— 这一步不做，后面的同步都是白忙。**

---

## ⚠️ 先做这一步：确认你的存档能正常保存

**把存档搬到新构建、或者从别人的存档包导入之后，第一件事是进游戏试存一次，别急着玩。**

larp 有一个不会告诉你的脾气：存档树只要有一处不合规，游戏里点「保存游戏」就**完全静默地失败** —— 没有报错弹窗，`saves` 目录不出现新的 `vN`，`play.log` 里也不会留下任何一行。你会以为存上了，实际上两小时的进度一秒没写进去。

所以拿到这个工具后，正确顺序是这样：

### 第一步：进游戏试存

1. 启动游戏，进到能存档的界面（暂停菜单 / 手动存档点）
2. 点一次「保存游戏」
3. 正常等待进度条走完，然后**退出游戏**

### 第二步：确认到底存上了没有

有两种看法，任选一种：

- **用 SaveSync 看** —— 打开界面，「存档同步」页点 **扫描**，看目标目录的「最长版本」和「最后写入」有没有变。
- **直接看目录** —— 进 `<游戏目录>\data\7952987A\saves\`，看对应对象目录下有没有出现一个新的 `vN` 文件夹。

版本号没变、时间还是旧的 → **没存上**，走第三步。
版本号加了 1 → 存上了，可以放心玩。

### 第三步：存不上就用「修复保存存档」

回到 SaveSync 的「存档同步」页，按钮行里：

1. 先点 **体检存档** —— 只读不写，会把所有问题一条条列在下面的表格里，最后一列标「正常 / 问题 / 缺」
2. 再点 **修复保存存档** —— 确认后自动处理，会先把整份 `saves` 留底成 `saves.before-repair-<时间戳>`

修完再回游戏试存一次，这次就能存上了。

> **修复只动结构，不动数据。** 它搬走的杂物、移走的旧版本、补回的 `manifest` 都还在原地的 `saves.junk-*` / `saves.stale-*` / 备份目录里，一个字节都没删。结构本来就干净时，它什么都不做。

### 什么情况会导致存不上

| 症状 | 原因 |
| --- | --- |
| `saves` 里混进了 `saves.before-sync-*` 之类的目录 | 同一容器 ID 被枚举两次，游戏拒绝提交 |
| 一个对象目录下同时有 `v13` 和 `v14` | 游戏只认唯一的最高版，其余算「不完整提交」 |
| `vN` 里缺 `manifest` / `0` / `1` | 复制过程中丢文件 |
| `vN\1` 记的长度或时间戳与 `vN\0` 的 ASAV 头对不上 | 手改或跨版本复制时漏改 |

前两条是**最常见的**：用文件管理器手动复制存档、或者把备份目录直接扔在 `saves` 里，几乎必然踩中。

---

## 下载

到 **[Releases](../../releases/latest)** 下 `SaveSync-v2.0.1-win-x64.zip`，解压双击 `SaveSync.exe`。

- 包内只有三样：`SaveSync.exe`（200,704 B）+ `README.md` + `LICENSE`，解压即用
- 无需安装，无需管理员权限
- 无需 PowerShell 7 —— 系统自带的 5.1 就能跑
- 系统要求：Windows 10 / 11 x64

包里的 `SHA256SUMS.txt` 可用于校验：

```powershell
Get-FileHash .\SaveSync-v2.0.1-win-x64.zip -Algorithm SHA256
```

---

## 界面

> 下图为 v2.0.1 的苹果白界面：顶栏 + 分段控件 + 主内容卡片三段式布局。

<table>
  <tr>
    <td align="center"><img src="docs/screenshot-saves.png" alt="存档同步"></td>
    <td align="center"><img src="docs/screenshot-keys.png" alt="键位迁移"></td>
  </tr>
  <tr>
    <td align="center"><b>存档同步</b><br>逐对象比版本，勾选目标，预演后落位</td>
    <td align="center"><b>键位迁移</b><br>两代格式语义互转，写前备份</td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshot-io.png" alt="导入导出">
  <br><b>导入导出</b>　整份存档包 / 键位包，自带备份留底
</p>

---

## 三个核心功能

> 排名不分先后，但**上手顺序有讲究**：先把存档修到能存（功能二），再同步（功能一），键位随时（功能三）。

### 一、存档同步 —— 逐对象取版本

larp 的存档不是一个文件，是**五个独立对象**，每个对象各自有版本号序列：

| 对象 | 装什么 |
| --- | --- |
| `Player` | 角色本身 |
| `SARC0000` / `SARC0001` | 主存档槽 A / B |
| `SARC0015` | 自动存档槽 |
| `SettingsProfileSettings` | 已解锁项与档案设置 |

它们在磁盘上是这个形状：

```
data\7952987A\saves\0009000000000001\00000000-0000-0000-0000-00007952987a\
    Player~333dc56ddffd8ea0\      v10\ v11\ v16\     ← 每个 vN 是一次快照
    SARC0015~f3ad35e1a05a7da0\    v34\ v40\ v119\
    ...
```

SaveSync 扫描时把每个目录的五个对象**分别**比一遍版本，然后给你两种对齐方式：

| 策略 | 行为 | 什么时候用 |
| --- | --- | --- |
| **每个对象取最长的** | A 目录的 `Player=v16` 配 B 目录的 `SARC0015=v119` | 各构建玩的进度不一样，想把最新拼一起 |
| **全部从指定母本复制** | 选一个目录当母本，整份覆盖到其它目录 | 只想让所有构建用同一套存档 |

同步前把目标整份 `saves` 备份成 `saves.before-sync-<时间戳>`，界面上一个**回滚上次**按钮直接还原。

### 二、存档体检与修复 —— 治「点了保存没反应」

这是 v2.0 的新功能，也是最费劲的部分。**如果你还没确认过自己的存档能不能存，回去看 [上面那一节](#️-先做这一步确认你的存档能正常保存)。**

症状：游戏里点「保存游戏」，界面毫无反应。没有报错弹窗，`saves` 目录不出现新 `vN`，`play.log` 里一个字都没有。

原因在 larp 的 `xgamesave` 模块：它把存档写入模拟成「提交事务」。只要存档树有任何一处不符合它的期望，提交阶段就静默放弃 —— 不抛异常、不写日志、不告诉你为什么。

会触发静默拒绝的情况：

| 症状 | 为什么 |
| --- | --- |
| `saves` 里混进了 `saves.before-sync-*` 这种目录 | 同一容器 ID 被枚举两次 |
| 一个对象目录下同时有 `v13` 和 `v14` | 游戏只认唯一的最高版，其余算「不完整提交」 |
| `vN` 里缺 `manifest` / `0` / `1` | 复制过程中丢文件 |
| `vN\1` 记的长度或时间戳与 `vN\0` 的 ASAV 头对不上 | 手改或跨版本复制时漏改 |

**体检存档** 只读不写，把问题一条条列出来。**修复保存存档** 先整份留底成 `saves.before-repair-<时间戳>`，再逐项处理：

- 杂物搬到 `saves.junk-*`
- 多版本只保留最高版，旧的移到 `saves.stale-*`
- 补回缺失的 `manifest`
- 把 `1` 里记的文件长度和时间戳对齐 `0` 的 ASAV 头

**不删任何 `0` 数据体**。结构本来就干净时不做任何改动（实测二次点击动作数为 0）。

<details>
<summary><b>ASAV 头判定口径（逆向细节，展开看）</b></summary>

存档对象以 `ASAV` v2 容器格式存放，头部布局：

| 偏移 | 类型 | 含义 |
| --- | --- | --- |
| `+0x00` | char[4] | `ASAV` |
| `+0x04` | u32 | 版本 = 2 |
| `+0x08` | u32 | 类型：1 = SARC，2 = SettingsProfile，3 = Player |
| `+0x0C` | u32 | flags（3 或 1） |
| `+0x18` | u32 | 末尾有效长度 |
| `+0x1C` | u32 | **见下方注意** |
| `+0x20` | u32 | unix 时间戳（等于文件 mtime） |
| `+0x28` | UTF-16 | 槽位名（如「(自动保存)」） |
| `+0x128` | ASCII | 对象名 |
| `+0x180` | - | 压缩 payload 起点 |

**注意 `+0x1C`：** 只有 `Player`(type=3) 和 `SettingsProfileSettings`(type=2) 这里才是文件长度；`SARC*`(type=1) 那里是**压缩流末端偏移**，恒比文件大 730 KB 左右。早期版本把它当长度校验，误报了一堆「损坏」—— 现在按类型跳过。

</details>

### 三、键位迁移 —— 两代格式互转

| 构建 | 文件 | 格式 |
| --- | --- | --- |
| LarpCity v1.3.x | `controls.ini` | 语义动作名：`move_up = W`、`sprint = SPACE`、`menu = ESC, F10` |
| larp amd-4.6.x / v1.2.x | `bindings.ini` | 手柄键名：`MoveUp = W`、`RT = Mouse1`、`A = Shift, Enter` |

SaveSync 内置双向映射表，自动识别两种格式，**对比差异**先看会改哪些键，确认后**迁移到目标**。写前备份成 `.bak-<时间戳>`。

映射是**语义**级的，不是逐字复制：两套格式的动作集合不同，能对上就转，对不上就保留目标原值。

---

## 导入导出

- **存档包 `.gtasaves`** —— 把某个目录的整份存档打成 zip，或灌回任意目录（导入前目标现存存档备份成 `saves.before-import-<时间戳>`）。换机、分享、留档都行。
- **键位包 `.gtakeys`** —— 键位配置存成 JSON（两种格式都能存），一键恢复到任意目录。分享自己的键位方案用这个。

---

## 命令行

GUI 只是壳，所有功能命令行都能跑：

```powershell
# 只读预演：扫描并列出所有 larp 目录 / 存档版本 / 键位文件，不写任何东西
SaveSync.exe -SelfTest -Root D:\

# 全场取最高版同步
SaveSync.exe -Auto -Mode Longest

# 以某个目录为母本同步
SaveSync.exe -Auto -Mode Single -Source larp-amd-4.6.1 -Targets "larp-v1.3.0,larp-v1.2.4"

# 回滚（可一次多个备份）
SaveSync.exe -Restore D:\larp-amd-4.6.1\data\7952987A\saves.before-sync-20261209-191756

# 键位迁移 / 导出 / 导入
SaveSync.exe -MigrateKeys -Source larp-v1.3.0 -Targets larp-amd-4.6.1
SaveSync.exe -ExportKeys  -Source larp-v1.3.0 -Out keys.gtakeys
SaveSync.exe -ImportKeys  -Pack keys.gtakeys -Targets larp-amd-4.6.1

# 存档包导出 / 导入
SaveSync.exe -ExportSaves -Source larp-amd-4.6.1 -Out backup.gtasaves
SaveSync.exe -ImportSaves -Pack backup.gtasaves -Targets larp-v1.3.0
```

| 参数 | 说明 |
| --- | --- |
| `-Root <盘符>` | 扫描根，默认 `D:\` |
| `-SelfTest` | 只读预演，不写任何东西 |
| `-Auto` | 全自动，不开界面 |
| `-Mode Longest\|Single` | 同步策略 |
| `-Source <目录名>` | 母本目录名（`-Mode Single` 时必填） |
| `-Targets <名1,名2>` | 目标目录名，逗号分隔 |
| `-Restore <备份路径...>` | 从备份回滚，可多个 |
| `-MigrateKeys` | 迁移键位 |
| `-ExportKeys` / `-ImportKeys` | 键位包导出 / 导入 |
| `-ExportSaves` / `-ImportSaves` | 存档包导出 / 导入 |
| `-Out <文件>` / `-Pack <文件>` | 导出目标 / 导入源 |

---

## 游戏目录怎么认

不看启动器叫什么，只看目录里有什么：

1. `<目录>\data\7952987A\`（存档容器，主判据）
2. `<目录>\bin\larp.exe` 或 `bin\LarpCity*.exe`
3. 特征文件：`game-dir.txt` / `BUILD.txt` / `bindings.ini` / `controls.ini`
4. 目录本身就是 `data` / `7952987A` / `saves`

顶栏 **扫描** 只扫选中盘的一层；**深度扫描** 往下找 4 层，`Steam\steamapps\common\...` 这种深路径也能挖出来；**选目录…** 直接指到某个游戏包。

---

## 安全性

- 只写 `data\7952987A\saves` 下的内容，别的一律不碰
- 不动 `options.ini` / `settings.ini` / `bin\larp.exe` / Menyoo 修改器
- 每次写入前整份备份，命名带时间戳，随时可回滚
- **不联网，不收集任何数据**

---

## 从源码运行

源码是 6 个模块，`src\SaveSync.ps1` 是入口：

```powershell
# PowerShell 7+
pwsh -NoProfile -STA -File .\src\SaveSync.ps1

# 系统自带 5.1
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\src\SaveSync.ps1
```

### 源码结构

| 文件 | 职责 |
| --- | --- |
| `src/SaveSync.ps1` | 入口、参数、存档同步核心（`Find-LarpDirs` / `Get-SaveMap` / `Get-SyncPlan` / `Invoke-Sync` / `Restore-Backup`） |
| `src/KeyMap.ps1` | 键位核心：手柄键名 ↔ 语义动作名双向表、ini 读写、`.gtakeys` 导入导出 |
| `src/SavePack.ps1` | 存档包 `.gtasaves` 打包与解包、**体检 `Get-SaveHealth` 与修复 `Repair-SaveBox`** |
| `src/SavePackScan.ps1` | 读取 `.gtasaves` 内的对象清单，用于导入前版本比对 |
| `src/gui.xaml.ps1` | WPF 界面（白色现代简约主题） |
| `src/gui.logic.ps1` | 界面事件绑定 |
| `build/assemble.ps1` | 把 6 个模块内联成单文件 `build\SaveSync.ps1`（本地构建用，未入库） |
| `build/make-exe.ps1` | 用 [PS2EXE](https://www.powershellgallery.com/packages/ps2exe) 打包成 exe（本地构建用，未入库） |
| `build/make-release.ps1` | 生成 `dist\SaveSync-v*-win-x64.zip` 与 `SHA256SUMS.txt` |
| `tests/SaveSync_Test.ps1` | 端到端测试（造假目录，19 项断言：选源 / 备份 / 回滚 / 落位 / 修复 / 目录识别） |

### 自己编 exe

```powershell
.\build\assemble.ps1      # → build\SaveSync.ps1（单文件）
.\build\make-exe.ps1      # → build\SaveSync.exe
.\build\make-release.ps1  # → dist\SaveSync-v*-win-x64.zip
```

打包前会剥掉 `#requires -Version 7.0`，否则只有 5.1 的目标机会拒绝启动。

### 跑测试

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\SaveSync_Test.ps1
```

---

## 已知限制

- 只处理 larp 的目录约定，原生 GTA6 存档目录不考虑
- 键位迁移是语义映射不是逐字复制，对不上的动作保留目标原值
- 无控制台 exe 不回传退出码（PS2EXE 特性），自动化脚本里请靠输出文件或后续状态判断
- ASAV v2 格式是逆向出来的，游戏大版本更新后可能有新字段 —— 但同步逻辑只搬目录不解析内容，不受影响
- 「修复保存存档」处理的是**结构**问题；如果修完仍然存不了，说明是游戏自身逻辑问题，不是存档树的事

---

## 存档存不上？三句话

1. **进游戏点一次「保存游戏」**，退出，看 `saves` 里有没有新的 `vN` 目录。
2. 没有 → 回 SaveSync 点 **体检存档**，看问题列表（大概率是混进了 `saves.before-*` 目录，或同一对象有两个 `vN`）。
3. 点 **修复保存存档**，再回游戏试存。

修完还存不上，就不是存档树的问题了，去 larp 那边反馈。

---

## 许可

**SaveSync 非商业许可证 v1.0（SNCL-1.0）** —— 禁止商业用途，详见 [LICENSE](LICENSE)。

- ✅ 个人使用、学习研究、修改、非商业再分发（须保留版权声明与本许可证全文）
- ❌ 售卖、出租、打包进付费产品、用于商业服务、预装到售卖的硬件、以本软件提供托管或 SaaS
- 商业授权须与版权所有者另行签订书面协议（见 LICENSE 第 4 条）

`SPDX: LicenseRef-SNCL-1.0`（非 OSI 认证许可证）