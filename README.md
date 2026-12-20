# mpv 便携配置整合包

一套面向 Windows 的现代、开箱即用 [mpv](https://github.com/mpv-player/mpv) 播放器配置方案。在轻量化与高画质的基础上，重点补齐了**网络流 / Emby 悬浮缩略图**、**可视化书签**、**实时网速监控**、**自动弹幕**以及**双右键菜单切换**等高频实用体验。

---

## 功能特性

### 1. 本地 + 网络流 / Emby 进度条悬浮缩略图
- 鼠标悬浮在进度条上即可实时预览缩略图（`thumbfast`）。
- 内置自研本地共享缓存代理 [mpv-stream-cache](https://github.com/PiliPili-Squad/mpv-stream-cache)（`portable_config\bin\mpv-stream-cache.exe`），播放 Emby 或各类网络直链时直接复用已缓冲数据生成缩略图，**不消耗额外上游流量**。

### 2. 可视化书签（`visual_bookmark`）
- 内置自研 [mpv-visual-bookmark](https://github.com/PiliPili-Squad/mpv-visual-bookmark) 插件：
  - `g` 添加当前进度书签、`Ctrl+g` 添加文件书签、`h` 打开可视化缩略图网格；
  - 在进度条任意位置**右键**即可增删该时间点书签（同位置再次右键删除）；
  - 网络流支持先对未缓冲进度打书签，后续缓冲经过时自动补齐缩略图；
  - 操作贴合 Windows 习惯：单击选中、双击跳转、`Ctrl+a` 全选、`Ctrl+左键` 多选、`F2` 修改备注、`DEL` 删除、`Ctrl+f` 或 `/` 搜索。

### 3. 弹幕与网络流实时测速
- **弹幕系统（`uosc_danmaku`）**：支持自动匹配与多源搜索弹幕，右键菜单与底栏按钮一键开关与调延迟。
- **实时网速监控（`speed-monitor`）**：独立于 `uosc` 控件运行，播放网络流时在右下角控制栏正上方无框透明显示实时速率并随底栏同步显隐（缓存至片尾自动隐藏）；悬停查看详情提示，点击或按 `Shift+n` 展开折线测速详情卡。

### 4. 双右键菜单切换与便捷交互
- **单配置双菜单（`switch-input-conf`）**：基于 `uosc` 界面，按 `F9` 可随时在 **uosc 菜单** 与 **Windows 原生右键菜单（`dyn_menu`）** 之间切换，自定义快捷键只需维护一份 `portable_config\input.conf`。
- **增强手势与按键（`inputevent` + `evafast`）**：单击左键暂停、双击左键全屏、长按 `→` 丝滑倍速、长按 `空格` 2.5 倍速、待机状态按 `空格` 续播上次文件。

### 5. 个人覆盖层设计（无痛升级）
- `portable_config\mpv_user.conf` 在 `mpv.conf` 最末尾加载，拥有最高优先级。将本机独显指定、ICC 校色、个人窗口比例等覆写项放在此文件中，后续升级配置不会被覆盖。

---

## 快速开始

### 方式一：下载完整整合包（推荐，开箱即用）
1. 前往本仓库 **Releases** 页面下载最新压缩包并解压至任意目录（建议纯英文路径）。
2. 双击 `mpv.exe` 或直接将视频拖入窗口即可使用。

### 方式二：仅拉取本仓库配置
> 本 Git 仓库仅包含配置文件、脚本、着色器与小体积工具，不包含根目录大体积二进制（`mpv.exe`、`yt-dlp.exe` 等）。

1. 克隆本仓库或下载源码压缩包。
2. 运行根目录 `updater.bat` 自动下载 `mpv.exe` 与 `yt-dlp.exe`，或将 `portable_config` 文件夹直接复制到你已有的 `mpv.exe` 同级目录中。

### 设为 Windows 默认播放器
进入根目录 `installer` 文件夹，**右键以管理员权限运行** `mpv-install.bat` 即可完成文件关联与图标注册。

---

## 高频快捷键速查

> 按 `Ctrl+k` 可随时在播放器内唤起并搜索全部快捷键（单键默认为小写，大写一律显式标注 `Shift+`）。

![mpv 快捷键热力图](docs/keymap.svg)

<details>
<summary>展开文字版高频快捷键速查表（支持网页 Ctrl+F 搜索）</summary>

| 快捷键 | 功能说明 |
| :--- | :--- |
| `左键单击` / `空格` | 播放 / 暂停（待机时按 `空格` 续播上次文件） |
| `左键双击` / `Enter` / `f` | 全屏 / 退出全屏 |
| `右键` / `F9` | 打开菜单 / 切换 uosc 与原生右键菜单 |
| `长按 →` / `长按空格` | 临时倍速快进（松手恢复） |
| `←` / `→` / `Shift+←/→` | 快退 / 快进 5 秒（按住 `Shift` 精准跳转 1 秒） |
| `Shift+↑` / `Shift+↓` | 精准后退 / 前进 85 秒（跳 OP/ED） |
| `滚轮` / `9` / `0` / `m` | 调节音量 / 静音 |
| `g` / `Ctrl+g` / `h` | 添加进度书签 / 添加文件书签 / 打开视觉书签网格 |
| `进度条右键` | 在鼠标所指时间点快速增删书签 |
| `d` / `Ctrl+d` / `Ctrl+f` | 弹幕开关 / 弹幕总菜单 / 搜索弹幕 |
| `s` / `Shift+s` / `Alt+s` | 截图至剪贴板（含字幕 / 无字幕）/ 保存本地（含字幕） |
| `a` / `r` / `Shift+h` | 播放列表 / 最近播放 / 历史记录 |
| `w` / `e` / `j` | 选择音轨 / 选择字幕轨 / 开关字幕显示 |
| `Tab` / `Shift+n` | 开关统计信息面板 / 展开网络流测速详情卡 |
| `Alt+2` ~ `Alt+9` / `Ctrl+0` | 切换画质预设组 / 清空着色器 |

</details>

---

## 运行环境与依赖说明

- **系统要求**：Windows 10（1803+）/ Windows 11（64 位），系统自带的 `curl.exe` 与 `PowerShell` 即可满足弹幕拉取、剪贴板截图/粘贴、系统文件弹窗、系统代理读取等基础功能。
- **推荐安装 `ffmpeg`**（放入系统 `PATH`，或在对应 `.conf` 中填写绝对路径）：
  - **影响的功能**：
    1. **视觉书签（`visual_bookmark`）网格缩略图显示与后台补图**：网格中缩略图的 BGRA 渲染转码及本地视频非当前帧后台截帧均依赖 `ffmpeg`（未安装时书签仍可记录与跳转，但网格无法显示缩略图）；
    2. **导出内封字幕**（`portable_config\script-opts\sub_export.conf`）；
    3. **字幕自动时间轴同步 `Ctrl+Shift+m`**（需同时配合 `alass` 或 `ffsubsync`，见 `portable_config\script-opts\autosubsync.conf`）。
  - **不受影响的功能**：正常视频播放、弹幕加载、进度条悬浮缩略图（`thumbfast` 调用 `mpv.exe` 子进程，不依赖 `ffmpeg`）。
- **可选依赖 `yt-dlp.exe`**（Releases 整合包已内置，也可通过 `updater.bat` 下载）：仅在直接播放 YouTube、Bilibili、Twitch 等网页视频链接时需要；仅看本地视频或 Emby / 直链时无需安装。
- **杀毒软件误报说明**：`portable_config\bin\mpv-stream-cache.exe` 为自编译 Rust 本地代理程序（源码见 [mpv-stream-cache](https://github.com/PiliPili-Squad/mpv-stream-cache)），若网络流悬浮缩略图失效，请检查 Windows Defender 或杀软是否误拦截并添加放行。

---

## 上游脚本本地定制与升级注意事项

如果后续打算单独覆盖升级以下第三方脚本，请注意本整合包保留的少量定制点：

- **`uosc`（基于 `dyphire/mpv-config` 改版并同步上游最新代码）**：
  - 已完全移除网速控件侵入修改，可自由调整 `portable_config\script-opts\uosc.conf` 中的 `controls=` 与缩放比例。
  - 仅在 `scripts\uosc\elements\Timeline.lua`、`TopBar.lua` 与 `scripts\uosc\lib\utils.lua`（`serialize_chapter_ranges`）中保留了跳过 `[书签]` 伪章节前缀的最小过滤，以配合 `visual_bookmark` 的进度条书签刻度同步，同时避免书签干扰悬停/顶栏章节名或截断 OP/ED/SponsorBlock 进度条染色区间。如果覆盖升级为纯上游 `uosc` 且未重新合入该过滤，带原生章节的视频在添加书签后会在进度条/顶栏显示 `[书签]` 条目并可能截断章节染色（也可在 `visual_bookmark.conf` 中设置 `mark_bookmark_as_chapter=no` 零改代码规避）。
- **`recentmenu.lua`（最近播放记录）**：
  - 针对 Emby 与网络串流做了两处兼容性修复：① `split_path` 改用 `utils.split_path`，避免无扩展名或目录含 `.` 的流媒体链接拆分错乱；② `is_same_series` 跳过网络协议 URL，防止不同串流剧集被误判为同系列合并去重。覆盖升级上游 `recentmenu.lua` 时建议保留这两处修复。

---

## 致谢

感谢以下优秀的开源项目与社区贡献者：

- [ZBound/mpv_config](https://github.com/ZBound/mpv_config)
- [mpv-player/mpv](https://github.com/mpv-player/mpv)
- [tomasklaen/uosc](https://github.com/tomasklaen/uosc)
- [dyphire/mpv-config](https://github.com/dyphire/mpv-config)
- [hooke007/MPV_lazy](https://github.com/hooke007/MPV_lazy) & [mpv_doc-CN](https://github.com/hooke007/mpv_doc-CN)
- [po5/thumbfast](https://github.com/po5/thumbfast)
- [Tony15246/uosc_danmaku](https://github.com/Tony15246/uosc_danmaku)
