<img width="1536" height="1536" alt="Sandbox logo 2" src="https://github.com/user-attachments/assets/10f60b20-5336-4d12-a2ff-d35bbfc6ac96" />

👾 Sandbox

**Sandbox** 是一个 **声明式 Lua 沙盒运行时**。

App 本体是一个**空壳**：导航栏、每个页面的内容、主页顶栏按钮、对话框，乃至内嵌的 love2d
小游戏，**全部由一份 Lua 脚本目录声明式定义**。改脚本即改 App，无需重新编译。

它同时自带一套**默认皮肤**——一套基于内置 Ubuntu（proot）容器的 Lua 沙盒演示界面：
主页展示 Lua 运行时能力、动态贴图与 opencode Agent 环境管理，并提供文件管理、终端、画廊、
网络、love2d 小游戏、音乐和录音等完整示例页面，用来演示这套运行时能做什么。

> 一句话：把手机变成可以用纯 Lua 搭 UI、跑游戏、连网络、读写文件、播放音乐、管理容器环境，
> 并内置 AI coding agent 的可编程沙盒。

---

## 🧱 三层结构

| 层 | 位置 | 作用 |
| --- | --- | --- |
| Flutter 宿主 | `lib/` | 窗口、导航、终端、WebView、文件、设置、日志、玻璃渲染 |
| Lua 引擎 | `lib/core/lua/` | LuaJIT 2.1 + 声明式 UI 运行时 + `host.*` 原生能力 |
| 容器 | proot Ubuntu | 终端 / 软件安装 / 文件浏览 / opencode agent |

仓库目录：

```
lib/
  core/            Lua 引擎、love 桥、配置、服务（前台保活等）
  ui/              主页 / 终端 / WebView / 设置 / 日志 / love 画布
  l10n/ generated/ 多语言与生成代码
assets/
  scripts/         默认皮肤（随包发布的 Lua 脚本，首次启动释放到 App 脚本目录）
  backgrounds/     内置背景图（城市少女 / 蛋白石）
  audio_svc/       内置 headless love2d 音频引擎
packages/
  liquid_glass_widgets/  内置液态玻璃渲染（含 SkSL 着色器，离线可构建）
android/           包名 com.sandbox.app
```

---

## ✨ 核心能力

- **声明式 Lua UI** — `card / section / row / column / grid / list / tabs / textfield / slider …`
  一整套组件，写 Lua 表即得原生 Flutter 界面；`state` / `reactive` 两级响应式状态。
  `section` 默认呈现底部叠层玻璃托底卡片，Lua 中可传 `{ stacked = false }` 关闭。
- **love2d 画布** — `love{}` 把标准 love2d 工程当成普通 UI 组件嵌入页面，支持挂起 / 保留 /
  销毁三态生命周期、预热启动、横屏渲染、IME 输入、传感器、手柄，以及 UI ↔ 游戏双向消息通信。
- **网络** — `host.http`（含 SSE 流式、multipart 上传）、`host.websocket`、系统状态栏通知，
  可做「后台监听 → 通知提醒」类应用；宿主机内置本地 WebSocket 回声服务供离线演示。
- **文件与存储** — 完整文件 API、原生共享存储（按需申请权限）、键值持久化、内置 SQLite。
- **容器终端** — 内嵌 Ubuntu（proot）终端；`host.spawn` 把容器命令绑到按钮、流式输出到终端页，
  用 `ctx.running` 跟踪运行状态。
- **AI Agent（opencode）** — 容器内安装 [opencode](https://opencode.ai) v2 coding agent，
  支持在线 / 离线安装、本地 `opencode serve` 启动与配对登录 WebUI；
  脚本目录挂载到容器 `/app-lua-runtime`，配合 `agent/sandbox reload` 热重载生效。
- **音频与媒体** — 内置音频播放 / 录音 API，在线音乐搜索与本地歌词播放，并接入系统媒体会话
  （通知栏、锁屏、耳机 / 车机媒体按键控制）。
- **工具箱** — Base64 / Hex / URL 编码、MD5/SHA/HMAC、UUID、定时器、设备信息等原生能力。

脚本目录内的 `AGENTS.md` 是完整的 Lua API 开发文档。

---

## 🎨 界面与外观

设置 →「外观」可调，全部实时生效、持久化保存：

- **组件类型（6 种）**：选中颜色同步 / 米色 / 通透 / 水玻璃 / 毛玻璃 / 水晶，
  首次安装默认「水晶」。
  - 「选中颜色同步」跟随导航栏气泡选中颜色，「色调浓度」可在 30%～70% 之间调节（默认 40%）。
  - 「米色」以暖米色作为玻璃体颜色，「色调浓度」同样可在 30%～70% 之间调节（默认 30%）。
  - 「水玻璃」采用真实玻璃折射渲染（倒角高光、边缘色散与厚度），卡片与叠层底卡支持
    按压缩放 / 倾斜回弹抖动，并实时联动顶部 / 底部导航与弹出工具栏模糊。
  - 「毛玻璃」保留真实背景模糊，滚动时不抖动。
- **防抖动**：非「毛玻璃」组件类型可开关「防抖动」，控制按压 / 抖动动效。
- **玻璃参数**：色调浓度、主页卡片模糊度、二层卡片模糊、导航栏模糊（毛玻璃使用「背景模糊」）、
  玻璃厚度、色彩饱和度、折射率、玻璃边界、终端黑色遮罩。
- **工具栏联动**：「选中颜色同步」「米色」「水玻璃」下，终端 / WebUI 弹出工具栏与底部导航栏
  同步玻璃效果；其他风格保持原卡片玻璃表现。
- **选中颜色同步 + 选中黑色**：主页等默认字体（含外观设置页文字）切换为蓝色；
  其他玻璃风格或选中颜色保持不变。工具栏图标与终端字号在全部玻璃样式下保持纯黑。
- **背景图库**：内置城市少女 / 蛋白石两张背景 + 自定义图片，横向切换，卡片与导航共用同一张背板。
- **导航栏气泡**：选中颜色与气泡强度同时作用于顶部标签栏与底部导航，气泡内统一深色文字。
- **切换动效**：底部导航的选中气泡随点击**流水式滑动**（420ms `easeOutCubic`，
  滑动中横向拉伸、两端归零）。

---

## 🛠 构建

仅打包 `arm64-v8a`，`minSdk 26`，包名 `com.sandbox.app`。

```sh
flutter build apk --release --flavor normal --target-platform android-arm64 --no-tree-shake-icons
```

调试构建把 `--release` 换成 `--debug` 即可。

> **必须带 `--no-tree-shake-icons`**：Lua 层允许在运行时用任意图标名 / codepoint 动态构造
> `IconData`，不加该 flag 会被摇树裁掉，导致图标显示为方框。

Gradle 会把产物重命名为 `Sandbox-v{version}-{flavor}-{buildType}.apk`
（`android/app/outputs/apk/<flavor>/<buildType>/` 下），Flutter 另复制一份到
`build/app/outputs/flutter-apk/`。发布时同步到 `dist/` 并写入同名 `.sha1`。

> 全新包名不会自动迁移旧应用数据，升级前请先备份脚本目录。

---

## 📂 脚本目录结构

首次启动后，默认脚本释放到 App 的脚本目录（设置页可导入 / 导出整包 zip）：

```
scripts/
  main.lua          用户主脚本（入口：导航 / 页面 / 组件，自由定制）
  agent.lua         opencode v2 引擎：安装、启动、WebUI 配对托管
  agent/main.lua    Agent 入口（受保护、独立加载；改崩 main.lua 也不影响）
  agent/sandbox     容器侧 CLI：reload / ping / run / log
  sandbox/          内置库（audio_player.lua）
  AGENTS.md         完整 Lua API 文档
  apps/             loadlua 动态应用示例（时钟 / 调色板 / 算力演示）
  widgets/          loadlua 动态贴图样式（极光 / 极简 / 霓虹）
  games/            love2d 小游戏（每个子目录一个独立工程）
  music/            音乐页（在线搜索 / 本地播放 / 歌词 / API 设置）
  recorder.lua      录音页（录音 / 暂停 / 试听 / 保存 / 历史录音）
```

> `agent/.control`、`agent/lua.log` 是 App 运行时生成的控制通道与日志镜像，
> 不会随默认皮肤或项目 zip 发布。

脚本改动**不会自动生效**：点主页顶栏刷新键，或在容器里执行 `bash agent/sandbox reload`
（失败自动回退上一版快照）。

`agent/sandbox` 常用命令：

| 命令 | 作用 |
| --- | --- |
| `bash agent/sandbox reload` | 重载全部 Lua 脚本（带快照保护） |
| `bash agent/sandbox ping` | 确认宿主 App 正在运行 |
| `bash agent/sandbox run <file.lua>` | 在隔离引擎中试跑脚本，不影响正在运行的 UI |
| `bash agent/sandbox log [N]` / `log -f` | 查看最近 N 行 Lua 日志 / 持续跟随日志 |

---

## 🤖 默认皮肤

导航栏依次是：**主页、WebUI、文件、终端、画廊、网络、游戏、音乐、录音**。

| 页面 | 内容 |
| --- | --- |
| 主页 | love2d 动态 Hero + 探索能力入口 + 动态贴图 + Agent 环境（opencode）+ 关于 |
| WebUI | 内嵌网页标签，用来打开 opencode WebUI 或任意网页 |
| 文件 | 手机存储 / 容器 root 双域文件管理器，支持多选、复制、剪切、重命名、删除、实时刷新与 Markdown 预览 |
| 终端 | 容器里的安装 / 启动日志与命令行，`host.spawn` 的流式输出 |
| 画廊 | 组件演示：基础 / 交互 / 布局 / 反馈 / 动态加载 |
| 网络 | HTTP GET / WebSocket 回声 / 哈希编码工具箱示例 |
| 游戏 | 俄罗斯方块、跑酷、横屏、多指、物理、诊断、输入、线程、传感器等 love2d 示例 |
| 音乐 | 在线搜索 + 本地播放 + 歌词 + 系统媒体控件 + API 设置 |
| 录音 | 录音 / 暂停 / 试听 / 保存到 Download / 已保存录音管理 |

### 主页

- **Hero**：内嵌 `games/demo` love2d 动态贴图，展示 App 名称与版本。
- **探索能力**：四张入口卡片，分别跳转页面到「画廊」「网络」「文件」「游戏」。
- **动态贴图 (loadlua)**：通过 `loadlua` 按需加载 `widgets/` 下的三种样式模块
  「极光 / 极简 / 霓虹」，切换即替换，不常驻主脚本。
- **Agent 环境 (opencode)**：
  - **GitHub 代理**：内置多个镜像候选，可一键测速并自动选择最快代理，选择结果持久化；
    涉及 GitHub 的下载（uv 安装等）自动走代理前缀。
  - **环境安装**：按顺序管理「基础命令（sudo / git / curl）」「uv」「OpenCode」三步，
    每步显示安装状态，可单独安装 / 重装；支持**在线安装**与**离线安装**
    （本地选择 uv 压缩包 / 可执行文件、opencode 可执行文件或压缩包），进度实时输出到「终端」页。
- **关于**：说明主页顶栏按钮、设置页顶栏按钮、导航栏手势，提供 `AGENTS.md` 文档查看器与设备信息。

**主页顶栏**从左到右包含：重新加载 Lua 脚本、脚本定制（在 `/app-lua-runtime` 中启动 opencode）、
opencode AI 助手（在 `/root` 中启动 opencode）、应用设置。其中脚本定制与 opencode 助手按钮由
`agent/main.lua` 独立注册，即使 `main.lua` 改坏也仍然存在。

**设置页顶栏**提供：导入脚本 zip、导出脚本备份到下载目录、查看 Lua 运行日志。

### 各页面说明

- **WebUI**：基于标签页的内嵌浏览器；opencode 启动并配对后会在 WebView 标签页打开其 WebUI。
  在 Web 页面再次点击底部导航「WebUI」图标可唤起 Web 导航工具栏。
- **文件**：默认打开容器 `/root`，顶部显示当前路径与「Lua脚本目录」快捷入口；可切换「手机」共享存储
  与「root」域、进入多选模式、返回上级、粘贴剪贴板内容。多选后支持复制、剪切、重命名、
  新建文件夹、删除；列表实时轮询刷新，并标记 root 所有的文件。点击 `.md` 文件按 Markdown 渲染，
  其他文本按纯文本查看；手机存储权限仅在需要时申请，不会反复弹窗。
- **终端**：内置 Ubuntu（proot）终端；在终端页再次点击底部导航「终端」图标可显示更多操作。
  环境安装与 opencode 引擎启动日志都会流式输出到这里，也可直接执行 `agent/sandbox` 命令。
- **画廊**：五个页内标签——「基础」（打字机 reactive、排版、富文本、图标、头像 / 标签 / 角标、进度）、
  「交互」（按钮、开关 / 复选 / 单选、滑块 / 分段 / 下拉、输入框）、「布局」（grid / wrap /
  expansion / datatable）、「反馈」（Toast / 确认框 / 输入框 / 自定义对话框 / 底部菜单 / 系统通知）、
  「动态」（`loadlua` 整屏应用演示：时钟、调色板、算力·切走停、算力·后台续）。
  动态应用演示了 `loadlua`、`lifecycle`、`unload = "hidden" | "back"`、`dispose` 等按需加载与
  生命周期机制。
- **网络**：HTTP GET 请求与响应展示、WebSocket 连接 / 发送 / 断开与回声（默认指向内置本地回声
  服务器，无需外网）、MD5 / SHA-256 / Base64 / UUID 工具箱。
- **游戏**：九个 love2d 标签——「俄罗斯方块」（`keepalive = true` + 启动预热，切换页面进程保留）、
  「跑酷」（`keepalive = false`，切走即销毁，含得分事件与重开按钮）、「横屏」（顺 / 逆时针旋转渲染）、
  「多指」（多点触摸）、「物理」（Box2D）、「诊断」（引擎模块全面验证）、「输入」（IME 文字输入）、
  「线程」（3 个 worker 线程 + Channel 回传）、「传感器」（加速度计 / 陀螺仪）。
- **音乐**：三个页内标签——「在线搜索」（基于 BugPk 网易云音乐代理 API，支持搜索、播放、进度、
  歌词同步、封面与系统媒体按键）、「本地音乐」（选择音乐目录，扫描常见音频格式与 `.lrc` 歌词 /
  封面，支持播放列表、进度拖动与媒体按键）、「设置」（修改 / 恢复默认 API 端点）。
  `sandbox/audio_player.lua` 提供统一播放能力，在线与本地播放共享同一个系统媒体会话。
- **录音**：界面由 Lua 驱动，录音 / 保存 / 回放由 `games/recorder` love 进程负责；支持开始录音、
  暂停 / 继续、停止试听、保存到手机 Download 目录、查看已保存录音列表并播放或删除。

### opencode Agent

`agent.lua` 负责 opencode v2 的安装、启动与 WebUI 配对：

- 安装入口位于主页「Agent 环境 (opencode)」的「OpenCode」步骤，既可使用官方脚本在线安装，
  也可选择本地离线文件安装；重装会清理旧二进制后重新安装。
- 启动时在容器内自动寻找空闲端口运行 `opencode serve --hostname 127.0.0.1 --port <端口>`，
  就绪后通过 `/api/pair` 换取一次性配对链接，在 WebView 标签页打开其 WebUI；运行状态与端口会持久化，
  下次启动自动探测并恢复。
- 两个顶栏入口分别以脚本目录 `/app-lua-runtime`（脚本定制）与默认 `/root`（AI 助手）作为工作目录启动；
  可通过 `host.set("opencode_workdir", ...)` 覆盖默认工作目录。

---

## 📦 发布产物

`dist/` 中保留：

```
Sandbox-v{version}-normal-release.apk        # 系统 WebView 版
Sandbox-v{version}-normal-release.apk.sha1
Sandbox_Default_Demo_Skin-v{version}.zip     # 默认皮肤整包
Sandbox_Empty_Skin-v{version}.zip            # 空皮肤（仅 agent/ sandbox/ agent.lua AGENTS.md）
```

---

## 🙏 致谢

- [**opencode**](https://opencode.ai)：终端 AI coding agent
- [**LÖVE (love2d)**](https://love2d.org)：Lua 游戏框架
- [**Flutter**](https://flutter.dev)：跨平台 UI 框架
- [**BugPk**](https://api.bugpk.com)：默认皮肤在线音乐使用的网易云音乐 API 代理

---

## 📜 许可证

本项目采用 **BSD-3-Clause 许可证**。

---

## 🔗 项目地址

- 源码仓库：<https://github.com/darling-148/Sandbox>
- 问题反馈 / 功能建议：360722058@qq.com

---

## 💬 反馈

使用中遇到问题或有功能建议，欢迎通过邮箱：360722058@qq.com

交流群：690351020

通过百度网盘分享的文件：Sandbox应…
链接：<https://pan.baidu.com/s/11z8ucJ04zVzB3ws_S6-u0A?pwd=0zjh>
复制这段内容打开「百度网盘APP 即可获取」
