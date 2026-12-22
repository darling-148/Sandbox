<img width="1536" height="1536" alt="1797912089369-no-bg" src="https://github.com/user-attachments/assets/ffff0952-2eed-4513-a965-c7f264f2c3fd" />
# 👾 Sandbox

**Sandbox** 是一个 **声明式 Lua 沙盒运行时**。

App 本体是一个**空壳**：导航栏、每个页面的内容、主页顶栏按钮、对话框，乃至内嵌的 love2d
小游戏，**全部由一份 Lua 脚本目录声明式定义**。改脚本即改 App，无需重新编译。

它同时自带一套**默认皮肤**——一套在 App 内置 Ubuntu（proot）容器里安装、启停、管理
**AstrBot / TRSS-Yunzai / gsuid_core** 三类 QQ 机器人服务的控制面板，用来演示这套运行时能做什么。

> 一句话：把手机变成可以用纯 Lua 搭 UI、跑游戏、连网络、读写文件、管理容器服务，
> 并内置 AI coding agent 的可编程沙盒。   

---

## 🧱 三层结构

| 层 | 位置 | 作用 |
| --- | --- | --- |
| Flutter 宿主 | `lib/` | 窗口、导航、终端、WebView、文件、设置、日志、玻璃渲染 |
| Lua 引擎 | `lib/core/lua/` | LuaJIT 2.1 + 声明式 UI 运行时 + `host.*` 原生能力 |
| 容器 | proot Ubuntu | 终端 / 包管理 / 机器人服务 / opencode agent |

仓库目录：

```
lib/
  core/            Lua 引擎、love 桥、配置、服务（前台保活等）
  ui/              主页 / 终端 / WebView / 设置 / 日志 / love 画布
  l10n/ generated/ 多语言与生成代码
assets/
  scripts/         默认皮肤（随包发布的 Lua 脚本，首次启动释放到 App 脚本目录）
  backgrounds/     内置背景图
  audio_svc/       内置 headless love2d 音频引擎
packages/
  liquid_glass_widgets/  内置液态玻璃渲染（含 SkSL 着色器，离线可构建）
android/           包名 com.sandbox.app
```

---

## ✨ 核心能力

- **声明式 Lua UI** — `card / row / column / grid / list / tabs / textfield / slider …`
  一整套组件，写 Lua 表即得原生 Flutter 界面；`state` / `reactive` 两级响应式状态。
- **love2d 画布** — `love{}` 把标准 love2d 工程当成普通 UI 组件嵌入页面，支持挂起 / 冻结 /
  销毁三态生命周期、横屏渲染、IME 输入、传感器、手柄，以及 UI ↔ 游戏双向消息通信。
- **网络** — `host.http`（含 SSE 流式、multipart 上传）、`host.websocket`、系统状态栏通知，
  可做「后台监听 → 通知提醒」类应用。
- **文件与存储** — 完整文件 API、原生共享存储（自动申请权限）、键值持久化、内置 SQLite。
- **容器终端** — 内嵌 Ubuntu（proot）终端；`host.spawn` 把容器命令绑到按钮、流式输出到终端页，
  用 `ctx.running` 跟踪运行状态。
- **AI Agent（opencode）** — 容器内安装 [opencode](https://opencode.ai) coding agent，
  可直接编辑本沙盒的 Lua 脚本，配合 `agent/sandbox reload` 热重载生效。
- **音频与媒体** — 内置音频播放 / 录制 API，并可接入系统媒体会话（通知栏、锁屏、车机控制）。
- **工具箱** — Base64 / Hex / URL 编码、MD5/SHA/HMAC、UUID、定时器、设备信息等原生能力。

脚本目录内的 `AGENTS.md` 是完整的 Lua API 开发文档。

---

## 🎨 界面与外观

设置 →「外观」可调，全部实时生效、持久化保存：

- **玻璃风格（6 种）**：选中颜色同步 / 米色 / 通透 / 水玻璃（Impeller 实时背景折射的真实玻璃，含边缘色散与厚度）/ 毛玻璃 / 水晶。
  首次安装默认「水玻璃」；毛玻璃保持原样，保留真实背景模糊，且滚动时不抖动。
  「选中颜色同步」玻璃的色调跟随导航栏气泡选中颜色，「色调浓度」可在 30%～70% 之间调节
  （默认 40%）；支持独立的二层卡片模糊与导航栏模糊，导航栏模糊默认 0。
  米色以米色作为玻璃体颜色，「色调浓度」同样可在 30%～70% 之间调节（默认 30%）。
- **玻璃调节**：色调浓度、二层卡片模糊、导航栏模糊（顶部与底部导航栏独立调节，默认 0；毛玻璃保留原「背景模糊」）、玻璃厚度、色彩饱和度、折射率、玻璃边界（描边高光强度，按键边界同步）。
- **选中颜色同步 + 选中黑色**：主页等默认字体（含外观设置页文字）切换为蓝色；其他玻璃风格或选中颜色保持不变。
- **终端 / WebUI 弹出工具栏**：仅「米色」与「选中颜色同步」风格下与底部导航栏同步玻璃效果，其他风格保持原卡片玻璃效果。
- **启动画面**：窗口底图为系统背景色，Flutter 首帧后撤掉缓冲界面。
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
  agent/main.lua    Agent 入口（受保护、独立加载；改崩 main.lua 也不影响）
  agent/sandbox     容器侧命令行：reload / ping / run / log
  sandbox/          内置库（audio_player / audio_recorder）
  AGENTS.md         完整 Lua API 文档
  agent.lua         opencode 引擎：安装、启动、WebUI 托管
  apps/ widgets/    动态加载示例模块
  games/            love2d 小游戏（每个子目录一个 main.lua）
  music/ recorder.lua  音乐页与录音页
  scripts/node_install.sh  Node.js 26 + pnpm 一键安装脚本
```

脚本改动**不会自动生效**：点主页顶栏刷新键，或在容器里执行 `bash agent/sandbox reload`
（失败自动回退上一版快照）。

---

## 🤖 默认皮肤

导航栏依次是：**主页、WebUI、文件、终端、画廊、网络、游戏、音乐、录音**。

| 页面 | 内容 |
| --- | --- |
| 主页 | 机器人服务面板：AstrBot / TRss-Yunzai / gsuid_core / NapCat 卡片 + 环境管理 + AstrBot 管理 |
| WebUI | 内嵌网页标签，用来打开各服务的网页后台 |
| 文件 | 手机存储 / 容器 root 双域文件管理器，支持复制、剪切、删除、重命名、实时刷新 |
| 终端 | 容器里的安装 / 启动日志，`host.spawn` 的流式输出 |
| 画廊 | 组件演示：表单、交互、布局、反馈、动态加载 |
| 网络 | HTTP / WebSocket / 哈希编码示例 |
| 游戏 | 俄罗斯方块、跑酷、横屏、物理、多指、传感器等 love2d 示例 |
| 音乐 | 本地播放 + 在线搜索 + 歌词 + 系统媒体控件 |
| 录音 | 录制 / 暂停 / 回放 |

主页卡片提供：启动 / 停止、打开 WebUI、一键内网穿透（cloudflared）、修改监听端口、
重置 AstrBot 初始密码、备份 / 还原 / 清除 AstrBot 数据、重置 Python 环境、
NapCat 账号与 AstrBot 适配器自动绑定、GitHub 代理测速选择。

「环境管理」按顺序安装：基础命令（sudo/git/curl）→ uv → AstrBot → LinuxQQ → NapCat →
Node.js 26 → Redis → TRss-Yunzai → gsuid_core → cloudflared → OpenCode → NoneBot2。
每一步都可单独重装，进度实时输出到「终端」页。

---

## 🐧 三类服务与脚本目录结构

以下路径均为 **Sandbox 容器内**（`host.ubuntu_path()` 对应的 Ubuntu 根）的绝对路径。

### 总览

| 服务 | 容器目录 | 启动命令 | 默认端口 / 入口 |
| --- | --- | --- | --- |
| **AstrBot** | `/root/AstrBot`（uv + `.venv`） | `uv run --no-sync main.py` | WebUI `6185`；OneBot WS `6199` |
| **TRSS-Yunzai** | `/root/Yunzai`（Node 26 + pnpm） | `node .` | 锅巴 WebUI `2536`（装锅巴插件后） |
| **gsuid_core** | `/root/gsuid_core`（uv + `.venv`） | `uv run core` | WebUI `8765/app`；`gsuid-tunnel` 一键穿透 |

### AstrBot

```
/root/AstrBot/
├── main.py                 # 入口（uv run --no-sync main.py）
├── pyproject.toml          # 依赖声明
├── .venv/                  # uv 创建的虚拟环境
└── data/                   # 运行期数据（首次启动生成）
    ├── plugins/            # 插件目录（WebUI 插件市场安装 / 手动放置）
    │   └── <plugin_name>/
    │       ├── metadata.yaml     # 必填：name / desc / version / author
    │       ├── main.py           # 插件入口（注册指令 / 事件）
    │       ├── requirements.txt  # 可选：额外依赖
    │       ├── README.md         # 可选
    │       └── logo.png          # 可选：插件图标
    ├── config/             # 全局配置与平台 / 适配器配置
    └── ...                 # 会话、缓存等运行期数据
```

- 插件安装：AstrBot WebUI → 插件 → 插件市场搜索安装，或「从链接安装」填 Git 地址。
- 本皮肤会自动把 NapCat 账号写成 AstrBot 的 `aiocqhttp` 适配器，反向 WS 指向 `6199`。

### TRSS-Yunzai

```
/root/Yunzai/
├── package.json
├── config/
│   ├── config.js
│   └── default_config/     # bot.yaml / db.yaml / group.yaml / redis.yaml / other.yaml …
├── plugins/                # 插件目录（本皮肤「插件安装」克隆到这里）
│   └── <plugin_name>/
│       ├── index.js        # 插件入口：export class Xxx extends plugin
│       ├── apps/           # 可选：拆分出的命令模块
│       ├── config/         # 可选：默认配置
│       ├── resources/      # 可选：图片等资源
│       └── package.json    # 可选：插件自身依赖（安装后执行 npm install）
├── data/                   # 运行期数据（用户 / 群配置、插件数据、统计）
└── logs/
```

- 加载规则：`plugins/<name>/index.js` 优先；没有 `index.js` 时，目录下**每个 `.js` 都当独立插件**
  加载，且支持热更新。
- 插件安装：主页 Yunzai 卡片 →「插件安装」→ 输入 Git 地址；克隆后若含 `package.json`
  会自动 `npm install`，重启云崽生效。
- 「打开 WebUI」会检查 `plugins/Guoba-Plugin`（锅巴），缺失时自动从 Gitee 克隆并
  `pnpm install`，随后打开 `http://localhost:2536/guoba`。

### gsuid_core

```
/root/gsuid_core/
├── pyproject.toml
├── .venv/                      # uv 创建的虚拟环境
└── gsuid_core/
    ├── plugins/                # 第三方插件（本皮肤「插件安装」克隆到这里）
    │   └── <plugin_name>/
    │       ├── __init__.py     # 插件入口（注册 sv / 触发器）
    │       ├── requirements.txt    # 可选：额外依赖
    │       ├── config_default.json # 可选：默认配置
    │       └── texture2D/          # 可选：图片资源
    ├── buildin_plugins/        # 内置插件（core_command 等）
    └── ...                     # 核心模块（sv / trigger / models / server …）
```

- gsuid_core 不直接连聊天软件，需要配合 Bot 的 **GsCore 适配器**插件
  （AstrBot / NoneBot2 / Yunzai / Koishi 等都有对应实现）。
- 插件安装：主页 gsuid_core 卡片 →「插件安装」→ 输入 Git 地址；若插件含
  `requirements.txt`，会用 `.venv/bin/pip install -r` 装依赖，重启生效。
- 外网访问：`gsuid-tunnel [端口]`（默认 `8765`）用 cloudflared 生成临时公网地址；
  每次重开地址都会变，需同步更新 Bot 插件里的「登陆 / 发出地址」。

---

## 📦 发布产物

`dist/` 中保留：

```
Sandbox-v{version}-normal-release.apk        # 系统 WebView 版
Sandbox-v{version}-normal-release.apk.sha1
Sandbox_Default_Demo_Skin-v{version}.zip                 # 默认皮肤整包
Sandbox_Empty_Skin-v{version}.zip                        # 空皮肤（仅 agent/ sandbox/ agent.lua AGENTS.md）
```

---

## 🙏 致谢

- [**opencode**](https://opencode.ai)：终端 AI coding agent
- [**LÖVE (love2d)**](https://love2d.org)：Lua 游戏框架
- [**Flutter**](https://flutter.dev)：跨平台 UI 框架
- [**AstrBot**](https://github.com/AstrBotDevs/AstrBot)：默认皮肤管理的 QQ 机器人框架（WebUI `6185`）
- [**TRSS-Yunzai**](https://github.com/TimeRainStarSky/Yunzai)：默认皮肤管理的云崽机器人框架（锅巴 `2536`）
- [**gsuid_core**](https://github.com/Genshin-bots/gsuid_core)：默认皮肤管理的游戏查询核心（WebUI `8765/app`）

---

## 📜 许可证

本项目采用 **BSD-3-Clause 许可证**。

---

## 🔗 项目地址

- 源码仓库：<https://github.com/darling-148/Sandbox>
- 问题反馈 / 功能建议：360722058@qq.com
---

## 💬 反馈

使用中遇到问题或有功能建议，欢迎通过邮箱： 360722058@qq.com

交流群 :690351020

通过百度网盘分享的文件：Sandbox应…
链接:https://pan.baidu.com/s/11z8ucJ04zVzB3ws_S6-u0A?pwd=0zjh 
复制这段内容打开「百度网盘APP 即可获取」

