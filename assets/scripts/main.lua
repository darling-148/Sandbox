-- Sandbox · Lua 声明式界面脚本 v0.1.9 (项目地址: https://github.com/darling-148/Sandbox)
-- API 详见同目录 AGENTS.md

-- 独立 agent 模块 (opencode 引擎: 安装/启动/WebUI 托管), 界面在本文件编排
local agent = require("agent")

-- 端口管理: 纯 Lua, 基于通用设置存储 host.get/set (无 Dart 特定端口逻辑)
local ports = {
  key = { dashboard = "astrbot_dashboard_port", onebot = "astrbot_onebot_ws_port", napcat = "napcat_webui_port" },
  def = { dashboard = 6185, onebot = 6199, napcat = 6099 },
}
function ports.get(name)
  local v = tonumber(host.get(ports.key[name]))
  if v and v >= 1024 and v <= 65535 then return v end
  return ports.def[name]
end
function ports.set(name, v) host.set(ports.key[name], v) end

-- ============================================================
-- 本机局域网 IP 统一探测 (供 /root 下所有服务共用)
-- proot 下 getifaddrs / uv_interface_addresses 被限制 (errno 13)，
-- 用 UDP connect 8.8.8.8:53 让内核选路，再 getsockname 同步取源地址。
-- ============================================================
local _ffi_ok, _ffi = pcall(require, "ffi")
if _ffi_ok then
  pcall(_ffi.cdef, [[
    int socket(int domain, int type, int protocol);
    int connect(int sockfd, const void *addr, unsigned int addrlen);
    int getsockname(int sockfd, void *addr, unsigned int *addrlen);
    int close(int fd);
    unsigned short htons(unsigned short hostshort);
    struct sb_sockaddr_in {
      unsigned short sin_family;
      unsigned short sin_port;
      unsigned char sin_addr[4];
      unsigned char sin_zero[8];
    };
  ]])
end

local function detect_lan_ip()
  if not _ffi_ok then return "127.0.0.1" end
  local ok, ip = pcall(function()
    local C = _ffi.C
    local fd = C.socket(2, 2, 0) -- AF_INET, SOCK_DGRAM
    if fd < 0 then return "127.0.0.1" end
    local sa = _ffi.new("struct sb_sockaddr_in")
    sa.sin_family = 2
    sa.sin_port = C.htons(53)
    sa.sin_addr[0], sa.sin_addr[1], sa.sin_addr[2], sa.sin_addr[3] = 8, 8, 8, 8
    if C.connect(fd, sa, _ffi.sizeof(sa)) ~= 0 then C.close(fd); return "127.0.0.1" end
    local out = _ffi.new("struct sb_sockaddr_in")
    local len = _ffi.new("unsigned int[1]", _ffi.sizeof(out))
    if C.getsockname(fd, out, len) ~= 0 then C.close(fd); return "127.0.0.1" end
    C.close(fd)
    local a, b, c, d = out.sin_addr[0], out.sin_addr[1], out.sin_addr[2], out.sin_addr[3]
    if a == 0 and b == 0 and c == 0 and d == 0 then return "127.0.0.1" end
    return string.format("%d.%d.%d.%d", a, b, c, d)
  end)
  if ok and type(ip) == "string" and ip:match("^%d+%.%d+%.%d+%.%d+$") then return ip end
  return "127.0.0.1"
end

-- 所有 /root 服务启动时统一注入 LAN_IP / NET_SHIM_IP
local function lan_env_line()
  local ip = detect_lan_ip()
  pcall(function() host.write_file(host.ubuntu_path() .. "/tmp/lan_ip.txt", ip) end)
  return "export LAN_IP='" .. ip .. "'; export NET_SHIM_IP='" .. ip .. "'"
end

local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64encode(data)
  return ((data:gsub('.', function(x)
    local r, bb = '', x:byte()
    for i = 8, 1, -1 do r = r .. (bb % 2^i - bb % 2^(i-1) > 0 and '1' or '0') end
    return r
  end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
    if #x < 6 then return '' end
    local c = 0
    for i = 1, 6 do c = c + (x:sub(i, i) == '1' and 2^(6-i) or 0) end
    return B64_CHARS:sub(c + 1, c + 1)
  end) .. ({ '', '==', '=' })[#data % 3 + 1])
end

-- Python 侧 shim (AstrBot / gsuid_core): 修补 psutil.net_if_addrs 与 gethostbyname，
-- 让 proot 里拿不到网卡的 Python 服务也能显示/使用 LAN_IP。
local PY_SHIM_PY = [==[
import os, socket
_ip = (os.environ.get("LAN_IP") or os.environ.get("NET_SHIM_IP") or "").strip()
if _ip and _ip != "127.0.0.1":
    try:
        import psutil
        _orig = psutil.net_if_addrs
        def _net_if_addrs():
            try:
                d = _orig()
            except Exception:
                d = {}
            if not isinstance(d, dict):
                d = {}
            has_lan = any(
                getattr(a, "family", None) == socket.AF_INET and not str(getattr(a, "address", "")).startswith("127.")
                for lst in d.values() for a in lst
            )
            if has_lan:
                return d
            try:
                try:
                    from psutil._common import snicaddr as _addr_cls
                except Exception:
                    from psutil._common import snetio as _addr_cls
                e = _addr_cls(socket.AF_INET, _ip, "255.255.255.0", _ip.rsplit(".", 1)[0] + ".255", None)
            except Exception:
                e = None
            if e is not None:
                d = dict(d)
                d["eth0"] = [e]
            return d
        psutil.net_if_addrs = _net_if_addrs
    except Exception:
        pass
    try:
        _gethostbyname = socket.gethostbyname
        _hostname = socket.gethostname()
        def _ghb(name):
            try:
                r = _gethostbyname(name)
                if name == _hostname and r.startswith("127."):
                    return _ip
                return r
            except Exception:
                if name == _hostname:
                    return _ip
                raise
        socket.gethostbyname = _ghb
    except Exception:
        pass
]==]

local function py_shim_write_cmd()
  return "printf '%s' '" .. b64encode(PY_SHIM_PY) .. "' | base64 -d > /tmp/sitecustomize.py"
end

-- ============================================================
-- 后台服务自启: 用户每启动/停止一个常驻服务, 就把「希望它运行」记到设置里。
-- 手机清除应用后再次进入时, 主页首次构建后静默拉起这些服务 (不切终端页)。
-- ============================================================
local function proc_want_key(k) return "proc_want_" .. k end
local function proc_set_want(k, on)
  on = on and true or false
  -- 值没变就不写, 避免无谓触发整页重建 (自动恢复时会重复置位)
  if host.get(proc_want_key(k)) ~= on then host.set(proc_want_key(k), on) end
end
local function proc_want(k) return host.get(proc_want_key(k)) == true end
-- 静默启动: 自动恢复时不切换导航到终端 (手动启动由 host.spawn 自动聚焦终端页)。
local function proc_spawn(cmd, title, key, cb)
  if host.spawn_bg then return host.spawn_bg(cmd, title, key, cb) end
  return host.spawn(cmd, title, key, cb)
end

nav.tabs({
  -- 现有 AstrBot 皮肤为主: 原有页面顺序保持不变 (终端固定为第 4 项)
  { title = "主页",  icon = "home_outlined",    page = "home" },
  { title = "WebUI", icon = "language",         page = webview() },
  { title = "文件",  icon = "folder_outlined",  page = "filemgr" },
  { title = "终端",  icon = "terminal",         page = terminal() },
  -- 融合自 /root/1.zip 默认皮肤的能力页
  { title = "画廊",  icon = "widgets_outlined", page = "gallery" },
  { title = "网络",  icon = "cloud_outlined",   page = "network" },
  { title = "游戏",  icon = "sports_esports_outlined", page = "games" },
  { title = "音乐",  icon = "music_note",       page = "music" },
  { title = "录音",  icon = "mic",              page = "recorder" },
  -- 文件存储 (追加在底部导航末尾, 不打乱既有页索引)
  { title = "存储",  icon = "folder_open_outlined", page = "storage" },
})

-- GitHub 代理: 自动测速择优 / 直连 / 一组镜像, 由 Lua 端测速后择优 (下方 GH.open_dialog)
local GH = {
  auto_best_key = "environment_github_proxy_auto_best",
  speed = {},
  test_run = 0,
  test_pending = 0,
  test_path = "/https://raw.githubusercontent.com/astral-sh/uv/main/README.md",
  proxies = {
    { label = "直连 (GitHub 原始)", value = "direct" },
    { label = "Gh-Proxy",   value = "https://gh-proxy.com" },
    { label = "GhProxyNet", value = "https://ghproxy.net" },
    { label = "GhproxyCn",  value = "https://ghproxy.cn" },
    { label = "Gh-ProxyOrg", value = "https://gh-proxy.org" },
    { label = "Dpik",       value = "https://gh.dpik.top" },
    { label = "Monlor",     value = "https://gh.monlor.com" },
    { label = "Chjina",     value = "https://gh.chjina.com" },
    { label = "GeekerTao",  value = "https://gh.geekertao.top" },
    { label = "Nxnow",      value = "https://gh.nxnow.top" },
    { label = "Gh-Proxy Hk", value = "https://hk.gh-proxy.org" },
    { label = "Gh-Proxy EdgeOne", value = "https://edgeone.gh-proxy.org" },
    { label = "Gh-Proxy Axisnow", value = "https://axisnow.gh-proxy.org" },
    { label = "KdnsFr",     value = "https://xsadwsd.kdns.fr" },
    { label = "Shiina",     value = "https://gh.shiina-rimo.cafe" },
    { label = "FastFile",   value = "https://fastfile.asfd.cn" },
    { label = "Tvv",        value = "https://tvv.tw" },
    { label = "Gh996986",   value = "https://gh.996986.xyz" },
  },
}

function GH.proxy()
  local v = host.get("environment_github_proxy") or "direct"
  -- 旧版本可能保存了已移除的「自动选择」项, 直接回退为直连
  if v == "direct" or v == "auto" then return "direct" end
  if GH.by_value(v) then return v end
  return "direct"
end

function GH.by_value(v)
  for _, p in ipairs(GH.proxies) do if p.value == v then return p end end
end

function GH.label(v)
  local p = GH.by_value(v)
  if p then return p.label end
  return v
end

function GH.testable(p)
  return p.value ~= "direct"
end

function GH.best_proxy()
  local best, best_ms = nil, math.huge
  for _, p in ipairs(GH.proxies) do
    if GH.testable(p) then
      local s = GH.speed[p.value]
      if s and type(s.ms) == "number" and s.ms < best_ms then
        best_ms = s.ms
        best = p.value
      end
    end
  end
  if best then return best end
  local cached = host.get(GH.auto_best_key)
  if type(cached) == "string" and cached ~= "" and cached ~= "direct" and cached ~= "auto" then
    if GH.by_value(cached) then return cached end
  end
  return "direct"
end

-- 实际生效的代理值: 设置 auto 时解析为当前测速最快镜像 (全部失败则退回直连)
function GH.effective_proxy()
  local v = GH.proxy()
  if v == "auto" then return GH.best_proxy() end
  return v
end

function GH.display()
  local v = GH.proxy()
  if v == "auto" then
    local best = GH.best_proxy()
    if best == "direct" then return "自动选择 (暂用直连)" end
    return "自动选择 → " .. GH.label(best)
  end
  return GH.label(v)
end

function GH.test_all()
  GH.test_run = GH.test_run + 1
  local my_run = GH.test_run
  local rev = state("gh.speed.rev", 0)
  local pending = 0
  for _, p in ipairs(GH.proxies) do
    if GH.testable(p) then
      pending = pending + 1
      GH.speed[p.value] = { testing = true }
    end
  end
  GH.test_pending = pending
  local function finish_one()
    if my_run ~= GH.test_run then return end
    GH.test_pending = GH.test_pending - 1
    rev.set(rev.get() + 1)
    if GH.test_pending <= 0 then
      local best = GH.best_proxy()
      if best ~= "direct" and host.get(GH.auto_best_key) ~= best then
        host.set(GH.auto_best_key, best)
      end
    end
  end
  if pending == 0 then rev.set(rev.get() + 1); return end
  for _, p in ipairs(GH.proxies) do
    if GH.testable(p) then
      local pv = p.value
      local t0 = host.now_ms()
      local finished = false
      local function done_one(entry)
        if finished or my_run ~= GH.test_run then return end
        finished = true
        GH.speed[pv] = entry
        finish_one()
      end
      host.http({
        url = pv .. GH.test_path, method = "GET", timeout = 10,
        on_done = function(res)
          if res and res.ok then
            done_one({ ms = host.now_ms() - t0 })
          else
            done_one({ err = "HTTP " .. tostring(res and res.status or "?") })
          end
        end,
        on_error = function() done_one({ err = "失败" }) end,
      })
    end
  end
  rev.set(rev.get() + 1)
end

-- 自动选择置顶, 直连次之, 其余按延迟升序 (未测/失败沉底)。
-- 测速未全部结束时保持固定顺序，避免每返回一个结果就重排整行列表造成跳动；
-- 全部结束后再一次性按延迟排序。
function GH.sorted()
  local list = {}
  local pending = false
  for _, p in ipairs(GH.proxies) do
    list[#list + 1] = p
    if GH.testable(p) then
      local s = GH.speed[p.value]
      if s and s.testing then pending = true end
    end
  end
  if pending then return list end
  table.sort(list, function(a, b)
    if a.value == "auto" then return true end
    if b.value == "auto" then return false end
    if a.value == "direct" then return true end
    if b.value == "direct" then return false end
    local sa, sb = GH.speed[a.value], GH.speed[b.value]
    local ma = (sa and sa.ms) or math.huge
    local mb = (sb and sb.ms) or math.huge
    if ma ~= mb then return ma < mb end
    return a.label < b.label
  end)
  return list
end

function GH.status_widget(p)
  if p.value == "auto" then
    local best = GH.best_proxy()
    if best == "direct" then
      if GH.test_pending > 0 then
        return row({ spinner({ size = 14 }), spacer(6), text("测速中", { size = 12, color = "onSurface" }) }, { cross = "center" })
      end
      return text("暂无可用镜像", { size = 12, color = "onSurface" })
    end
    local s = GH.speed[best]
    local label = GH.label(best)
    if s and type(s.ms) == "number" then
      local col = s.ms < 800 and "green" or (s.ms < 2000 and "orange" or "onSurface")
      return text(label .. " " .. s.ms .. " ms", { size = 12, color = col, weight = "bold" })
    end
    return text(label, { size = 12, color = "onSurface" })
  end
  if p.value == "direct" then return text("默认", { size = 12, color = "onSurface" }) end
  local s = GH.speed[p.value]
  if not s or s.testing then
    return row({ spinner({ size = 14 }), spacer(6), text("测速中", { size = 12, color = "onSurface" }) }, { cross = "center" })
  elseif s.ms then
    local col = s.ms < 800 and "green" or (s.ms < 2000 and "orange" or "onSurface")
    return text(s.ms .. " ms", { size = 12, color = col, weight = "bold" })
  else
    return text(s.err or "失败", { size = 12, color = "red" })
  end
end

function GH.open_dialog()
  GH.test_all()
  host.dialog({
    title = "GitHub 代理测速",
    build = function()
      local rows = {
        row({
          expanded(text("点选一个镜像作为下载代理；延迟越低排名越靠前", { size = 12, color = "onSurface" })),
          button("重新测速", GH.test_all, { variant = "text", icon = "refresh" }),
        }, { cross = "center" }),
        divider(),
      }
      for _, p in ipairs(GH.sorted()) do
        local sel = GH.proxy() == p.value
        rows[#rows + 1] = tile(p.label, {
          icon = sel and "radio_button_checked" or "radio_button_unchecked",
          trailing = GH.status_widget(p),
          onTap = function()
            host.set("environment_github_proxy", p.value)
            if p.value == "auto" then
              local best = GH.best_proxy()
              if best ~= "direct" then
                if host.get(GH.auto_best_key) ~= best then host.set(GH.auto_best_key, best) end
                host.toast("已选择: 自动选择 → " .. GH.label(best))
              else
                host.toast("已选择: 自动选择 (暂用直连)")
              end
            else
              host.toast("已选择: " .. p.label)
            end
            host.close_dialog()
          end,
        })
      end
      return box({ height = 400, child = scroll({ column(rows) }) })
    end,
    actions = { { label = "关闭", variant = "text" } },
  })
end

-- 选中代理时给下载 URL 加前缀 (direct / 自动解析为直连时直接 github.com)
function GH.prefix(url)
  local p = GH.effective_proxy()
  if p == "direct" or p == "auto" then return url end
  return p .. "/" .. url
end

-- 页面构建保持轻量: 这里只查 dpkg 安装清单标记，不同步读取/解析整个 status 文件。
-- 安装结束处的 check_napcat_ready 仍会用 dpkg-query 做权威校验并在缺项时返回失败。
local function dpkg_marker(ub, name)
  local base = ub .. "/var/lib/dpkg/info/" .. name
  return host.exists(base .. ".list") or host.exists(base .. ":arm64.list") or
    host.exists(base .. ":all.list")
end

local function node_binary_exists(ub)
  return host.exists(ub .. "/usr/local/lib/nodejs/node-offline/bin/node") or
    host.exists(ub .. "/usr/local/bin/node") or host.exists(ub .. "/usr/bin/node")
end

local function env_installed(step)
  local ub = host.ubuntu_path()
  if step == "base" then
    return host.exists(ub .. "/usr/bin/git") and host.exists(ub .. "/usr/bin/curl") and host.exists(ub .. "/usr/bin/sudo")
  elseif step == "uv" then
    return host.exists(ub .. "/root/.local/bin/uv")
  elseif step == "qq" then
    local qq = host.exists(ub .. "/usr/bin/qq") or host.exists(ub .. "/usr/local/bin/qq") or
      host.exists(ub .. "/opt/QQ/qq")
    return qq and dpkg_marker(ub, "linuxqq")
  elseif step == "napcat" then
    return host.exists(ub .. "/root/launcher.sh") and host.exists(ub .. "/root/libnapcat_launcher.so") and
      host.exists(ub .. "/root/napcat") and host.exists(ub .. "/usr/local/bin/napcat")
  elseif step == "astrbot" then
    return host.exists(ub .. "/root/AstrBot") and
      host.exists(ub .. "/root/AstrBot/pyproject.toml") and
      host.exists(ub .. "/root/AstrBot/main.py") and
      host.exists(ub .. "/root/AstrBot/.venv")
  elseif step == "redis" then
    return host.exists(ub .. "/usr/bin/redis-server") and host.exists(ub .. "/usr/bin/redis-cli")
  elseif step == "yunzai" then
    return host.exists(ub .. "/root/Yunzai/package.json") and
      host.exists(ub .. "/root/Yunzai/node_modules") and node_binary_exists(ub)
  elseif step == "nodejs" then
    -- 与其它步骤一致: 只看二进制是否存在; 离线安装的 node 软链在宿主机侧可能不可解析,
    -- 因此同时检查软链指向的真实文件路径。
    local pnpm = host.exists(ub .. "/usr/local/bin/pnpm") or host.exists(ub .. "/usr/bin/pnpm")
    return node_binary_exists(ub) and pnpm
  elseif step == "opencode" then
    return agent.installed()
  elseif step == "nonebot" then
    return host.exists(ub .. "/root/nonebot2/pyproject.toml") and host.exists(ub .. "/root/nonebot2/.venv")
  elseif step == "gsuid" then
    return host.exists(ub .. "/root/gsuid_core/pyproject.toml") and
      host.exists(ub .. "/root/gsuid_core/.venv")
  elseif step == "tunnel" then
    return host.exists(ub .. "/usr/local/bin/cloudflared") and
      host.exists(ub .. "/usr/local/bin/gsuid-tunnel")
  end
  return false
end

local ENV_STEPS = {
  { id = "base",    title = "基础命令", sub = "sudo / git / curl" },
  { id = "uv",      title = "uv",       sub = "Python 依赖管理工具" },
  { id = "astrbot", title = "AstrBot",  sub = "克隆 AstrBot 并同步依赖" },
  { id = "qq",      title = "LinuxQQ",  sub = "Linux QQ 客户端" },
  { id = "napcat",  title = "NapCat",   sub = "NapCat 机器人框架 (需先装 LinuxQQ)" },
  { id = "nodejs",  title = "node.js.24", sub = "Node.js 环境" },
  { id = "redis",   title = "Redis",   sub = "缓存数据库" },
  { id = "yunzai",  title = "TRss-Yunzai", sub = "克隆 Yunzai 并安装依赖" },
  { id = "gsuid", title = "gsuid_core", sub = "克隆 gsuid_core 并同步依赖 + v4 插件" },
  { id = "tunnel", title = "cloudflared", sub = "网络穿透" },
  { id = "opencode", title = "OpenCode", sub = "AI 编码助手" },
  { id = "nonebot",  title = "NoneBot2",  sub = "nonebot2 机器人框架 (uv shim)" },
}

-- ============================================================
-- 安装命令: 每个按钮直接下发自己那一步的命令 (无中央分发器)。
-- 共享的辅助函数 (progress/network/各 install_*) 作为 verbatim 常量复用,
-- 每个步骤按钮显式列出自己要执行的调用序列。
-- ============================================================

-- 进容器执行时需要的环境变量前缀
local function env_pre(force)
  return table.concat({
    'export TMPDIR="' .. host.tmp_path() .. '"',
    'export ASTRBOT_DASHBOARD_PORT=' .. tostring(ports.get("dashboard")),
    'export ASTRBOT_ONEBOT_WS_PORT=' .. tostring(ports.get("onebot")),
    'export ASTRBOT_GITHUB_PROXY="' .. GH.effective_proxy() .. '"',
    'export ASTRBOT_FORCE_REINSTALL_STEP="' .. (force or "") .. '"',
    'export L_NOT_INSTALLED=未安装',
    'export L_INSTALLING=安装中',
    'export L_INSTALLED=已安装',
    'export COREPACK_ENABLE_DOWNLOAD_PROMPT=0',
    'export CI=1',
    'export UV_LINK_MODE=copy',
    'export UV_DEFAULT_INDEX="https://pypi.tuna.tsinghua.edu.cn/simple"',
    'export UV_PYTHON_INSTALL_MIRROR="' ..
      GH.prefix("https://github.com/astral-sh/python-build-standalone/releases/download") .. '"',
  }, "\n")
end

-- 共享辅助 (verbatim)
local SH_HELPERS = [==[
progress_echo(){
  echo -e "\033[31m- $@\033[0m"
  echo "$@" > "$TMPDIR/progress_des"
}
prepare_reinstall_step(){
  case "$1" in
    uv)
      progress_echo "uv 重装准备中"
      rm -f "$HOME/.local/bin/uv" "$HOME/.local/bin/uvx"
      ;;
    qq)
      progress_echo "LinuxQQ 重装准备中"
      pkill -f 'qq --no-sandbox' 2>/dev/null || true
      ;;
    napcat)
      progress_echo "NapCat 重装准备中"
      # 停止所有相关进程
      pkill -f 'qq --no-sandbox' 2>/dev/null || true
      pkill -f 'NapCat' 2>/dev/null || true
      pkill -f 'napcat' 2>/dev/null || true
      ;;
    astrbot)
      progress_echo "AstrBot 重装准备中（恢复默认，不导入原账号信息）"
      killall uv 2>/dev/null || true
      rm -rf "$HOME/AstrBot_data_reinstall_backup"
      rm -rf "$HOME/AstrBot" "$HOME/AstrBot_tmp"
      ;;
    yunzai)
      progress_echo "Yunzai 重装准备中"
      # 已完整安装 (仓库+依赖齐全) → 全部清除重装; 否则保留现场, 续装未完成部分
      if [ -f "$HOME/Yunzai/package.json" ] && [ -d "$HOME/Yunzai/node_modules" ]; then
        progress_echo "Yunzai 已完整安装, 清除后重新安装"
        rm -rf "$HOME/Yunzai"
      else
        progress_echo "检测到未完成的 Yunzai 安装, 将续装未完成部分"
      fi
      ;;
    redis)
      progress_echo "Redis 重装准备中"
      if command -v redis-cli >/dev/null 2>&1; then
        redis-cli -h 127.0.0.1 -p 6379 shutdown nosave >/dev/null 2>&1 || true
      fi
      ;;
    gsuid)
      progress_echo "GenshinUID 重装准备中"
      rm -rf "$HOME/gsuid_core"
      ;;
    tunnel)
      progress_echo "网络穿透 重装准备中"
      pkill -f 'cloudflared tunnel' 2>/dev/null || true
      rm -f /usr/local/bin/cloudflared /usr/local/bin/gsuid-tunnel
      ;;
    nodejs)
      progress_echo "Node.js 重装准备中"
      # 清理官方 node 二进制目录、软链与旧 NodeSource 残留 (不依赖 nvm)
      rm -rf /usr/local/lib/nodejs
      rm -f /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack /usr/local/bin/pnpm
      rm -f /etc/apt/sources.list.d/nodesource.list /etc/apt/keyrings/nodesource.gpg
      apt-get remove -y nodejs 2>/dev/null || true
      # 清理 pnpm 官方脚本安装目录
      rm -rf "$HOME/.local/share/pnpm"
      ;;
    opencode)
      progress_echo "opencode 重装准备中"
      rm -f "$HOME/.opencode/bin/opencode" "$HOME/.opencode/bin/.opencode-installed"
      ;;
  esac
}
maybe_prepare_reinstall(){
  if [ "$ASTRBOT_FORCE_REINSTALL_STEP" = "$1" ]; then
    prepare_reinstall_step "$1"
  fi
}
]==]

local SH_NET = [==[
network_test() {
  target_proxy=""
  case "$ASTRBOT_GITHUB_PROXY" in
    ""|direct|auto) echo "Github 直连"; return 0 ;;
    *) target_proxy="$ASTRBOT_GITHUB_PROXY"; echo "使用代理: $target_proxy"; return 0 ;;
  esac
}
]==]

local SH_BASE = [==[
install_sudo_curl_git(){
  missing=()
  for cmd in sudo git curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then missing+=("$cmd"); fi
  done
  if [ ${#missing[@]} -eq 0 ]; then progress_echo "基础命令 已安装"; return 0; fi
  progress_echo "基础命令缺失: ${missing[*]}, 开始安装..."
  export DEBIAN_FRONTEND=noninteractive
  apt_opts="-o Acquire::ForceIPv4=true"
  if ! apt-get $apt_opts update; then echo "apt-get update 失败，继续尝试安装..."; fi
  if ! apt-get $apt_opts install -y sudo git curl; then echo "基础命令安装失败"; return 1; fi
  for cmd in sudo git curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then echo "基础命令安装后仍缺少: $cmd"; return 1; fi
  done
  progress_echo "基础命令安装完成"
}
]==]

local SH_UV = [==[
install_uv_release(){
  local version_label="$1" url="$2" tmp_dir
  tmp_dir=$(mktemp -d) || { echo "创建临时目录失败"; return 1; }
  echo "正在下载 uv $version_label..."
  if ! curl -fL --connect-timeout 20 --retry 2 "$url" -o "$tmp_dir/$ARCHIVE_FILE"; then
    echo "uv 下载失败 ($version_label)"; rm -rf "$tmp_dir"; return 1
  fi
  if ! tar -C "$tmp_dir" -xf "$tmp_dir/$ARCHIVE_FILE" --strip-components 1; then
    echo "uv 解压失败 ($version_label)"; rm -rf "$tmp_dir"; return 1
  fi
  if [ ! -f "$tmp_dir/uv" ]; then
    echo "uv 压缩包内未找到 uv 可执行文件 ($version_label)"; rm -rf "$tmp_dir"; return 1
  fi
  chmod +x "$tmp_dir/uv"
  [ -f "$tmp_dir/uvx" ] && chmod +x "$tmp_dir/uvx"
  if ! "$tmp_dir/uv" --version >/dev/null 2>&1; then
    echo "uv 无法运行 ($version_label)"; rm -rf "$tmp_dir"; return 1
  fi
  if ! cp -f "$tmp_dir/uv" "$INSTALL_DIR/uv" || ! chmod +x "$INSTALL_DIR/uv"; then
    echo "复制 uv 失败 ($version_label)"; rm -f "$INSTALL_DIR/uv" "$INSTALL_DIR/uvx"; rm -rf "$tmp_dir"; return 1
  fi
  if [ -f "$tmp_dir/uvx" ]; then
    if ! cp -f "$tmp_dir/uvx" "$INSTALL_DIR/uvx" || ! chmod +x "$INSTALL_DIR/uvx"; then
      echo "复制 uvx 失败 ($version_label)"; rm -f "$INSTALL_DIR/uv" "$INSTALL_DIR/uvx"; rm -rf "$tmp_dir"; return 1
    fi
  else
    ln -sf "$INSTALL_DIR/uv" "$INSTALL_DIR/uvx" || { echo "创建 uvx 软链失败 ($version_label)"; rm -f "$INSTALL_DIR/uv" "$INSTALL_DIR/uvx"; rm -rf "$tmp_dir"; return 1; }
  fi
  if ! "$INSTALL_DIR/uv" --version >/dev/null 2>&1; then
    echo "uv 安装后无法运行 ($version_label)"; rm -f "$INSTALL_DIR/uv" "$INSTALL_DIR/uvx"; rm -rf "$tmp_dir"; return 1
  fi
  rm -rf "$tmp_dir"
  return 0
}

install_uv(){
  INSTALL_DIR="$HOME/.local/bin"
  ARCHIVE_FILE="uv-aarch64-unknown-linux-gnu.tar.gz"
  mkdir -p "$INSTALL_DIR"

  # 已安装则直接跳过, 不再检测/下载/重装 (重装按钮会先删旧二进制再走这里)
  if [ -x "$INSTALL_DIR/uv" ]; then
    progress_echo "uv 已安装, 跳过安装"
    return 0
  fi

  network_test
  # 在线安装固定最高版本 0.13.14; 失败时退回上一个版本 0.13.13
  UV_FIXED_VERSION="0.13.14"
  UV_FALLBACK_VERSION="0.13.13"
  UV_RELEASE_BASE="${target_proxy:+${target_proxy}/}https://github.com/astral-sh/uv/releases"

  progress_echo "拉取固定版本 uv ${UV_FIXED_VERSION}"
  if ! install_uv_release "v${UV_FIXED_VERSION}" "${UV_RELEASE_BASE}/download/${UV_FIXED_VERSION}/${ARCHIVE_FILE}"; then
    echo "拉取固定版本 uv ${UV_FIXED_VERSION} 失败, 退回上一个版本 uv ${UV_FALLBACK_VERSION}"
    if ! install_uv_release "v${UV_FALLBACK_VERSION}" "${UV_RELEASE_BASE}/download/${UV_FALLBACK_VERSION}/${ARCHIVE_FILE}"; then
      echo "uv 安装失败 (固定版本 ${UV_FIXED_VERSION} 与上一个版本 ${UV_FALLBACK_VERSION} 均失败)"
      return 1
    fi
  fi

  grep -q "$INSTALL_DIR" "$HOME/.bashrc" 2>/dev/null || echo "export PATH=$INSTALL_DIR:\$PATH" >> "$HOME/.bashrc"
  echo "uv 安装完成 ($("$INSTALL_DIR/uv" --version 2>/dev/null | head -n1))"
  progress_echo "uv 安装完成"
}
]==]

local SH_NAPCAT = [==[
configure_napcat_token_ttl(){
  if [ -f "$HOME/napcat/napcat.mjs" ]; then
    sed -i -E "s#static MAX_CREDENTIAL_VALID_SECONDS = [0-9]+#static MAX_CREDENTIAL_VALID_SECONDS = 604800#g" "$HOME/napcat/napcat.mjs"
    sed -i -E 's#Rp\.set\(`revoked:\$\{r\}`, !0, [0-9]+\)#Rp.set(`revoked:${r}`, !0, 604800)#g' "$HOME/napcat/napcat.mjs"
  fi
}
configure_napcat_config_extra(){
  local cfg
  for cfg in "$HOME"/napcat/config/onebot11*.json; do
    [ -f "$cfg" ] || continue
    sed -i -E '/"report_image_as_base64"[[:space:]]*:[[:space:]]*[^,}]*,?/d' "$cfg"
    sed -i -E '/"rkey_server"[[:space:]]*:[[:space:]]*[^,}]*[[:space:]]*,?/d' "$cfg"
  done
}
ensure_napcat_shortcut(){
  # 统一生成可复用的启动脚本与 napcat 快捷命令。
  # 上游脚本被跳过了 LinuxQQ 安装, 不会设置 qq_executable, 它生成的 launcher.sh 会缺少 QQ 路径;
  # 这里始终覆盖为使用绝对路径的版本, 修复旧安装残留的坏启动脚本。
  local qq_bin
  qq_bin="$(command -v qq 2>/dev/null || true)"
  [ -n "$qq_bin" ] || qq_bin="/opt/QQ/qq"
  cat > "$HOME/launcher.sh" <<NAPCATLAUNCHEREOF
#!/bin/bash
cd "$HOME" || exit 1
trap "" SIGPIPE
export NAPCAT_QQ_BIN="\${NAPCAT_QQ_BIN:-$qq_bin}"
  exec xvfb-run -a env LD_PRELOAD="$HOME/libnapcat_launcher.so" "\$NAPCAT_QQ_BIN" --no-sandbox "\$@" 2>/dev/null
NAPCATLAUNCHEREOF
  chmod +x "$HOME/launcher.sh"
  cat > /usr/local/bin/napcat <<NAPCATSHORTCUTEOF
#!/bin/bash
exec "$HOME/launcher.sh" "\$@"
NAPCATSHORTCUTEOF
  chmod +x /usr/local/bin/napcat
}
linuxqq_ready(){
  command -v qq >/dev/null 2>&1 &&
    dpkg-query -W -f='${Status}\n' linuxqq 2>/dev/null | grep -qx 'install ok installed'
}
prepare_apt_downloads(){
  local file changed=0
  export DEBIAN_FRONTEND=noninteractive
  mkdir -p /etc/apt/apt.conf.d
  printf 'Acquire::ForceIPv4 "true";\nAcquire::Retries "3";\n' > /etc/apt/apt.conf.d/99astrbot-force-ipv4
  for file in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [ -f "$file" ] || continue
    if grep -q 'http://mirrors\.tuna\.tsinghua\.edu\.cn' "$file"; then
      sed -i 's#http://mirrors\.tuna\.tsinghua\.edu\.cn#https://mirrors.tuna.tsinghua.edu.cn#g' "$file"
      changed=1
    fi
  done
  if [ "$changed" -eq 1 ]; then
    echo "已将 Ubuntu 清华软件源切换为 HTTPS，正在刷新索引..."
    apt-get -o Acquire::ForceIPv4=true update
  fi
}
use_local_linuxqq_deb(){
  local dest="$1" candidate arch package
  for candidate in "${ASTRBOT_LINUXQQ_FILE:-}" /sdcard/Download/*.deb /storage/emulated/0/Download/*.deb; do
    [ -n "$candidate" ] && [ -f "$candidate" ] || continue
    dpkg-deb --info "$candidate" >/dev/null 2>&1 || continue
    arch=$(dpkg-deb -f "$candidate" Architecture 2>/dev/null)
    package=$(dpkg-deb -f "$candidate" Package 2>/dev/null)
    case "$arch" in arm64|aarch64) ;; *) continue ;; esac
    [ "$package" = "linuxqq" ] || continue
    echo "发现本地 LinuxQQ 安装包: $candidate"
    cp -f "$candidate" "$dest"
    return $?
  done
  return 1
}
get_linuxqq_signed_url(){
  local bare_url="$1"
  local api_url="https://im.qq.com/http2rpc/gotrpc/noauth/trpc.qqntv2.urlsign.UrlSign/GetSign"
  local response_file="$TMPDIR/linuxqq-sign.json"
  local normalized_file="$TMPDIR/linuxqq-sign-normalized.json"
  local payload
  LINUXQQ_SIGNED_URL=""
  payload=$(printf '{"url":"%s"}' "$bare_url")
  echo "正在向 LinuxQQ 官网申请临时下载签名..."
  if ! curl -fL --connect-timeout 15 --max-time 30 \
      -A 'Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 Chrome/124 Safari/537.36' \
      -e 'https://im.qq.com/' \
      -H 'Accept: application/json, text/plain, */*' \
      -H 'Content-Type: application/json' \
      -H 'x-oidb: {"uint32_command":"0x9b8e","uint32_service_type":1}' \
      --data "$payload" "$api_url" -o "$response_file"; then
    echo "获取 LinuxQQ 临时下载签名失败"
    return 1
  fi
  sed 's#\\/#/#g; s#\\u0026#\&#g; s#\\u003d#=#g' "$response_file" > "$normalized_file"
  LINUXQQ_SIGNED_URL=$(grep -Eo '"url"[[:space:]]*:[[:space:]]*"[^"]+"' "$normalized_file" |
    head -n 1 | sed -E 's/^"url"[[:space:]]*:[[:space:]]*"//; s/"$//')
  case "$LINUXQQ_SIGNED_URL" in
    https://*.deb|https://*.deb\?*) return 0 ;;
    *)
      echo "LinuxQQ 签名接口未返回有效下载地址"
      cat "$response_file" 2>/dev/null || true
      LINUXQQ_SIGNED_URL=""
      return 1
      ;;
  esac
}
install_linuxqq(){
  # 指定了目标版本 (如 NapCat 配套版) 时, 即使已装 LinuxQQ 也要强制对齐该版本;
  # 点了「重装」时同样强制重新下载安装, 不走"已安装"跳过。
  if linuxqq_ready && [ -z "$ASTRBOT_LINUXQQ_URL" ] &&
      [ "${ASTRBOT_FORCE_REINSTALL_STEP:-}" != "qq" ]; then echo "LinuxQQ 已安装"; return 0; fi
  local config_url="${ASTRBOT_LINUXQQ_CONFIG_URL:-https://cdn-go.cn/qq-web/im.qq.com_new/latest/rainbow/linuxConfig.js}"
  local config_file="$TMPDIR/linuxqq-config.js"
  local normalized_config="$TMPDIR/linuxqq-config-normalized.js"
  local qq_deb="$HOME/QQ.deb"
  local qq_url="${ASTRBOT_LINUXQQ_URL:-}"
  local package_arch package_name sound_package download_url
  echo "[Sandbox] LinuxQQ 修复流程 v10"
  progress_echo "LinuxQQ 安装中"
  rm -f "$config_file" "$normalized_config"
  if [ -z "$qq_url" ]; then
    echo "正在读取 LinuxQQ 官方发布配置..."
    if ! curl -fL --connect-timeout 15 --max-time 60 "$config_url" -o "$config_file"; then
      echo "获取 LinuxQQ 官方发布配置失败: $config_url"; return 1
    fi
    sed 's#\\/#/#g' "$config_file" > "$normalized_config"
    qq_url=$(grep -Eo "(https?:)?//[^\"'[:space:]]+" "$normalized_config" |
      grep -Ei '(arm64|aarch64)[^[:space:]]*\.deb([?#][^[:space:]]*)?' | head -n 1)
    if [ -z "$qq_url" ]; then
      echo "官方发布配置中未找到 ARM64 LinuxQQ deb 下载地址"
      echo "可临时通过 ASTRBOT_LINUXQQ_URL 指定可信的 ARM64 deb 地址后重试"
      return 1
    fi
    case "$qq_url" in //*) qq_url="https:$qq_url" ;; esac
  fi
  package_arch=$(dpkg-deb -f "$qq_deb" Architecture 2>/dev/null)
  package_name=$(dpkg-deb -f "$qq_deb" Package 2>/dev/null)
  if [ -z "$qq_url" ] && dpkg-deb --info "$qq_deb" >/dev/null 2>&1 &&
      { [ "$package_arch" = "arm64" ] || [ "$package_arch" = "aarch64" ]; } &&
      [ "$package_name" = "linuxqq" ]; then
    echo "复用上次已下载并校验通过的 LinuxQQ 安装包"
  else
    rm -f "$qq_deb"
    echo "正在下载 LinuxQQ ARM64 安装包..."
    download_url="$qq_url"
    if ! curl -fL --connect-timeout 20 --max-time 600 \
        -A 'Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 Chrome/124 Safari/537.36' \
        -e 'https://im.qq.com/' "$download_url" -o "$qq_deb"; then
      rm -f "$qq_deb"
      echo "LinuxQQ 官网直链下载失败，尝试申请兼容签名..."
      if get_linuxqq_signed_url "$qq_url" && [ "$LINUXQQ_SIGNED_URL" != "$qq_url" ] &&
          curl -fL --connect-timeout 20 --max-time 600 \
            -A 'Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 Chrome/124 Safari/537.36' \
            -e 'https://im.qq.com/' "$LINUXQQ_SIGNED_URL" -o "$qq_deb"; then
        :
      else
        rm -f "$qq_deb"
        if ! use_local_linuxqq_deb "$qq_deb"; then echo "LinuxQQ 官网下载安装包失败"; return 1; fi
      fi
    fi
  fi
  if ! dpkg-deb --info "$qq_deb" >/dev/null 2>&1; then
    echo "LinuxQQ 下载文件不是有效的 deb 包"; rm -f "$qq_deb"; return 1
  fi
  package_arch=$(dpkg-deb -f "$qq_deb" Architecture 2>/dev/null)
  package_name=$(dpkg-deb -f "$qq_deb" Package 2>/dev/null)
  case "$package_arch" in arm64|aarch64) ;; *)
    echo "LinuxQQ 安装包架构不匹配: ${package_arch:-未知} (需要 arm64)"; rm -f "$qq_deb"; return 1 ;;
  esac
  if [ "$package_name" != "linuxqq" ]; then
    echo "LinuxQQ 安装包名称异常: ${package_name:-未知}"; rm -f "$qq_deb"; return 1
  fi
  if apt-cache show libasound2t64 >/dev/null 2>&1; then sound_package=libasound2t64; else sound_package=libasound2; fi
  if ! apt-get install -y libnss3 libgbm1 "$sound_package"; then echo "LinuxQQ 运行依赖安装失败"; return 1; fi
  if ! apt-get install -y --allow-downgrades "$qq_deb"; then echo "LinuxQQ deb 安装失败"; return 1; fi
  if ! linuxqq_ready; then echo "LinuxQQ 安装后的命令/包状态验收失败"; return 1; fi
  rm -f "$config_file" "$normalized_config" "$qq_deb"
  progress_echo "LinuxQQ 安装完成"
}
check_napcat_ready(){
  local missing=0
  command -v qq >/dev/null 2>&1 || { echo "[Sandbox] missing NapCat dependency: qq"; missing=1; }
  command -v Xvfb >/dev/null 2>&1 || { echo "[Sandbox] missing NapCat dependency: Xvfb"; missing=1; }
  dpkg-query -W -f='${Status}\n' linuxqq 2>/dev/null | grep -qx 'install ok installed' || { echo "[Sandbox] missing or broken NapCat dependency: linuxqq"; missing=1; }
  dpkg-query -W -f='${Status}\n' libnss3 2>/dev/null | grep -qx 'install ok installed' || { echo "[Sandbox] missing or broken NapCat dependency: libnss3"; missing=1; }
  dpkg-query -W -f='${Status}\n' libnspr4 2>/dev/null | grep -qx 'install ok installed' || { echo "[Sandbox] missing or broken NapCat dependency: libnspr4"; missing=1; }
  { dpkg-query -W -f='${Status}\n' libasound2t64 2>/dev/null || dpkg-query -W -f='${Status}\n' libasound2 2>/dev/null; } | grep -qx 'install ok installed' || { echo "[Sandbox] missing or broken NapCat dependency: libasound2/libasound2t64"; missing=1; }
  [ -f "$HOME/launcher.sh" ] || { echo "[Sandbox] missing NapCat launcher: $HOME/launcher.sh"; missing=1; }
  [ -f "$HOME/libnapcat_launcher.so" ] || { echo "[Sandbox] missing NapCat launcher library: $HOME/libnapcat_launcher.so"; missing=1; }
  [ -d "$HOME/napcat" ] || { echo "[Sandbox] missing NapCat directory: $HOME/napcat"; missing=1; }
  [ "$missing" -eq 0 ]
}
install_napcat_deps(){
  # QQ/NapCat 运行依赖, 幂等: 已装的跳过, 缺失的才装。
  # 独立于 install_linuxqq, 保证「QQ 已装好但依赖缺失」的未完成安装二次进入时能续装依赖。
  local sound_package missing=()
  if apt-cache show libasound2t64 >/dev/null 2>&1; then sound_package=libasound2t64; else sound_package=libasound2; fi
  for p in libnss3 libnspr4 libgbm1 xvfb g++ "$sound_package"; do
    if ! dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -qx 'install ok installed'; then
      missing+=("$p")
    fi
  done
  if [ ${#missing[@]} -eq 0 ]; then
    echo "NapCat 运行依赖已齐全"
    return 0
  fi
  progress_echo "NapCat 运行依赖缺失: ${missing[*]}, 开始安装..."
  export DEBIAN_FRONTEND=noninteractive
  if ! apt-get -o Acquire::ForceIPv4=true install -y "${missing[@]}"; then
    echo "NapCat 运行依赖安装失败"
    return 1
  fi
  progress_echo "NapCat 运行依赖安装完成"
}
]==]

-- 离线安装包处理: 直接使用用户选定的 .tar.gz 文件。
-- QQ 包内找 linuxqq arm64 的 deb 安装; NapCat 包内找 napcat.mjs 目录
-- (或 NapCat.Shell.zip) 解压到 ~/napcat, 并复用包内的 launcher.cpp / libnapcat_launcher.so。
local SH_NAPCAT_OFFLINE = [==[
install_linuxqq_from_targz(){
  local targz="$1" tmp deb sound_package
  [ -n "$targz" ] && [ -f "$targz" ] || { echo "QQ 离线包不存在: $targz"; return 1; }
  echo "QQ 离线包: $targz"
  if linuxqq_ready && [ -z "${ASTRBOT_FORCE_REINSTALL_STEP:-}" ]; then
    echo "LinuxQQ 已安装, 跳过"
    return 0
  fi
  progress_echo "从离线包安装 LinuxQQ"
  tmp=$(mktemp -d)
  if ! tar -xzf "$targz" -C "$tmp"; then echo "QQ 离线包解压失败 (需 .tar.gz)"; rm -rf "$tmp"; return 1; fi
  while IFS= read -r candidate; do
    [ "$(dpkg-deb -f "$candidate" Package 2>/dev/null)" = "linuxqq" ] || continue
    case "$(dpkg-deb -f "$candidate" Architecture 2>/dev/null)" in
      arm64|aarch64) deb="$candidate"; break ;;
    esac
  done < <(find "$tmp" -type f -iname '*.deb')
  [ -n "$deb" ] || { echo "QQ 离线包内未找到 linuxqq 的 arm64 .deb 文件"; rm -rf "$tmp"; return 1; }
  cp -f "$deb" "$HOME/QQ.deb"
  rm -rf "$tmp"
  if apt-cache show libasound2t64 >/dev/null 2>&1; then sound_package=libasound2t64; else sound_package=libasound2; fi
  if ! apt-get install -y libnss3 libgbm1 "$sound_package"; then echo "LinuxQQ 运行依赖安装失败"; return 1; fi
  if ! apt-get install -y --allow-downgrades "$HOME/QQ.deb"; then echo "LinuxQQ deb 安装失败"; return 1; fi
  if ! linuxqq_ready; then echo "LinuxQQ 安装后的命令/包状态验收失败"; return 1; fi
  rm -f "$HOME/QQ.deb"
  progress_echo "LinuxQQ 离线安装完成"
}

install_napcat_from_targz(){
  local targz="$1" tmp ncroot zip f cpp so
  [ -n "$targz" ] && [ -f "$targz" ] || { echo "NapCat 离线包不存在: $targz"; return 1; }
  echo "NapCat 离线包: $targz"
  progress_echo "从离线包安装 NapCat"
  tmp=$(mktemp -d)
  if ! tar -xzf "$targz" -C "$tmp"; then echo "NapCat 离线包解压失败 (需 .tar.gz)"; rm -rf "$tmp"; return 1; fi
  f=$(find "$tmp" -type f -iname 'napcat.mjs' | head -n 1)
  [ -n "$f" ] && ncroot=$(dirname "$f")
  if [ -z "$ncroot" ] || [ ! -f "$ncroot/napcat.mjs" ]; then
    zip=$(find "$tmp" -type f -iname 'napcat.shell.zip' | head -n 1)
    if [ -n "$zip" ]; then
      command -v unzip >/dev/null 2>&1 || apt-get install -y unzip >/dev/null 2>&1 || true
      mkdir -p "$tmp/unzip"
      unzip -oq "$zip" -d "$tmp/unzip"
      f=$(find "$tmp/unzip" -type f -iname 'napcat.mjs' | head -n 1)
      [ -n "$f" ] && ncroot=$(dirname "$f")
    fi
  fi
  [ -n "$ncroot" ] && [ -f "$ncroot/napcat.mjs" ] || { echo "NapCat 离线包内未找到 napcat.mjs"; rm -rf "$tmp"; return 1; }
  rm -rf "$HOME/napcat"
  mkdir -p "$HOME/napcat"
  cp -a "$ncroot"/. "$HOME/napcat/"
  so=$(find "$tmp" -type f -name 'libnapcat_launcher.so' | head -n 1)
  cpp=$(find "$tmp" -type f -name 'launcher.cpp' | head -n 1)
  if [ -n "$so" ]; then
    cp -f "$so" "$HOME/libnapcat_launcher.so"
  elif [ -n "$cpp" ]; then
    cp -f "$cpp" "$HOME/launcher.cpp"
    if ! g++ -shared -fPIC "$HOME/launcher.cpp" -o "$HOME/libnapcat_launcher.so" -ldl; then
      echo "编译 libnapcat_launcher.so 失败"; rm -rf "$tmp"; return 1
    fi
  fi
  rm -rf "$tmp"
  progress_echo "NapCat 离线解压完成"
}
]==]

-- ============================================================
-- 通用离线安装: 从手机存储选择本地离线包 (.tar.gz/.tgz/.tar.xz/.zip/.deb/可执行文件/目录)
-- 各步骤分别从离线包中提取所需文件并安装, 不依赖联网下载安装包本体。
-- ============================================================
local SH_OFFLINE = [==[
extract_offline_archive(){
  local src="$1" dest="$2" name
  [ -n "$src" ] && [ -f "$src" ] || { echo "离线包不存在: $src"; return 1; }
  name=$(basename "$src" | tr 'A-Z' 'a-z')
  echo "正在解压离线包: $(basename "$src") (大文件请耐心等待)..."
  mkdir -p "$dest"
  case "$name" in
    *.tar.gz|*.tgz) tar -xzf "$src" -C "$dest" ;;
    *.tar.xz|*.txz) tar -xJf "$src" -C "$dest" ;;
    *.tar.bz2|*.tbz2) tar -xjf "$src" -C "$dest" ;;
    *.tar) tar -xf "$src" -C "$dest" ;;
    *.zip)
      if ! command -v unzip >/dev/null 2>&1; then
        apt-get install -y unzip >/dev/null 2>&1 || true
      fi
      if ! command -v unzip >/dev/null 2>&1; then echo "缺少 unzip, 无法解压 .zip 离线包"; return 1; fi
      unzip -oq "$src" -d "$dest"
      ;;
    *) return 2 ;;
  esac
}

install_local_debs(){
  local src="$1" f debs=()
  if [ -d "$src" ]; then
    while IFS= read -r f; do [ -n "$f" ] && debs+=("$f"); done < <(find "$src" -type f -name '*.deb')
  elif [ -f "$src" ]; then
    debs+=("$src")
  fi
  if [ ${#debs[@]} -eq 0 ]; then echo "离线包内未找到 .deb 安装包"; return 1; fi
  echo "发现 ${#debs[@]} 个 .deb 包, 开始安装..."
  export DEBIAN_FRONTEND=noninteractive
  dpkg -i "${debs[@]}" || true
  dpkg --configure -a || true
  apt-get -f install -y --no-download >/dev/null 2>&1 || true
  dpkg --configure -a || true
}

install_base_offline(){
  local pkg="$1" kind="$2" tmp rc
  progress_echo "从离线包安装基础命令..."
  if [ "$kind" = "dir" ]; then
    install_local_debs "$pkg" || return 1
  else
    tmp=$(mktemp -d)
    extract_offline_archive "$pkg" "$tmp"; rc=$?
    if [ $rc -eq 2 ]; then
      install_local_debs "$pkg" || { rm -rf "$tmp"; return 1; }
    elif [ $rc -eq 0 ]; then
      install_local_debs "$tmp" || { rm -rf "$tmp"; return 1; }
    else
      rm -rf "$tmp"; return 1
    fi
    rm -rf "$tmp"
  fi
  local miss=()
  for c in sudo git curl; do command -v "$c" >/dev/null 2>&1 || miss+=("$c"); done
  if [ ${#miss[@]} -gt 0 ]; then
    echo "基础命令离线安装后仍缺少: ${miss[*]} (离线包需包含完整依赖 .deb)"
    return 1
  fi
  progress_echo "基础命令离线安装完成"
}

install_uv_offline(){
  local pkg="$1" tmp rc uvbin uvxbin
  progress_echo "uv 离线安装中..."
  tmp=$(mktemp -d)
  extract_offline_archive "$pkg" "$tmp"; rc=$?
  if [ $rc -eq 2 ]; then
    uvbin="$pkg"
  elif [ $rc -eq 0 ]; then
    uvbin=$(find "$tmp" -type f -name uv | head -n1)
  else
    rm -rf "$tmp"; return 1
  fi
  if [ -z "$uvbin" ] || [ ! -f "$uvbin" ]; then rm -rf "$tmp"; echo "离线包内未找到 uv 可执行文件"; return 1; fi
  mkdir -p "$HOME/.local/bin"
  if ! cp -f "$uvbin" "$HOME/.local/bin/uv"; then rm -rf "$tmp"; echo "复制 uv 失败"; return 1; fi
  chmod +x "$HOME/.local/bin/uv"
  if [ $rc -eq 0 ]; then uvxbin=$(find "$tmp" -type f -name uvx | head -n1); else uvxbin=""; fi
  if [ -n "$uvxbin" ] && [ -f "$uvxbin" ]; then
    cp -f "$uvxbin" "$HOME/.local/bin/uvx" && chmod +x "$HOME/.local/bin/uvx"
  else
    ln -sf "$HOME/.local/bin/uv" "$HOME/.local/bin/uvx"
  fi
  grep -q "$HOME/.local/bin" "$HOME/.bashrc" 2>/dev/null || echo 'export PATH=$HOME/.local/bin:$PATH' >> "$HOME/.bashrc"
  rm -rf "$tmp"
  if ! "$HOME/.local/bin/uv" --version >/dev/null 2>&1; then echo "uv 无法运行 (架构不匹配或文件损坏)"; return 1; fi
  progress_echo "uv 离线安装完成 ($("$HOME/.local/bin/uv" --version 2>/dev/null | head -n1))"
}

install_astrbot_offline(){
  local pkg="$1" kind="$2" tmp rc src root
  progress_echo "AstrBot 离线安装中..."
  tmp=$(mktemp -d)
  if [ "$kind" = "dir" ]; then
    src="$pkg"
  else
    extract_offline_archive "$pkg" "$tmp"; rc=$?
    if [ $rc -ne 0 ]; then rm -rf "$tmp"; echo "离线包解压失败 (需 .tar.gz/.tgz/.tar.xz/.zip)"; return 1; fi
    src="$tmp"
  fi
  root=$(find "$src" -type f -name pyproject.toml 2>/dev/null | while IFS= read -r f; do d=$(dirname "$f"); [ -f "$d/main.py" ] && echo "$d"; done | awk -F/ '{print NF " " $0}' | sort -n | head -n1 | cut -d' ' -f2-)
  if [ -z "$root" ] || [ ! -f "$root/pyproject.toml" ] || [ ! -f "$root/main.py" ]; then
    echo "离线包内未找到 AstrBot 项目 (需包含 pyproject.toml 与 main.py)"
    rm -rf "$tmp"; return 1
  fi
  rm -rf "$HOME/AstrBot"; mkdir -p "$HOME/AstrBot"
  if ! cp -a "$root"/. "$HOME/AstrBot/"; then rm -rf "$tmp"; echo "复制 AstrBot 文件失败"; return 1; fi
  rm -rf "$tmp"
  cd "$HOME/AstrBot" || return 1
  [ -d "$HOME/AstrBot/data" ] || mkdir -p "$HOME/AstrBot/data"
  if [ ! -x "$HOME/.local/bin/uv" ]; then echo "未检测到 uv, 请先安装 uv (在线或离线)"; return 1; fi
  if [ -d .venv ] && "$HOME/.local/bin/uv" run --no-sync python -c "import aiohttp" >/dev/null 2>&1; then
    echo "复用离线包内 .venv 依赖环境"
  else
    progress_echo "离线包未含可用 .venv, 尝试用本机 uv 缓存离线同步依赖..."
    if ! UV_OFFLINE=1 "$HOME/.local/bin/uv" sync; then
      echo "AstrBot 依赖同步失败: 请使用包含完整 .venv 的离线包, 或确认 uv 本地缓存完整"
      return 1
    fi
  fi
  progress_echo "AstrBot 离线安装完成"
}

install_node24_offline(){
  local pkg="$1" kind="$2" tmp rc srcroot nodebin nodedir dest pnpmbin
  progress_echo "Node.js 离线安装中..."
  tmp=$(mktemp -d)
  if [ "$kind" = "dir" ]; then
    srcroot="$pkg"
    nodebin=$(find "$pkg" -type f -path '*/bin/node' | head -n1)
    if [ -z "$nodebin" ]; then rm -rf "$tmp"; echo "离线目录内未找到 node (需为官方解压目录, 含 bin/node)"; return 1; fi
    nodedir=$(dirname "$(dirname "$nodebin")")
  else
    extract_offline_archive "$pkg" "$tmp"; rc=$?
    if [ $rc -ne 0 ]; then rm -rf "$tmp"; echo "离线包解压失败 (需 node-v*-linux-arm64.tar.xz/.tar.gz/.zip)"; return 1; fi
    srcroot="$tmp"
    nodebin=$(find "$tmp" -type f -path '*/bin/node' | head -n1)
    [ -n "$nodebin" ] || nodebin=$(find "$tmp" -type f -name node -perm -u+x | head -n1)
    if [ -z "$nodebin" ]; then rm -rf "$tmp"; echo "离线包内未找到 node 可执行文件"; return 1; fi
    nodedir=$(dirname "$(dirname "$nodebin")")
  fi
  rm -rf /usr/local/lib/nodejs
  mkdir -p /usr/local/lib/nodejs
  dest="/usr/local/lib/nodejs/node-offline"
  if ! cp -a "$nodedir" "$dest"; then rm -rf "$tmp"; echo "安装 node 文件失败"; return 1; fi
  for b in node npm npx corepack; do
    [ -e "$dest/bin/$b" ] && ln -sf "$dest/bin/$b" "/usr/local/bin/$b"
  done
  pnpmbin=$(find "$srcroot" -type f -name pnpm 2>/dev/null | head -n1)
  if [ -n "$pnpmbin" ] && [ -f "$pnpmbin" ]; then
    cp -f "$pnpmbin" /usr/local/bin/pnpm && chmod +x /usr/local/bin/pnpm
    echo "已安装离线包内 pnpm"
  fi
  rm -rf "$tmp"
  command -v node >/dev/null 2>&1 || { echo "Node.js 离线安装后 node 缺失"; return 1; }
  progress_echo "Node.js $(node -v) 离线安装完成"
  if command -v pnpm >/dev/null 2>&1 && pnpm --version >/dev/null 2>&1; then
    progress_echo "pnpm $(pnpm --version) 已就绪"
    return 0
  fi
  if command -v corepack >/dev/null 2>&1; then
    export COREPACK_ENABLE_DOWNLOAD_PROMPT=0 CI=1
    export COREPACK_NPM_REGISTRY="https://registry.npmmirror.com"
    export npm_config_registry="https://registry.npmmirror.com"
    progress_echo "尝试用本机 corepack 缓存离线安装 pnpm..."
    if echo "y" | COREPACK_ENABLE_NETWORK=0 corepack enable pnpm >/dev/null 2>&1; then
      for d in "$dest/bin" /usr/bin /usr/local/bin; do
        [ -e "$d/pnpm" ] && ln -sf "$d/pnpm" /usr/local/bin/pnpm
      done
      if command -v pnpm >/dev/null 2>&1 && COREPACK_ENABLE_NETWORK=0 pnpm --version >/dev/null 2>&1; then
        progress_echo "pnpm $(COREPACK_ENABLE_NETWORK=0 pnpm --version) 已就绪"
        return 0
      fi
    fi
  fi
  echo "Node.js 已离线安装, 但未找到 pnpm: 请在离线包中附带 pnpm 可执行文件, 或先用在线安装生成缓存"
  return 1
}

install_redis_offline(){
  local pkg="$1" kind="$2" tmp rc src
  tmp=$(mktemp -d)
  if [ "$kind" = "dir" ]; then
    src="$pkg"
  else
    case "$(basename "$pkg" | tr 'A-Z' 'a-z')" in
      *.deb) src="$pkg" ;;
      *)
        extract_offline_archive "$pkg" "$tmp"; rc=$?
        if [ $rc -ne 0 ]; then rm -rf "$tmp"; echo "Redis 离线包需为 .deb 或含 .deb 的 .tar.gz/.zip"; return 1; fi
        src="$tmp"
        ;;
    esac
  fi
  progress_echo "从离线包安装 Redis..."
  install_local_debs "$src" || { rm -rf "$tmp"; return 1; }
  rm -rf "$tmp"
  if ! command -v redis-server >/dev/null 2>&1 || ! command -v redis-cli >/dev/null 2>&1; then
    echo "Redis 离线安装后命令缺失 (离线包需包含 redis-server/redis-tools 及依赖 .deb)"
    return 1
  fi
  if ! redis_start_service; then
    echo "Redis 启动失败 (请检查 6379 端口占用或 /var/log/redis/redis-server.log)"
    return 1
  fi
  RV=$(redis-server --version 2>/dev/null | grep -oE 'v=[0-9]+\.[0-9]+\.[0-9]+' | head -n1 | cut -d= -f2)
  progress_echo "Redis $L_INSTALLED${RV:+ ($RV)}"
}

install_yunzai_offline(){
  local pkg="$1" kind="$2" tmp rc src root
  progress_echo "Yunzai 离线安装中..."
  tmp=$(mktemp -d)
  if [ "$kind" = "dir" ]; then
    src="$pkg"
  else
    extract_offline_archive "$pkg" "$tmp"; rc=$?
    if [ $rc -ne 0 ]; then rm -rf "$tmp"; echo "Yunzai 离线包解压失败 (需 .tar.gz/.tgz/.tar.xz/.zip)"; return 1; fi
    src="$tmp"
  fi
  root=$(find "$src" -type f -name package.json 2>/dev/null | awk -F/ '{print NF " " $0}' | sort -n | head -n1 | cut -d' ' -f2-)
  if [ -z "$root" ]; then rm -rf "$tmp"; echo "离线包内未找到 package.json"; return 1; fi
  root=$(dirname "$root")
  rm -rf "$HOME/Yunzai"; mkdir -p "$HOME/Yunzai"
  if ! cp -a "$root"/. "$HOME/Yunzai/"; then rm -rf "$tmp"; echo "复制 Yunzai 文件失败"; return 1; fi
  rm -rf "$tmp"
  cd "$HOME/Yunzai" || return 1
  if ! command -v node >/dev/null 2>&1 || ! command -v pnpm >/dev/null 2>&1; then
    echo "未检测到 Node.js/pnpm, 请先安装 Node.js (在线或离线)"
    return 1
  fi
  if [ -d node_modules ]; then
    echo "复用离线包内 node_modules"
  else
    progress_echo "离线包未含 node_modules, 尝试用本机 pnpm 缓存离线安装依赖..."
    export PUPPETEER_SKIP_DOWNLOAD=true CI=true
    if ! pnpm i --offline; then
      echo "Yunzai 依赖安装失败: 请使用包含 node_modules 的离线包, 或确认 pnpm 本地缓存完整"
      return 1
    fi
  fi
  if ! command -v ffmpeg >/dev/null 2>&1; then
    apt-get install -y --no-download ffmpeg >/dev/null 2>&1 || true
  fi
  progress_echo "Yunzai 离线安装完成"
}

install_gsuid_offline(){
  local pkg="$1" kind="$2" tmp rc src root
  progress_echo "gsuid_core 离线安装中 (正在解压大文件, 请稍候)..."
  tmp=$(mktemp -d)
  if [ "$kind" = "dir" ]; then
    src="$pkg"
  else
    extract_offline_archive "$pkg" "$tmp"; rc=$?
    if [ $rc -ne 0 ]; then rm -rf "$tmp"; echo "gsuid_core 离线包解压失败"; return 1; fi
    src="$tmp"
  fi
  root=$(find "$src" -type f -name pyproject.toml 2>/dev/null | awk -F/ '{print NF " " $0}' | sort -n | head -n1 | cut -d' ' -f2-)
  if [ -z "$root" ]; then rm -rf "$tmp"; echo "离线包内未找到 pyproject.toml"; return 1; fi
  root=$(dirname "$root")
  rm -rf "$HOME/gsuid_core"; mkdir -p "$HOME/gsuid_core"
  if ! cp -a "$root"/. "$HOME/gsuid_core/"; then rm -rf "$tmp"; echo "复制 gsuid_core 文件失败"; return 1; fi
  rm -rf "$tmp"
  cd "$HOME/gsuid_core" || return 1
  if [ ! -x "$HOME/.local/bin/uv" ]; then echo "未检测到 uv, 请先安装 uv (在线或离线)"; return 1; fi
  if [ -d .venv ]; then
    echo "复用离线包内 .venv 依赖环境"
    [ -x .venv/bin/python ] && .venv/bin/python -m ensurepip >/dev/null 2>&1 || true
  else
    progress_echo "离线包未含 .venv, 尝试用本机 uv 缓存离线同步依赖..."
    if ! UV_OFFLINE=1 "$HOME/.local/bin/uv" sync --python 3.13; then
      echo "gsuid_core 依赖同步失败: 请使用包含 .venv 的离线包, 或确认 uv/Python 缓存完整"
      return 1
    fi
    "$HOME/.local/bin/uv" run --no-sync python -m ensurepip >/dev/null 2>&1 || true
  fi
  progress_echo "gsuid_core 离线安装完成"
}

install_cloudflared_offline(){
  local pkg="$1" tmp rc bin
  progress_echo "网络穿透 离线安装中..."
  tmp=$(mktemp -d)
  extract_offline_archive "$pkg" "$tmp"; rc=$?
  if [ $rc -eq 2 ]; then
    bin="$pkg"
  elif [ $rc -eq 0 ]; then
    bin=$(find "$tmp" -type f -name 'cloudflared*' | head -n1)
    [ -n "$bin" ] || bin=$(find "$tmp" -type f -perm -u+x | head -n1)
  else
    rm -rf "$tmp"; return 1
  fi
  if [ -z "$bin" ] || [ ! -f "$bin" ]; then rm -rf "$tmp"; echo "离线包内未找到 cloudflared 可执行文件"; return 1; fi
  if ! install -m 0755 "$bin" /usr/local/bin/cloudflared; then rm -rf "$tmp"; echo "安装 cloudflared 失败"; return 1; fi
  rm -rf "$tmp"
  write_gsuid_tunnel_script
  if ! cloudflared --version >/dev/null 2>&1; then echo "cloudflared 无法运行 (请确认是 arm64 可执行文件)"; return 1; fi
  progress_echo "网络穿透 $L_INSTALLED ($(cloudflared --version 2>&1 | head -n1))"
}

install_opencode_offline(){
  local pkg="$1" tmp rc bin dest="$HOME/.opencode/bin"
  progress_echo "opencode 离线安装中..."
  tmp=$(mktemp -d)
  extract_offline_archive "$pkg" "$tmp"; rc=$?
  if [ $rc -eq 2 ]; then
    bin="$pkg"
  elif [ $rc -eq 0 ]; then
    bin=$(find "$tmp" -type f -name opencode | head -n1)
    [ -n "$bin" ] || bin=$(find "$tmp" -type f -perm -u+x | head -n1)
  else
    rm -rf "$tmp"; return 1
  fi
  if [ -z "$bin" ] || [ ! -f "$bin" ]; then rm -rf "$tmp"; echo "离线包内未找到 opencode 可执行文件"; return 1; fi
  mkdir -p "$dest"
  if ! cp -f "$bin" "$dest/opencode"; then rm -rf "$tmp"; echo "复制 opencode 失败"; return 1; fi
  chmod +x "$dest/opencode"
  rm -rf "$tmp"
  "$dest/opencode" --version > "$dest/.opencode-installed" 2>/dev/null || echo "v2" > "$dest/.opencode-installed"
  grep -q '.opencode/bin' "$HOME/.bashrc" 2>/dev/null || echo 'export PATH=$HOME/.opencode/bin:$PATH' >> "$HOME/.bashrc"
  progress_echo "opencode 离线安装完成: $("$dest/opencode" --version 2>/dev/null || echo v2)"
}
]==]

local SH_ASTRBOT = [==[
install_astrbot(){
  local INSTALL_DIR="$HOME/AstrBot"
  local CLONE_TEMP_DIR="$HOME/AstrBot_tmp"
  rm -rf "$CLONE_TEMP_DIR"
  killall uv 2>/dev/null
  if [ -d "$INSTALL_DIR" ] && { [ ! -f "$INSTALL_DIR/pyproject.toml" ] || [ ! -f "$INSTALL_DIR/main.py" ]; }; then
    echo "AstrBot 安装目录不完整，准备重新安装..."
    rm -rf "$INSTALL_DIR"
  fi
  if [ ! -d "$INSTALL_DIR" ]; then
    cd $HOME
    progress_echo "AstrBot $L_NOT_INSTALLED，$L_INSTALLING..."
    echo "正在获取 AstrBot 最新版本..."
    if [ -n "$CUSTOM_GIT_CLONE" ]; then
      echo "使用自定义 Git Clone 命令..."
      if ! eval "$CUSTOM_GIT_CLONE"; then echo "自定义 Git Clone 命令执行失败"; exit 1; fi
      if [ -d "AstrBot" ]; then mv "AstrBot" "$CLONE_TEMP_DIR"; else echo "错误: 未找到 AstrBot 目录"; exit 1; fi
    else
      network_test
      LATEST_TAG=$(git ls-remote --tags --sort='-v:refname' ${target_proxy:+${target_proxy}/}https://github.com/AstrBotDevs/AstrBot.git | awk -F'/' '{print $3}' | sed 's/\^{}//g' | grep -E '^v?[0-9]+(\.[0-9]+){1,2}$' | head -n 1)
      if [ -z "$LATEST_TAG" ]; then echo "警告: 无法获取最新 tag，使用 master 分支"; CLONE_BRANCH="master"; else echo "最新正式版: $LATEST_TAG"; CLONE_BRANCH="$LATEST_TAG"; fi
      echo "正在克隆 AstrBot 仓库，分支/标签: $CLONE_BRANCH..."
      if ! git clone --depth=1 --branch "$CLONE_BRANCH" ${target_proxy:+${target_proxy}/}https://github.com/AstrBotDevs/AstrBot.git "$CLONE_TEMP_DIR"; then
        echo "克隆 AstrBot 仓库失败"; rm -rf "$CLONE_TEMP_DIR"; exit 1
      fi
    fi
    mv "$CLONE_TEMP_DIR" "$INSTALL_DIR"
  else
    progress_echo "AstrBot $L_INSTALLED"
  fi
  progress_echo "AstrBot 初始化中"
  cd "$INSTALL_DIR"
  if [ ! -d "$INSTALL_DIR/data" ]; then
    echo "检测到 data 目录不存在，初始化默认数据目录（不导入旧账号信息）..."
    mkdir "$INSTALL_DIR/data"
    rm -rf "$INSTALL_DIR/.venv"
  fi
  if [ ! -d "$INSTALL_DIR/.venv" ] || ! $HOME/.local/bin/uv run --no-sync python -c "import aiohttp" >/dev/null 2>&1; then
    echo "同步 AstrBot 依赖..."
    if ! $HOME/.local/bin/uv sync; then echo "依赖同步失败"; exit 1; fi
  fi
  progress_echo "AstrBot 安装完成"
}
]==]

local SH_NONEBOT = [==[
ensure_nonebot_tool_section(){
  # 确保 pyproject.toml 里有 [tool.nonebot] 段 (nonebot2 仓库本身没有, 必须手动加)
  if ! grep -q '^\[tool\.nonebot\]' pyproject.toml 2>/dev/null; then
    echo "写入 [tool.nonebot] 段..."
    cat >> pyproject.toml << 'NONEBOT_TOMLEOF'

[tool.nonebot]
plugins = []
plugin_dirs = ["plugins"]
NONEBOT_TOMLEOF
  fi
  mkdir -p plugins
}
install_nonebot(){
  local INSTALL_DIR="$HOME/nonebot2"
  if [ ! -d "$INSTALL_DIR/.git" ] && [ ! -f "$INSTALL_DIR/pyproject.toml" ]; then
    progress_echo "NoneBot2 $L_NOT_INSTALLED，$L_INSTALLING..."
    network_test
    echo "克隆 nonebot2 仓库..."
    if ! git clone --depth=1 --branch master "${target_proxy:+${target_proxy}/}https://github.com/nonebot/nonebot2.git" "$INSTALL_DIR"; then
      echo "克隆 nonebot2 仓库失败"; exit 1
    fi
  fi
  cd "$INSTALL_DIR"
  ensure_nonebot_tool_section
  progress_echo "同步依赖 (uv sync --all-extras)..."
  if ! $HOME/.local/bin/uv sync --all-extras; then echo "uv sync 失败"; exit 1; fi
  progress_echo "NoneBot2 $L_INSTALLED"
}
]==]

local SH_GSUID = [==[
install_gsuid(){
  local INSTALL_DIR="$HOME/gsuid_core"
  if [ -d "$INSTALL_DIR" ] && [ ! -f "$INSTALL_DIR/pyproject.toml" ]; then
    progress_echo "gsuid_core 安装目录不完整，准备重新安装..."
    rm -rf "$INSTALL_DIR"
  fi
  if [ ! -d "$INSTALL_DIR" ]; then
    cd $HOME
    progress_echo "gsuid_core $L_NOT_INSTALLED，$L_INSTALLING..."
    network_test
    if ! git clone --depth=1 --single-branch "${target_proxy:+${target_proxy}/}https://github.com/Genshin-bots/gsuid_core.git" "$INSTALL_DIR"; then
      echo "克隆 gsuid_core 仓库失败"; rm -rf "$INSTALL_DIR"; exit 1
    fi
  else
    progress_echo "gsuid_core $L_INSTALLED"
  fi
  progress_echo "安装 Python 3.13..."
  if ! $HOME/.local/bin/uv python install 3.13; then echo "uv python install 3.13 失败"; exit 1; fi
  cd "$INSTALL_DIR"
  progress_echo "同步依赖 (uv sync)..."
  if ! $HOME/.local/bin/uv sync --python 3.13; then echo "依赖同步失败"; exit 1; fi
  if ! $HOME/.local/bin/uv run python -m ensurepip; then echo "ensurepip 初始化失败"; exit 1; fi
  progress_echo "gsuid_core 安装完成"
}
]==]

-- 网络穿透: cloudflared 快速隧道 (免注册, 自动生成 trycloudflare.com 公网地址),
-- 用于 gsuid_core「发出/登陆地址」等需要公网可达的场景。
-- 同时安装 gsuid-tunnel 快捷命令: 容器内直接 `gsuid-tunnel [端口]` 一键开穿 (默认 8765)。
local SH_TUNNEL = [==[
write_gsuid_tunnel_script(){
  cat > /usr/local/bin/gsuid-tunnel <<'TUNNELEOF'
#!/bin/bash
# gsuid_core 一键内网穿透: 把本机端口映射为公网 https 地址
# 用法: gsuid-tunnel [本地端口]   (默认 8765)
PORT="${1:-8765}"
echo "gsuid_core 穿透启动中: http://127.0.0.1:${PORT} -> 公网地址 (见下方 trycloudflare.com 链接)"
exec cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:${PORT}"
TUNNELEOF
  chmod +x /usr/local/bin/gsuid-tunnel
}
install_cloudflared(){
  progress_echo "网络穿透 $L_NOT_INSTALLED，$L_INSTALLING..."
  local ARCH CF_ARCH
  ARCH="$(uname -m)"
  case "$ARCH" in
    aarch64|arm64) CF_ARCH="arm64" ;;
    armv7l|armv8l|armhf) CF_ARCH="arm" ;;
    x86_64) CF_ARCH="amd64" ;;
    *) echo "不支持的架构: $ARCH"; exit 1 ;;
  esac
  network_test
  local URL="${target_proxy:+${target_proxy}/}https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${CF_ARCH}"
  local TMP_BIN="$TMPDIR/cloudflared"
  progress_echo "下载 cloudflared ($CF_ARCH)..."
  if ! curl -fL --connect-timeout 20 --retry 2 -o "$TMP_BIN" "$URL"; then
    echo "cloudflared 下载失败"; rm -f "$TMP_BIN"; exit 1
  fi
  chmod +x "$TMP_BIN"
  mv "$TMP_BIN" /usr/local/bin/cloudflared
  if ! command -v cloudflared >/dev/null 2>&1; then echo "cloudflared 安装后命令缺失"; exit 1; fi
  write_gsuid_tunnel_script
  cloudflared --version 2>&1 | head -n 1
  progress_echo "网络穿透 $L_INSTALLED (快捷命令: gsuid-tunnel)"
}
]==]

local SH_REDIS_SERVICE = [==[
redis_ping_ok(){
  command -v redis-cli >/dev/null 2>&1 || return 1
  [ "$(redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null)" = "PONG" ]
}
redis_start_service(){
  if redis_ping_ok; then
    return 0
  fi
  mkdir -p /var/lib/redis /var/log/redis /run/redis 2>/dev/null || true
  if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    systemctl enable redis-server >/dev/null 2>&1 || true
    systemctl start redis-server >/dev/null 2>&1 || systemctl restart redis-server >/dev/null 2>&1 || true
    for i in 1 2 3 4 5; do
      if redis_ping_ok; then return 0; fi
      sleep 1
    done
  fi
  if redis_ping_ok; then return 0; fi
  if [ -f /etc/redis/redis.conf ]; then
    redis-server /etc/redis/redis.conf --daemonize yes --supervised no >/dev/null 2>&1 || true
  fi
  if ! redis_ping_ok; then
    redis-server --daemonize yes --bind 127.0.0.1 --port 6379 --dir /var/lib/redis \
      --logfile /var/log/redis/redis-server.log >/dev/null 2>&1 || true
  fi
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if redis_ping_ok; then
      return 0
    fi
    sleep 1
  done
  return 1
}
]==]

local SH_REDIS = [==[
install_redis(){
  progress_echo "Redis $L_NOT_INSTALLED，$L_INSTALLING..."
  export DEBIAN_FRONTEND=noninteractive
  local apt_opts="-o Acquire::ForceIPv4=true"
  # 必须使用 Redis 官方源安装最新版; 任何一步失败都直接报错, 不回退系统旧版
  if ! command -v curl >/dev/null 2>&1; then echo "缺少 curl, 无法配置 Redis 官方源"; return 1; fi
  if ! command -v gpg >/dev/null 2>&1; then
    progress_echo "安装 gnupg..."
    apt-get $apt_opts update || true
    if ! apt-get $apt_opts install -y gnupg; then echo "gnupg 安装失败, 无法配置 Redis 官方源"; return 1; fi
  fi
  local key_tmp="$TMPDIR/redis-deb.key"
  if ! curl -fsSL --connect-timeout 20 --retry 2 https://packages.redis.io/keys/deb -o "$key_tmp" || [ ! -s "$key_tmp" ]; then
    echo "Redis 官方源密钥获取失败"; rm -f "$key_tmp"; return 1
  fi
  mkdir -p /usr/share/keyrings /etc/apt/sources.list.d
  if ! gpg --dearmor --yes -o /usr/share/keyrings/redis-archive-keyring.gpg "$key_tmp"; then
    echo "Redis 官方源密钥导入失败"; rm -f "$key_tmp"; return 1
  fi
  chmod 644 /usr/share/keyrings/redis-archive-keyring.gpg
  rm -f "$key_tmp"
  local codename="noble"
  if [ -r /etc/os-release ]; then
    . /etc/os-release
    codename="${VERSION_CODENAME:-${UBUNTU_CODENAME:-noble}}"
  fi
  echo "deb [signed-by=/usr/share/keyrings/redis-archive-keyring.gpg] https://packages.redis.io/deb $codename main" > /etc/apt/sources.list.d/redis.list
  if ! apt-get $apt_opts update; then echo "Redis 官方源刷新失败"; return 1; fi
  echo "Redis 官方源已启用"
  if ! apt-get $apt_opts install -y redis-server redis-tools; then echo "Redis 安装失败"; return 1; fi
  if ! command -v redis-server >/dev/null 2>&1 || ! command -v redis-cli >/dev/null 2>&1; then
    echo "Redis 安装后命令缺失"; return 1
  fi
  if ! redis_start_service; then
    echo "Redis 启动失败 (请检查 6379 端口占用或 /var/log/redis/redis-server.log)"
    return 1
  fi
  RV=$(redis-server --version 2>/dev/null | grep -oE 'v=[0-9]+\.[0-9]+\.[0-9]+' | head -n1 | cut -d= -f2)
  progress_echo "Redis $L_INSTALLED${RV:+ ($RV)}"
}
]==]


-- node.js.24 使用 NodeSource 24.x 仓库通过 apt 安装，包含 npm/npx/corepack
-- 原 node.js.26 已由本步骤替换; Yunzai 等步骤共用
local SH_NODE24 = [==[
install_node24(){
  # 前置依赖: ca-certificates / curl / gnupg
  if ! sudo apt update; then
    progress_echo "软件源刷新失败, Node.js 安装已停止"; exit 1
  fi
  if ! sudo apt install -y ca-certificates curl gnupg; then
    progress_echo "Node.js 前置依赖安装失败, 已停止"; exit 1
  fi
  if command -v node >/dev/null 2>&1; then
    local v
    v=$(node --version 2>/dev/null)
    case "$v" in
      v24*)
        progress_echo "Node.js 24 已安装 ($v)"
        return 0
        ;;
    esac
  fi
  progress_echo "配置 NodeSource 24.x 仓库..."
  # 配置 NodeSource 24.x 仓库
  if ! curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -; then
    progress_echo "NodeSource 仓库配置失败"; exit 1
  fi
  progress_echo "安装 nodejs（含 npm / npx / corepack）..."
  # 安装 nodejs（含 npm / npx / corepack）
  if ! sudo apt install -y nodejs; then
    progress_echo "Node.js 安装失败"; exit 1
  fi
  progress_echo "Node.js $(node -v) 安装完成"
}
install_pnpm(){
  # corepack 首次下载 pnpm 的 [Y/n] 提示自动确认 (含 shim 触发的隐式下载)
  export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
  export CI=1
  if command -v pnpm >/dev/null 2>&1; then
    progress_echo "pnpm $(pnpm --version) 已安装"
    return 0
  fi
  progress_echo "下载并安装 pnpm (corepack)..."
  export PUPPETEER_SKIP_DOWNLOAD=true
  # 走 npmmirror, 避免 corepack/npm 默认源在国外被墙
  export COREPACK_NPM_REGISTRY="https://registry.npmmirror.com"
  export npm_config_registry="https://registry.npmmirror.com"
  if ! echo "y" | corepack enable pnpm; then
    echo "corepack enable 失败, 回退 npm 全局安装..."
    if ! echo "y" | npm i -g pnpm --registry=https://registry.npmmirror.com; then echo "pnpm 安装失败"; exit 1; fi
  fi
  # corepack 生成的 shim 与 node 同目录 (官方 node 目录), 软链到 /usr/local/bin 供所有 shell 使用;
  # 首次运行 pnpm 会自动按 corepack 下载对应版本, 用 echo y 自动确认安装提示
  for d in /usr/local/lib/nodejs/node-*/bin "$HOME"/.nvm/versions/node/*/bin /usr/bin /usr/local/bin; do
    [ -e "$d/pnpm" ] && ln -sf "$d/pnpm" /usr/local/bin/pnpm
  done
  if ! command -v pnpm >/dev/null 2>&1; then echo "pnpm 安装失败"; exit 1; fi
  if ! echo "y" | pnpm --version >/dev/null 2>&1; then
    echo "pnpm 不可用, 尝试回退 npm 全局安装..."
    if ! echo "y" | npm i -g pnpm --registry=https://registry.npmmirror.com; then echo "pnpm 安装失败"; exit 1; fi
  fi
  progress_echo "pnpm $(pnpm --version) 安装完成"
}
]==]

local SH_YUNZAI = [==[
install_yunzai(){
  local INSTALL_DIR="$HOME/Yunzai"
  # 完整安装判定: 仓库已克隆 (package.json) 且依赖已装好 (node_modules)
  if [ -f "$INSTALL_DIR/package.json" ] && [ -d "$INSTALL_DIR/node_modules" ]; then
    progress_echo "Yunzai $L_INSTALLED"
    install_node24
    cd "$INSTALL_DIR" || return 1
    return 0
  fi
  progress_echo "Yunzai $L_NOT_INSTALLED，$L_INSTALLING..."
  install_node24
  local urls=()
  if [ -n "$target_proxy" ]; then
    urls+=("${target_proxy}/https://github.com/TimeRainStarSky/Yunzai")
  fi
  urls+=("https://github.com/TimeRainStarSky/Yunzai")
  urls+=("https://gitee.com/TimeRainStarSky/Yunzai")
  urls+=("https://gitcode.com/TimeRainStarSky/Yunzai")
  # 克隆完整判定: .git 与仓库根文件 package.json 必须同在, 缺一即视为失败/残缺克隆
  # (中断/失败的 clone 可能只留下 .git, 不重新克隆会带着残缺仓库续装而报错)
  if [ ! -d "$INSTALL_DIR/.git" ] || [ ! -f "$INSTALL_DIR/package.json" ]; then
    local cloned=false rc
    for url in "${urls[@]}"; do
      rm -rf "$INSTALL_DIR"
      progress_echo "正在克隆 Yunzai: $url"
      echo "开始克隆 Yunzai: $url"
      # 强制显示 git 进度 (拷贝/接收对象), 并把 \r 进度刷新转成逐行输出
      git clone --progress --depth 1 "$url" "$INSTALL_DIR" 2>&1 | tr '\r' '\n'
      rc=${PIPESTATUS[0]}
      if [ "$rc" -eq 0 ] && [ -f "$INSTALL_DIR/package.json" ]; then
        cloned=true; progress_echo "克隆成功"; break
      fi
      echo "克隆失败 ($url), 尝试下一个源..."
    done
    if [ "$cloned" != true ]; then
      rm -rf "$INSTALL_DIR"
      echo "所有镜像克隆失败, 已停止后续安装"
      exit 1
    fi
  else
    progress_echo "检测到已完整克隆的 Yunzai, 继续未完成安装..."
  fi
  cd "$INSTALL_DIR" || exit 1
  install_pnpm
  if [ -d node_modules ]; then
    progress_echo "依赖已安装, 跳过"
  else
    progress_echo "安装依赖..."
    export PUPPETEER_SKIP_DOWNLOAD=true
    export CI=true
    if ! echo "y" | pnpm i; then
      rm -rf node_modules
      echo "依赖安装失败, 已停止后续安装"
      exit 1
    fi
  fi
  progress_echo "Yunzai 安装完成"
}
]==]

local function step_yunzai(reinstall)
  local body
  if reinstall then
    -- 在线重装只重新克隆 Yunzai 并同步依赖, 不再重复处理前面的字体/Chromium 等环境步骤
    body = [==[
maybe_prepare_reinstall yunzai
network_test
if ! install_yunzai; then echo "Yunzai 安装未完成, 已停止"; exit 1; fi
]==]
  else
    body = [==[
maybe_prepare_reinstall yunzai
if ! install_sudo_curl_git; then echo "基础命令安装失败, 已停止后续安装"; exit 1; fi
if dpkg-query -W -f='${Status}' fonts-wqy-zenhei 2>/dev/null | grep -q "install ok installed"; then
  progress_echo "中文字体 (fonts-wqy-zenhei) 已安装, 跳过"
else
  progress_echo "安装中文字体 (fonts-wqy-zenhei)..."
  if ! apt update; then echo "中文字体安装前软件源刷新失败, 已停止后续安装"; exit 1; fi
  if ! apt install -y fonts-wqy-zenhei; then echo "字体安装失败, 已停止后续安装"; exit 1; fi
  progress_echo "中文字体安装完成"
fi
if dpkg-query -W -f='${Status}' chromium 2>/dev/null | grep -q "install ok installed" \
    || command -v chromium >/dev/null 2>&1 || command -v chromium-browser >/dev/null 2>&1; then
  progress_echo "Chromium 已安装, 跳过"
else
  progress_echo "安装 Chromium..."
  if ! apt update; then echo "Chromium 安装前软件源刷新失败, 已停止后续安装"; exit 1; fi
  if ! apt install -y chromium; then echo "Chromium 安装失败, 已停止后续安装"; exit 1; fi
  progress_echo "Chromium 安装完成"
fi
network_test
if ! install_yunzai; then echo "Yunzai 安装未完成, 已停止"; exit 1; fi
]==]
  end
  host.spawn(env_pre(reinstall and "yunzai" or "") .. "\n" .. SH_HELPERS .. SH_NET .. SH_BASE .. SH_NODE24 .. SH_YUNZAI .. body,
    "Yunzai", "env_install_yunzai")
end

local function step_nodejs(reinstall)
  host.spawn(env_pre(reinstall and "nodejs" or "") .. "\n" .. SH_HELPERS .. SH_NET .. SH_BASE .. SH_NODE24 .. [==[
maybe_prepare_reinstall nodejs
install_sudo_curl_git
install_node24
install_pnpm
]==], "Node.js 24 + pnpm", "env_install_nodejs")
end

local function step_redis(reinstall)
  host.spawn(env_pre(reinstall and "redis" or "") .. "\n" .. SH_HELPERS .. SH_BASE .. SH_REDIS_SERVICE .. SH_REDIS .. [==[
maybe_prepare_reinstall redis
install_sudo_curl_git
install_redis
]==], "Redis", "env_install_redis")
end

-- 每个按钮下面就是它自己那一步的命令序列:
local function step_base(reinstall)
  host.spawn(env_pre(reinstall and "base" or "") .. "\n" .. SH_HELPERS .. SH_BASE .. [==[
maybe_prepare_reinstall base
install_sudo_curl_git
]==], "基础命令", "env_install_base")
end

local function step_uv(reinstall)
  host.spawn(env_pre(reinstall and "uv" or "") .. "\n" .. SH_HELPERS .. SH_NET .. SH_BASE .. SH_UV .. [==[
maybe_prepare_reinstall uv
install_sudo_curl_git
install_uv
]==], "uv", "env_install_uv")
end

-- 把手机存储路径换成容器内等价路径, 并做 shell 单引号转义
local function container_path(p)
  return (tostring(p):gsub("^/storage/emulated/0", "/sdcard"))
end
local function shquote(s)
  return "'" .. container_path(s):gsub("'", "'\\''") .. "'"
end

local function close_then(fn)
  host.close_dialog()
  host.delay(16, fn)
end

-- 所有离线安装文件选择器共用的「上次打开目录」记录
local last_pick_dir = nil

-- 通用文件浏览器: 进入目录后点选符合 match 条件的离线包/可执行文件
-- opts.match(name) 接收小写文件名; opts.allowDir=true 时支持直接选择当前目录
local function pick_file(title, opts, onPick)
  opts = opts or {}
  local match = opts.match or function() return true end
  local phone = tostring(host.storage_path()):gsub("/+$", "")
  local function show(dir)
    last_pick_dir = dir
    local entries = host.list_dir(dir) or {}
    local rows = {}
    local function nav(label, target)
      return button(label, function() close_then(function() show(target) end) end, { variant = "text" })
    end
    rows[#rows + 1] = column({
      text(dir, { size = 12, color = "primary", maxLines = 1, ellipsis = true }),
      row({
        nav("手机存储", phone),
        nav("Download", phone .. "/Download"),
      }, { gap = 2 }),
      divider(),
    }, { gap = 2 })

    local parent = dir:match("^(.*)/[^/]+$")
    if parent and parent ~= "" and parent ~= dir then
      rows[#rows + 1] = tile(".. 上一级", { icon = "arrow_upward", onTap = function()
        close_then(function() show(parent) end)
      end })
    end

    table.sort(entries, function(a, b)
      if a.isDir ~= b.isDir then return a.isDir end
      return tostring(a.name or "") < tostring(b.name or "")
    end)
    local found = 0
    for _, e in ipairs(entries) do
      local name = tostring(e.name or "")
      if name ~= "." and name ~= ".." then
        local p = e.path or (dir .. "/" .. name)
        if e.isDir then
          rows[#rows + 1] = tile(name, { icon = "folder", onTap = function()
            close_then(function() show(p) end)
          end })
        elseif match(name:lower()) then
          found = found + 1
          local icon = name:lower():match("%.zip$") and "folder_zip"
            or name:lower():match("%.deb$") and "inventory_2"
            or name:lower():match("%.tar") and "folder_zip"
            or name:lower():match("%.tgz$") and "folder_zip"
            or "insert_drive_file"
          rows[#rows + 1] = tile(name, {
            icon = icon,
            onTap = function() close_then(function() onPick(p, false) end) end,
          })
        end
      end
    end
    if found == 0 then
      rows[#rows + 1] = text(opts.empty or "当前目录没有匹配的文件", { size = 12, color = "onSurface" })
    end
    rows[#rows + 1] = tile("手动输入文件路径", { icon = "edit", onTap = function()
      close_then(function()
        host.input({ title = title, hint = opts.hint or "/sdcard/Download/xxx.tar.gz" }, function(p)
          if p and p ~= "" then
            local parent = tostring(p):match("^(.*)/[^/]+$")
            if parent and parent ~= "" then last_pick_dir = parent end
            onPick(p, false)
          end
        end)
      end)
    end })

    host.dialog({
      title = title,
      build = function() return box({ height = 300, child = scroll({ column(rows) }) }) end,
      actions = { { label = "取消", variant = "text" } },
    })
  end
  local start = phone
  if last_pick_dir and last_pick_dir ~= "" and
      (last_pick_dir == phone or host.exists(last_pick_dir)) then
    start = last_pick_dir
  end
  show(start)
end

local function pick_targz(title, onPick)
  pick_file(title, {
    match = function(name) return name:match("%.tar%.gz$") ~= nil or name:match("%.tgz$") ~= nil end,
    empty = "当前目录没有 .tar.gz 文件",
    hint = "/sdcard/Download/xxx.tar.gz",
  }, function(p) onPick(p) end)
end

-- LinuxQQ 在线安装: 从官方配置获取 ARM64 deb 并安装
local function step_qq_online(reinstall)
  host.spawn(env_pre(reinstall and "qq" or "") .. "\n" .. SH_HELPERS .. SH_NET .. SH_BASE .. SH_NAPCAT .. [==[
maybe_prepare_reinstall qq
install_sudo_curl_git
prepare_apt_downloads
apt --fix-broken install -y || true
if ! install_linuxqq; then echo "LinuxQQ 在线安装失败"; exit 1; fi
progress_echo "LinuxQQ $L_INSTALLED"
]==], "LinuxQQ 在线安装", "env_install_qq")
end

-- 通用离线安装执行: 把用户选中的本地路径通过环境变量传入容器内的离线安装函数
local function spawn_offline(reinstall, step_id, pkg, kind, blocks, body, title)
  local pre = env_pre(reinstall and step_id or "")
    .. "\nexport ASTRBOT_OFFLINE_PKG=" .. shquote(pkg)
    .. "\nexport ASTRBOT_OFFLINE_KIND=" .. (kind == "dir" and "dir" or "file") .. "\n"
  local cmd = pre .. "\n" .. SH_HELPERS .. SH_OFFLINE .. (blocks or "")
    .. "\necho \"离线包映射路径: $ASTRBOT_OFFLINE_PKG\"\n" .. body
  host.spawn(cmd, title, "env_install_" .. step_id)
  -- host.spawn 会自动聚焦真正的终端页 (按页面类型定位, 不依赖导航索引)
end

local ARCHIVE_MATCH = function(name)
  return name:match("%.tar%.gz$") ~= nil or name:match("%.tgz$") ~= nil or name:match("%.tar%.xz$") ~= nil
    or name:match("%.txz$") ~= nil or name:match("%.tar%.bz2$") ~= nil or name:match("%.zip$") ~= nil
end
local DEB_ARCHIVE_MATCH = function(name)
  return name:match("%.deb$") ~= nil or ARCHIVE_MATCH(name)
end

local OFFLINE_SPEC = {
  base = {
    label = "基础命令", desc = "选择含 sudo/git/curl 的 .deb 离线包(.tar.gz/.zip)",
    pick_title = "选择基础命令离线包 (.deb 压缩包)",
    opts = { match = DEB_ARCHIVE_MATCH, hint = "/sdcard/Download/base-offline.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "base", pkg, kind, nil, [==[
install_base_offline "$ASTRBOT_OFFLINE_PKG" "$ASTRBOT_OFFLINE_KIND" || { echo "基础命令离线安装失败"; exit 1; }
progress_echo "基础命令 $L_INSTALLED"
]==], "基础命令 离线安装")
    end,
  },
  uv = {
    label = "uv", desc = "选择 uv-aarch64-unknown-linux-gnu.tar.gz 或 uv 可执行文件",
    pick_title = "选择 uv 离线包 (uv-*.tar.gz 或 uv 可执行文件)",
    opts = { match = function(name) return ARCHIVE_MATCH(name) or name == "uv" or name:match("uv") ~= nil end,
      hint = "/sdcard/Download/uv-aarch64-unknown-linux-gnu.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "uv", pkg, kind, nil, [==[
maybe_prepare_reinstall uv
install_uv_offline "$ASTRBOT_OFFLINE_PKG" || { echo "uv 离线安装失败"; exit 1; }
]==], "uv 离线安装")
    end,
  },
  astrbot = {
    label = "AstrBot", desc = "选择 AstrBot 源码 .tar.gz/.zip (建议含 .venv)",
    pick_title = "选择 AstrBot 离线源码包 (.tar.gz/.zip)",
    opts = { match = ARCHIVE_MATCH, hint = "/sdcard/Download/AstrBot-offline.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "astrbot", pkg, kind, nil, [==[
maybe_prepare_reinstall astrbot
install_astrbot_offline "$ASTRBOT_OFFLINE_PKG" "$ASTRBOT_OFFLINE_KIND" || { echo "AstrBot 离线安装失败"; exit 1; }
]==], "AstrBot 离线安装")
    end,
  },
  qq = {
    label = "LinuxQQ 离线包", desc = "选择 LinuxQQ 离线包 (.tar.gz, 内含 arm64 .deb)",
    pick_title = "选择 LinuxQQ 离线包 (.tar.gz)",
    opts = { match = function(name) return name:match("%.tar%.gz$") ~= nil or name:match("%.tgz$") ~= nil end,
      empty = "当前目录没有 .tar.gz 文件", hint = "/sdcard/Download/LinuxQQ.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "qq", pkg, kind, SH_NET .. SH_BASE .. SH_NAPCAT .. SH_NAPCAT_OFFLINE, [==[
maybe_prepare_reinstall qq
install_sudo_curl_git
prepare_apt_downloads
apt --fix-broken install -y || true
if ! install_linuxqq_from_targz "$ASTRBOT_OFFLINE_PKG"; then echo "LinuxQQ 离线安装失败"; exit 1; fi
progress_echo "LinuxQQ $L_INSTALLED"
]==], "LinuxQQ 离线安装")
    end,
  },
  napcat = {
    label = "NapCat 离线包", desc = "选择 NapCat 离线包 (.tar.gz, 内含 napcat.mjs)",
    pick_title = "选择 NapCat 离线包 (.tar.gz)",
    opts = { match = function(name) return name:match("%.tar%.gz$") ~= nil or name:match("%.tgz$") ~= nil end,
      empty = "当前目录没有 .tar.gz 文件", hint = "/sdcard/Download/NapCat.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "napcat", pkg, kind, SH_NET .. SH_BASE .. SH_NAPCAT .. SH_NAPCAT_OFFLINE, [==[
maybe_prepare_reinstall napcat
install_sudo_curl_git
prepare_apt_downloads
apt --fix-broken install -y || true
if ! linuxqq_ready; then echo "未检测到 LinuxQQ，请先在环境管理里安装 LinuxQQ"; exit 1; fi
if ! install_napcat_deps; then echo "NapCat 运行依赖安装失败"; exit 1; fi
if ! install_napcat_from_targz "$ASTRBOT_OFFLINE_PKG"; then echo "NapCat 离线安装失败"; exit 1; fi
pkill -f 'qq --no-sandbox' 2>/dev/null || true
pkill -f 'NapCat' 2>/dev/null || true
pkill -f 'napcat' 2>/dev/null || true
configure_napcat_config_extra
configure_napcat_token_ttl
ensure_napcat_shortcut
if ! check_napcat_ready; then echo "NapCat 安装不完整，请查看上方日志"; exit 1; fi
progress_echo "Napcat $L_INSTALLED"
]==], "NapCat 离线安装")
    end,
  },
  nodejs = {
    label = "Node.js", desc = "选择 node-v24-linux-arm64.tar.xz(.tar.gz/.zip, 可附带 pnpm)",
    pick_title = "选择 Node.js 离线包 (node-v24-linux-arm64.tar.xz)",
    opts = { match = ARCHIVE_MATCH, hint = "/sdcard/Download/node-v24.13.0-linux-arm64.tar.xz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "nodejs", pkg, kind, nil, [==[
maybe_prepare_reinstall nodejs
install_node24_offline "$ASTRBOT_OFFLINE_PKG" "$ASTRBOT_OFFLINE_KIND" || { echo "Node.js 离线安装未完成"; exit 1; }
]==], "Node.js 离线安装")
    end,
  },
  redis = {
    label = "Redis", desc = "选择 Redis 及依赖 .deb 离线包(.tar.gz/.zip)",
    pick_title = "选择 Redis 离线包 (.deb 压缩包)",
    opts = { match = DEB_ARCHIVE_MATCH, hint = "/sdcard/Download/redis-offline.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "redis", pkg, kind, SH_REDIS_SERVICE, [==[
maybe_prepare_reinstall redis
install_redis_offline "$ASTRBOT_OFFLINE_PKG" "$ASTRBOT_OFFLINE_KIND" || { echo "Redis 离线安装失败"; exit 1; }
]==], "Redis 离线安装")
    end,
  },
  yunzai = {
    label = "TRss-Yunzai", desc = "选择 Yunzai 源码/完整包 .tar.gz/.zip (建议含 node_modules)",
    pick_title = "选择 Yunzai 离线包 (.tar.gz/.zip)",
    opts = { match = ARCHIVE_MATCH, hint = "/sdcard/Download/Yunzai-offline.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "yunzai", pkg, kind, nil, [==[
maybe_prepare_reinstall yunzai
install_yunzai_offline "$ASTRBOT_OFFLINE_PKG" "$ASTRBOT_OFFLINE_KIND" || { echo "Yunzai 离线安装失败"; exit 1; }
]==], "Yunzai 离线安装")
    end,
  },
  gsuid = {
    label = "gsuid_core", desc = "选择 gsuid_core 源码/完整包 .tar.gz/.zip (建议含 .venv)",
    pick_title = "选择 gsuid_core 离线包 (.tar.gz/.zip)",
    opts = { match = ARCHIVE_MATCH, hint = "/sdcard/Download/gsuid_core-offline.tar.gz" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "gsuid", pkg, kind, nil, [==[
maybe_prepare_reinstall gsuid
install_gsuid_offline "$ASTRBOT_OFFLINE_PKG" "$ASTRBOT_OFFLINE_KIND" || { echo "gsuid_core 离线安装失败"; exit 1; }
]==], "gsuid_core 离线安装")
    end,
  },
  tunnel = {
    label = "网络穿透", desc = "选择 cloudflared-linux-arm64 可执行文件或含它的压缩包",
    pick_title = "选择 cloudflared 离线文件",
    opts = { match = function(name)
      return ARCHIVE_MATCH(name) or name:match("cloudflared") ~= nil
    end, hint = "/sdcard/Download/cloudflared-linux-arm64" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "tunnel", pkg, kind, SH_TUNNEL, [==[
maybe_prepare_reinstall tunnel
install_cloudflared_offline "$ASTRBOT_OFFLINE_PKG" || { echo "网络穿透离线安装失败"; exit 1; }
]==], "网络穿透 离线安装")
    end,
  },
  opencode = {
    label = "OpenCode", desc = "选择 opencode 可执行文件或含它的压缩包",
    pick_title = "选择 opencode 离线文件",
    opts = { match = function(name)
      return ARCHIVE_MATCH(name) or name:match("opencode") ~= nil
    end, hint = "/sdcard/Download/opencode-linux-arm64" },
    run = function(reinstall, pkg, kind)
      spawn_offline(reinstall, "opencode", pkg, kind, nil, [==[
maybe_prepare_reinstall opencode
install_opencode_offline "$ASTRBOT_OFFLINE_PKG" || { echo "opencode 离线安装失败"; exit 1; }
]==], "opencode 离线安装")
    end,
  },
}

local function run_offline_step(id, reinstall)
  local spec = OFFLINE_SPEC[id]
  if not spec then host.toast("该步骤暂不支持离线安装"); return end
  pick_file(spec.pick_title, spec.opts, function(p, isDir)
    host.confirm("已选择 " .. spec.label .. " 离线包:\n\n" .. p
      .. "\n\n请确认是否为正确的离线包，确认后开始安装?", function(yes)
      if not yes then host.delay(16, function() run_offline_step(id, reinstall) end) return end
      -- 延迟一帧再启动: 避开确认弹窗回调/页面重建, host.spawn 会自动切到终端页
      host.delay(16, function() spec.run(reinstall, p, isDir and "dir" or "file") end)
    end, { title = "确认离线安装 " .. spec.label, ok_text = "确认安装", cancel_text = "重新选择" })
  end)
end

local function step_astrbot(reinstall)
  local pre = env_pre(reinstall and "astrbot" or "")
  host.spawn(pre .. "\nCUSTOM_GIT_CLONE=\"\"\n"
    .. SH_HELPERS .. SH_NET .. SH_BASE .. SH_UV .. SH_ASTRBOT .. [==[
maybe_prepare_reinstall astrbot
install_sudo_curl_git
install_uv
install_astrbot
]==], "AstrBot", "env_install_astrbot")
end

local function step_gsuid(reinstall)
  host.spawn(env_pre(reinstall and "gsuid" or "") .. "\n" .. SH_HELPERS .. SH_NET .. SH_BASE .. SH_UV .. SH_GSUID .. [==[
maybe_prepare_reinstall gsuid
install_sudo_curl_git
install_uv
install_gsuid
]==], "gsuid_core", "env_install_gsuid")
end

local function step_tunnel(reinstall)
  host.spawn(env_pre(reinstall and "tunnel" or "") .. "\n" .. SH_HELPERS .. SH_NET .. SH_BASE ..
    SH_TUNNEL .. [==[
maybe_prepare_reinstall tunnel
install_sudo_curl_git
install_cloudflared
]==], "网络穿透", "env_install_tunnel")
end

local STEP_RUN = {
  base = step_base,
  uv = step_uv,
  qq = step_qq_online,
  astrbot = step_astrbot,
  redis = step_redis,
  yunzai = step_yunzai,
  nodejs = step_nodejs,
  opencode = function(reinstall) agent.install(reinstall) end,
  gsuid = step_gsuid,
  tunnel = step_tunnel,
}

-- ============================================================
-- AstrBot 启停: 纯 Lua, 通过通用原语 host.spawn/host.stop, 运行态读 ctx.running
-- 一操作一终端标签页, 手动模式, 无进度/webview 监听
-- ============================================================
local function astrbot_start_command()
  refresh_global_net_shims()
  return table.concat({
    "export TMPDIR='" .. host.tmp_path() .. "'",
    "export ASTRBOT_DASHBOARD_PORT='" .. tostring(ports.get("dashboard")) .. "'",
    "if [ ! -x /root/.local/bin/uv ] || [ ! -d /root/AstrBot ] || [ ! -f /root/AstrBot/pyproject.toml ] || [ ! -f /root/AstrBot/main.py ] || [ ! -d /root/AstrBot/.venv ]; then echo 'AstrBot 环境未安装完整，请到主页环境管理安装。'; exit 1; fi",
    "cd /root/AstrBot",
    "echo 'AstrBot 启动中'",
    "/root/.local/bin/uv run --no-sync main.py",
  }, "; ")
end

function astrbot_toggle(running)
  if running then
    proc_set_want("astrbot", false)
    host.stop("astrbot")
  else
    proc_set_want("astrbot", true)
    host.spawn(astrbot_start_command(), "AstrBot", "astrbot")
  end
end

-- ============================================================
-- Yunzai 启停
-- ============================================================
-- 清理残留的云崽进程(关闭终端/停止后 node 可能被 proot 遗留并占用服务端口)
function yunzai_kill_processes_cmd()
  return "for p in /proc/[0-9]*; do c=$(cat $p/comm 2>/dev/null); case \"$c\" in TRSS*) kill -9 ${p#/proc/} 2>/dev/null;; esac; done; true"
end

-- Redis 独立守护进程: 仅在启动云崽时确保其已运行; 之后关闭/重启云崽终端不会停掉 Redis
local function redis_start_command()
  return table.concat({
    "export TMPDIR='" .. host.tmp_path() .. "'",
    "if ! command -v redis-server >/dev/null 2>&1 || ! command -v redis-cli >/dev/null 2>&1; then echo 'Redis 未安装'; exit 1; fi",
    "if [ \"$(timeout 2 redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null)\" = \"PONG\" ]; then exit 0; fi",
    "for p in /proc/[0-9]*; do c=$(cat $p/comm 2>/dev/null); [ \"$c\" = redis-server ] && kill -9 ${p#/proc/} 2>/dev/null; done; true",
    "mkdir -p /var/lib/redis /var/log/redis /run/redis 2>/dev/null || true",
    "if [ -f /etc/redis/redis.conf ]; then redis-server /etc/redis/redis.conf --daemonize yes --supervised no >/dev/null 2>&1 || true; fi",
    "for i in 1 2 3 4 5 6 7 8 9 10; do if [ \"$(timeout 1 redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null)\" = \"PONG\" ]; then exit 0; fi; sleep 0.2; done",
    "if [ \"$(timeout 1 redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null)\" != \"PONG\" ]; then redis-server --daemonize yes --bind 127.0.0.1 --port 6379 --dir /var/lib/redis --logfile /var/log/redis/redis-server.log >/dev/null 2>&1 || true; fi",
    "for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do if [ \"$(timeout 1 redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null)\" = \"PONG\" ]; then exit 0; fi; sleep 0.2; done",
    "exit 1",
  }, "; ")
end

-- proot 下 getifaddrs/uv_interface_addresses 被限制 (errno 13)，
-- 内嵌 net-shim: 优先使用 Lua 侧 UDP connect 探测到的 IP，修补 os.networkInterfaces，
-- 每次启动 Yunzai 时以 base64 写入 /tmp/net-shim.cjs（单行命令，避免 heredoc 被截断）。
local NET_SHIM_CJS = [==[
const os = require('os');
const { execFileSync } = require('child_process');
const original = os.networkInterfaces;
let cachedIP = null;
function detectLocalIP() {
  if (cachedIP !== null) return cachedIP;
  const envIP = process.env.NET_SHIM_IP;
  if (envIP && envIP !== '127.0.0.1' && /^\d{1,3}(\.\d{1,3}){3}$/.test(envIP)) { cachedIP = envIP; return cachedIP; }
  try {
    const code = "const d=require('dgram');const s=d.createSocket('udp4');s.connect(53,'8.8.8.8',()=>{const a=s.address().address;console.log(a);try{s.close()}catch(e){};process.exit(0)});s.on('error',()=>process.exit(1));setTimeout(()=>process.exit(1),500)";
    const out = execFileSync(process.execPath, ['-e', code], {
      encoding: 'utf8', timeout: 1500,
      env: Object.assign({}, process.env, { NODE_OPTIONS: '' }),
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
    if (/^\d{1,3}(\.\d{1,3}){3}$/.test(out)) cachedIP = out;
  } catch (e) {}
  if (!cachedIP) cachedIP = '127.0.0.1';
  return cachedIP;
}
os.networkInterfaces = function () {
  try {
    const ifaces = original.call(os);
    if (ifaces && Object.keys(ifaces).length > 0) return ifaces;
  } catch (e) {}
  const ip = detectLocalIP();
  return {
    lo: [{ address: '127.0.0.1', netmask: '255.0.0.0', family: 'IPv4', mac: '00:00:00:00:00:00', internal: true, cidr: '127.0.0.1/8' }],
    eth0: [{
      address: ip,
      netmask: ip === '127.0.0.1' ? '255.0.0.0' : '255.255.255.0',
      family: 'IPv4',
      mac: '02:00:00:00:00:01',
      internal: false,
      cidr: ip + (ip === '127.0.0.1' ? '/8' : '/24'),
    }],
  };
};
]==]

-- 全局自动注入: 后期新增服务只要通过 bash -lc 启动，就自动获得 LAN_IP/NET_SHIM_IP
-- 以及 Node/Python shim (无需改其启动命令)。main.lua 每次加载/重载都会刷新这些文件。
local PROFILE_SH = [==[
# Sandbox: 全局注入本机局域网 IP 与 Node/Python shim (由 main.lua 自动维护)
if [ -r /tmp/lan_ip.txt ]; then
  _sbx_ip=$(cat /tmp/lan_ip.txt 2>/dev/null)
  if [ -n "$_sbx_ip" ]; then
    export LAN_IP="$_sbx_ip"
    export NET_SHIM_IP="$_sbx_ip"
  fi
  unset _sbx_ip
fi
if [ -r /tmp/net-shim.cjs ]; then
  case ":$NODE_OPTIONS:" in
    *"--require /tmp/net-shim.cjs"*) ;;
    *) export NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--require /tmp/net-shim.cjs" ;;
  esac
fi
if [ -r /tmp/sitecustomize.py ]; then
  case ":$PYTHONPATH:" in
    *":/tmp:"*|*":/tmp") ;;
    *) export PYTHONPATH="/tmp${PYTHONPATH:+:$PYTHONPATH}" ;;
  esac
fi
]==]

-- 静默写入全局注入文件 (host.write_file 不产生终端输出，不随脚本目录导出)
function refresh_global_net_shims()
  local ok, err = pcall(function()
    local ub = host.ubuntu_path()
    local ip = detect_lan_ip()
    host.write_file(ub .. "/tmp/lan_ip.txt", ip)
    host.write_file(ub .. "/tmp/net-shim.cjs", NET_SHIM_CJS)
    host.write_file(ub .. "/tmp/sitecustomize.py", PY_SHIM_PY)
    host.write_file(ub .. "/etc/profile.d/99-sandbox-net.sh", PROFILE_SH)
  end)
  if not ok then host.warn("refresh_global_net_shims: " .. tostring(err)) end
end

refresh_global_net_shims()

local function yunzai_start_command()
  refresh_global_net_shims()
  return table.concat({
    "export TMPDIR='" .. host.tmp_path() .. "'",
    "if [ ! -d /root/Yunzai ]; then echo 'Yunzai 未安装，请到主页环境管理安装。'; exit 1; fi",
    "if [ ! -d /root/Yunzai/node_modules ]; then echo 'Yunzai 依赖未安装，请到主页环境管理安装。'; exit 1; fi",
    "cd /root/Yunzai",
    "echo 'Yunzai 启动中'",
    yunzai_kill_processes_cmd(),
    "if command -v redis-cli >/dev/null 2>&1; then for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do if [ \"$(timeout 1 redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null)\" = \"PONG\" ]; then break; fi; sleep 0.2; done; fi",
    "node .",
  }, "; ")
end

-- 云崽停止后延迟 60 秒关闭 Redis; 期间重新启动云崽则取消本次关闭
yunzai_redis_shutdown_token = yunzai_redis_shutdown_token or 0

function yunzai_cancel_redis_shutdown()
  yunzai_redis_shutdown_token = (yunzai_redis_shutdown_token or 0) + 1
end

function yunzai_schedule_redis_shutdown()
  yunzai_redis_shutdown_token = (yunzai_redis_shutdown_token or 0) + 1
  local token = yunzai_redis_shutdown_token
  host.delay(60000, function()
    if yunzai_redis_shutdown_token ~= token then return end
    if host.is_running and host.is_running("yunzai") then return end
    local cmd = "if command -v redis-cli >/dev/null 2>&1; then timeout 2 redis-cli -h 127.0.0.1 -p 6379 shutdown nosave >/dev/null 2>&1 || true; fi; for p in /proc/[0-9]*; do c=$(cat $p/comm 2>/dev/null); [ \"$c\" = redis-server ] && kill -9 ${p#/proc/} 2>/dev/null; done; true; " .. yunzai_kill_processes_cmd()
    if host.container then
      host.container(cmd, function() end)
    elseif host.exec then
      host.exec(cmd, function() end)
    end
  end)
end

-- Redis 通过独立 host.container 启动, 不放在云崽终端任务里, 避免关闭终端后残留卡死/阻塞下次启动
function yunzai_start_service(background, title)
  local cb = function() yunzai_schedule_redis_shutdown() end
  -- 先立即拉起云崽终端(界面立刻响应), Redis 并行在后台静默启动并由云崽命令等待就绪
  if background then
    proc_spawn(yunzai_start_command(), title or "TRss-Yunzai", "yunzai", cb)
  else
    host.spawn(yunzai_start_command(), title or "Yunzai", "yunzai", cb)
  end
  if host.container then
    host.container(redis_start_command(), function() end)
  end
end

function yunzai_toggle(running)
  if running then
    proc_set_want("yunzai", false)
    host.stop("yunzai")
    yunzai_schedule_redis_shutdown()
  else
    proc_set_want("yunzai", true)
    yunzai_cancel_redis_shutdown()
    yunzai_start_service(false, "Yunzai")
  end
end

-- ============================================================
-- GenshinUID (gsuid_core) 启停
-- ============================================================
local function gsuid_start_command()
  refresh_global_net_shims()
  return table.concat({
    "export TMPDIR='" .. host.tmp_path() .. "'",
    "if [ ! -d /root/gsuid_core ]; then echo 'gsuid_core 未安装，请到主页环境管理安装。'; exit 1; fi",
    "if [ ! -d /root/gsuid_core/.venv ]; then echo 'gsuid_core 依赖未安装，请到主页环境管理安装。'; exit 1; fi",
    "cd /root/gsuid_core",
    "echo 'gsuid_core 启动中'",
    "/root/.local/bin/uv run core",
  }, "; ")
end

function gsuid_toggle(running)
  if running then
    proc_set_want("gsuid", false)
    host.stop("gsuid")
  else
    proc_set_want("gsuid", true)
    host.spawn(gsuid_start_command(), "gsuid_core", "gsuid")
  end
end

-- ============================================================
-- 网络穿透 (通用): cloudflared 快速隧道把本机端口映射为公网 https 地址。
-- 每条隧道用 key 区分 (gsuid=gsuid_core 8765 / astrbot=WebUI 端口), 地址生成后
-- 自动写入 $TMPDIR/tunnel_<key>.txt, 主页「穿透地址」按钮读取并展示/复制。
-- pkill 按端口精确匹配, 多条隧道可同时在线互不影响。
-- ============================================================
local function tunnel_url_path(key) return host.tmp_path() .. "/tunnel_" .. key .. ".txt" end

local TUNNEL_PIPE_TPL = [==[/usr/local/bin/cloudflared tunnel --no-autoupdate --url http://127.0.0.1:@PORT@ 2>&1 | while IFS= read -r line; do
  printf '%s\n' "$line"
  u=$(printf '%s' "$line" | grep -o 'https://[a-zA-Z0-9-]*\.trycloudflare\.com' | head -n 1)
  if [ -n "$u" ]; then printf '%s' "$u" > "$TMPDIR/tunnel_@KEY@.txt"; fi
done]==]

local function tunnel_start_command(key, port, label)
  local port = tostring(port)
  return table.concat({
    "export TMPDIR='" .. host.tmp_path() .. "'",
    "if [ ! -x /usr/local/bin/cloudflared ]; then echo '未安装网络穿透组件，请到主页环境管理安装「网络穿透」。'; exit 1; fi",
    "pkill -f 'cloudflared tunnel.*127.0.0.1:" .. port .. "' 2>/dev/null || true",
    'rm -f "$TMPDIR/tunnel_' .. key .. '.txt"',
    "echo '" .. label .. "一键穿透启动中: 本机 " .. port .. " → 公网地址 (生成后自动保存, 回卡片点地址按钮查看)'",
    (TUNNEL_PIPE_TPL:gsub("@PORT@", port):gsub("@KEY@", key)),
  }, "; ")
end

function gsuid_tunnel_toggle(tunnel_running)
  if tunnel_running then
    proc_set_want("gsuid_tunnel", false)
    host.stop("gsuid_tunnel")
    host.toast("已停止 gsuid_core 穿透")
  else
    -- 只开穿透, 不自动拉起 gsuid_core 核心 (未运行时地址生成也照常, 服务起来即通)
    proc_set_want("gsuid_tunnel", true)
    host.spawn(tunnel_start_command("gsuid", 8765, "gsuid_core"), "gsuid_core 穿透", "gsuid_tunnel")
  end
end

function astrbot_tunnel_toggle(running)
  if running then
    proc_set_want("astrbot_tunnel", false)
    host.stop("astrbot_tunnel")
    host.toast("已停止 AstrBot 穿透")
  else
    proc_set_want("astrbot_tunnel", true)
    host.spawn(tunnel_start_command("astrbot", ports.get("dashboard"), "AstrBot"),
      "AstrBot 穿透", "astrbot_tunnel")
  end
end

local function show_tunnel_url(key, title, note, lead, suffix)
  local p = tunnel_url_path(key)
  if not host.exists(p) then
    host.toast("暂无外网地址，请先「一键穿透」并等待地址生成")
    return
  end
  local url = ((host.read_file(p) or ""):match("^%s*(.-)%s*$")) .. (suffix or "")
  if url == "" then
    host.toast("外网地址尚未生成，请稍后再试 (启动约需几秒)")
    return
  end
  host.dialog({
    title = title,
    build = function()
      return column({
        text(lead or "公网 https 地址:", { size = 12, color = "onSurface" }),
        markdown(url),
        text(note or "停止穿透后地址失效", { size = 12, color = "onSurface" }),
      }, { gap = 8 })
    end,
    actions = {
      { label = "关闭", variant = "text" },
      { label = "打开", variant = "tonal", onTap = function() host.open_url(url) end },
      { label = "复制", variant = "filled", onTap = function()
        host.clipboard.copy(url); host.toast("已复制到剪贴板")
      end },
    },
  })
end

-- ============================================================
-- NapCat: 实例管理 / 启停 / BOT 绑定 —— 全部纯 Lua
-- 所有产生的数据统一放 /root/napcat_data: accounts.json(账号/token/快速登录),
-- launchers/(启动脚本), instances/<id>_napcat|home(配置/日志/QQ 登录数据)。
-- 旧位置 (host.get("napcat_instances")、/root/napcat_instances、/root/launcher_*.sh)
-- 在加载时自动迁移一次。启停走 host.spawn/host.stop (key = "napcat:<id>")。
-- Dart 侧不含任何 NapCat 逻辑。
-- ============================================================
local NC = {}
local WEBUI_FIRST, WEBUI_LAST = 6099, 6149
local DISPLAY_FIRST = 22
local ONEBOT_FIRST, ONEBOT_LAST = 6199, 6249
local WS_NAME = "WsClient"
-- 每个 NapCat 实例使用独立随机 token (创建时生成并持久化到实例), NapCat 反向 ws 与
-- AstrBot 适配器共用同一个, 保证一一对应、互不串号。
local function gen_token() return host.random_bytes(16, "hex") end
local function nc_token(ins)
  if not ins.wsToken or ins.wsToken == "" then
    ins.wsToken = gen_token()
    local list = NC.load(); local _, cur = NC.find(list, ins.id)
    if cur and cur ~= ins then cur.wsToken = ins.wsToken; NC.save(list) end
  end
  return ins.wsToken
end

local function nc_root() return host.ubuntu_path() .. "/root" end
local function nc_data_root() return nc_root() .. "/napcat_data" end
local function nc_instances_dir() return nc_data_root() .. "/instances" end
local function nc_launchers_dir() return nc_data_root() .. "/launchers" end
local function nc_workdir(id) return nc_instances_dir() .. "/" .. id .. "_napcat" end
local function nc_homedir(id) return nc_instances_dir() .. "/" .. id .. "_home" end
local function nc_configdir(id) return nc_workdir(id) .. "/config" end
local function nc_launcher_path(id) return nc_launchers_dir() .. "/launcher_" .. id .. ".sh" end
local NC_ACCOUNTS = nc_data_root() .. "/accounts.json"

-- 旧数据一次性迁移到统一目录 (保留旧文件作为备份, 不自动删除)
local function nc_migrate_data()
  host.exec(table.concat({
    "mkdir -p /root/napcat_data/instances /root/napcat_data/launchers",
    "if [ ! -e /root/napcat_data/.migrated ]; then",
    "  [ -d /root/napcat_instances ] && cp -a /root/napcat_instances/. /root/napcat_data/instances/ 2>/dev/null || true;",
    "  for f in /root/launcher_*.sh; do [ -e \"$f\" ] || continue; cp -n \"$f\" /root/napcat_data/launchers/ 2>/dev/null || true; done;",
    "  touch /root/napcat_data/.migrated;",
    "fi",
  }, "\n"))
end
nc_migrate_data()

local function napcat_x_display()
  local d, o, n = ports.get("dashboard"), ports.get("onebot"), ports.get("napcat")
  if d == 6185 and o == 6199 and n == 6099 then return 1 end
  return 10 + d % 80
end

function NC.load()
  local raw = host.read_file(NC_ACCOUNTS)
  if not raw or raw == "" then
    local old = host.get("napcat_instances")
    if type(old) == "string" and old ~= "" then
      local ok, v = pcall(json.decode, old)
      if ok and type(v) == "table" then
        NC.save(v)
        raw = host.read_file(NC_ACCOUNTS)
      end
    end
  end
  if type(raw) == "string" and raw ~= "" then
    local ok, v = pcall(json.decode, raw)
    if ok and type(v) == "table" then return v end
  end
  return {}
end

function NC.save(list)
  host.mkdirs(nc_data_root())
  host.write_file(NC_ACCOUNTS, json.encode(list))
end

function NC.find(list, id)
  for i, v in ipairs(list) do if v.id == id then return i, v end end
end

-- 从 rootfs 里探测该实例已登录的 QQ。
-- NapCat 登录后 (扫码或手动密码) 都会在 config 目录生成 per-account 配置:
--   napcat_<qq>.json   (登录后必然生成, 最可靠)
--   onebot11_<qq>.json (仅当该账号存在 OneBot 配置时才生成, 可能缺失)
-- 因此优先按 napcat_<qq>.json 探测, 再回退到 onebot11_<qq>.json。
function NC.detect_qq(id)
  local ok, entries = pcall(host.list_dir, nc_configdir(id))
  if not ok or type(entries) ~= "table" then return nil end
  local onebot
  for _, e in ipairs(entries) do
    local name = tostring(e.name or "")
    local qq = name:match("^napcat_(%d+)%.json$")
    if qq then return qq end
    local qq2 = name:match("^onebot11_(%d+)%.json$")
    if qq2 and not onebot then onebot = qq2 end
  end
  return onebot
end

-- ---------- onebot 配置 ----------
local function ws_url(port) return "ws://localhost:" .. port .. "/ws" end
local function ws_port_of(url) return tonumber((tostring(url or "")):match("^wss?://[^/:]+:(%d+)")) end

local function build_onebot_config(port, token)
  return {
    network = {
      httpServers = {}, httpClients = {}, websocketServers = {},
      websocketClients = {
        { name = WS_NAME, enable = true, url = ws_url(port), messagePostFormat = "array",
          reportSelfMessage = false, reconnectInterval = 5000, token = token,
          debug = false, heartInterval = 30000 },
      },
    },
    musicSignUrl = "", enableLocalFile2Url = false, parseMultMsg = false,
  }
end

-- 确保该实例的 onebot 反向 ws 客户端配置正确 (模板 + 已登录账号文件都写)。
-- 每个实例固定一个 ws client (WS_NAME), 指向本实例 oneBotPort, 用本实例随机 token。
function NC.ensure_ws(ins)
  local id = ins.id
  local port = ins.oneBotPort or ONEBOT_FIRST
  local token = nc_token(ins)
  host.mkdirs(nc_configdir(id))
  local client = {
    name = WS_NAME, enable = true, url = ws_url(port), messagePostFormat = "array",
    reportSelfMessage = false, reconnectInterval = 5000, token = token,
    debug = false, heartInterval = 30000,
  }
  local files = { nc_configdir(id) .. "/onebot11.json" }
  local qq = NC.detect_qq(id)
  if qq then files[#files + 1] = nc_configdir(id) .. "/onebot11_" .. qq .. ".json" end
  for _, p in ipairs(files) do
    local cfg
    local t = host.read_file(p)
    if t then local ok, v = pcall(json.decode, t); if ok and type(v) == "table" then cfg = v end end
    if not cfg then cfg = build_onebot_config(port, token) end
    cfg.network = type(cfg.network) == "table" and cfg.network or {}
    cfg.network.httpServers      = cfg.network.httpServers or {}
    cfg.network.httpClients      = cfg.network.httpClients or {}
    cfg.network.websocketServers = cfg.network.websocketServers or {}
    local replaced = false
    for i, cl in ipairs(cfg.network.websocketClients) do
      if cl.name == WS_NAME then
        if not cl.enable then
          replaced = true
        else
          cfg.network.websocketClients[i] = client
          replaced = true
        end
        break
      end
    end
    if not replaced then
      table.insert(cfg.network.websocketClients, client)
    end
    host.write_file(p, json.encode(cfg))
  end
end

-- 初始化模板 (不存在才写); 已存在则交给 ensure_ws 修正
function NC.ensure_onebot(ins)
  NC.ensure_ws(ins)
end

-- ---------- WS 客户端预设 (附加反向 ws) ----------
local WS_PRESETS = {
  astrbot = { name = "AstrBot", url = "ws://localhost:6199/ws", label = "AstrBot(反向ws)" },
  yunzai  = { name = "TRss-Yunzai", url = "ws://localhost:2536/OneBotv11", label = "TRss-Yunzai(反向ws)" },
}

function NC.add_ws_client(ins, key)
  local preset = WS_PRESETS[key]
  if not preset then return end
  local id = ins.id
  local entryName = (key == "astrbot") and WS_NAME or preset.name
  host.mkdirs(nc_configdir(id))
  local files = { nc_configdir(id) .. "/onebot11.json" }
  local qq = NC.detect_qq(id)
  if qq then files[#files + 1] = nc_configdir(id) .. "/onebot11_" .. qq .. ".json" end
  for _, p in ipairs(files) do
    local cfg
    local t = host.read_file(p)
    if t then local ok, v = pcall(json.decode, t); if ok and type(v) == "table" then cfg = v end end
    if not cfg then cfg = build_onebot_config(ins.oneBotPort or ONEBOT_FIRST, ins.wsToken or "") end
    cfg.network = type(cfg.network) == "table" and cfg.network or {}
    cfg.network.websocketClients = cfg.network.websocketClients or {}
    local found = false
    for _, cl in ipairs(cfg.network.websocketClients) do
      if cl.name == entryName then
        cl.enable = true; cl.url = preset.url; found = true; break
      end
    end
    if not found then
      table.insert(cfg.network.websocketClients, {
        name = entryName, enable = true, url = preset.url, messagePostFormat = "array",
        reportSelfMessage = false, reconnectInterval = 5000, token = "",
        debug = false, heartInterval = 30000,
      })
    end
    host.write_file(p, json.encode(cfg))
  end
  return true
end

function NC.has_ws_client(ins, key)
  local preset = WS_PRESETS[key]
  if not preset then return false end
  local entryName = (key == "astrbot") and WS_NAME or preset.name
  local p = nc_configdir(ins.id) .. "/onebot11.json"
  local t = host.read_file(p)
  if not t then return false end
  local ok, cfg = pcall(json.decode, t)
  if not ok or type(cfg) ~= "table" then return false end
  local clients = cfg.network and cfg.network.websocketClients
  if not clients then return false end
  for _, cl in ipairs(clients) do
    if cl.name == entryName and cl.enable ~= false then return true end
  end
  return false
end

function NC.remove_ws_client(ins, key)
  local preset = WS_PRESETS[key]
  if not preset then return end
  local entryName = (key == "astrbot") and WS_NAME or preset.name
  local id = ins.id
  local files = { nc_configdir(id) .. "/onebot11.json" }
  local qq = NC.detect_qq(id)
  if qq then files[#files + 1] = nc_configdir(id) .. "/onebot11_" .. qq .. ".json" end
  for _, p in ipairs(files) do
    local t = host.read_file(p)
    if not t then goto continue end
    local ok, cfg = pcall(json.decode, t)
    if not ok or type(cfg) ~= "table" then goto continue end
    local clients = cfg.network and cfg.network.websocketClients
    if not clients then goto continue end
    for _, cl in ipairs(clients) do
      if cl.name == entryName then cl.enable = false end
    end
    host.write_file(p, json.encode(cfg))
    ::continue::
  end
  return true
end

-- ---------- AstrBot cmd_config (aiocqhttp 适配器) ----------
-- 绑定模型 (多实例, 全自动): 每个 NapCat 账号在 AstrBot 里独占一条 aiocqhttp 适配器,
--   ws_reverse_port = 本账号 oneBotPort, ws_reverse_token = 固定 token。
--   创建账号 → 自动写入; 退出/删除账号 → 自动移除。不再替换预置 cmd_config.json。
local function astrbot_config_path()
  return host.ubuntu_path() .. "/root/AstrBot/data/cmd_config.json"
end

local function read_astrbot_config()
  local t = host.read_file(astrbot_config_path())
  if not t then return nil end
  local ok, v = pcall(json.decode, t)
  if ok and type(v) == "table" then return v end
  return nil
end

local function write_astrbot_config(cfg)
  host.write_file(astrbot_config_path(), json.encode(cfg))
end

function NC.list_adapters()
  local cfg = read_astrbot_config()
  local res = {}
  if not cfg or type(cfg.platform) ~= "table" then return res end
  for _, item in ipairs(cfg.platform) do
    if type(item) == "table" and item.type == "aiocqhttp" then
      res[#res + 1] = {
        id = tostring(item.id or ""), enabled = item.enable ~= false,
        port = tonumber(item.ws_reverse_port) or -1,
        token = tostring(item.ws_reverse_token or ""),
      }
    end
  end
  return res
end

local function unique_adapter_id(base, cfg)
  base = (base and base:gsub("^%s+", ""):gsub("%s+$", "") ~= "") and base or "NapCat"
  local used = {}
  if type(cfg.platform) == "table" then
    for _, it in ipairs(cfg.platform) do if type(it) == "table" and it.id then used[tostring(it.id)] = true end end
  end
  if not used[base] then return base end
  local i = 2
  while used[base .. i] do i = i + 1 end
  return base .. i
end

-- ---------- 绑定 (全自动: 创建账号即写入适配器) ----------
-- 在 AstrBot 配置里为该实例建/改适配器 (端口/token 对齐本实例)。
-- 返回: "created" 新建 | "ok" 已同步 | "nocfg" AstrBot 尚未安装/无配置
function NC.sync_adapter(ins)
  local cfg = read_astrbot_config()
  if not cfg then return "nocfg" end
  if type(cfg.platform) ~= "table" then cfg.platform = {} end
  local port = ins.oneBotPort or ONEBOT_FIRST
  local token = nc_token(ins)
  local target
  if ins.boundAdapterId and ins.boundAdapterId ~= "" then
    for _, item in ipairs(cfg.platform) do
      if type(item) == "table" and item.id == ins.boundAdapterId then target = item; break end
    end
  end
  local created = false
  if not target then
    local aid = unique_adapter_id(ins.name, cfg)
    target = { id = aid, type = "aiocqhttp" }
    cfg.platform[#cfg.platform + 1] = target
    ins.boundAdapterId = aid
    created = true
  end
  target.type = "aiocqhttp"
  target.enable = true
  target.ws_reverse_host = "0.0.0.0"
  target.ws_reverse_port = port
  target.ws_reverse_token = token
  write_astrbot_config(cfg)
  -- 回写 boundAdapterId 到持久列表
  local list = NC.load(); local _, cur = NC.find(list, ins.id)
  if cur then
    cur.boundAdapterId = ins.boundAdapterId
    cur.boundWebSocketName = WS_NAME
    NC.save(list)
  end
  return created and "created" or "ok"
end

-- 从 AstrBot 配置移除该实例的适配器 (退出登录 / 删除账号时)
function NC.unbind_adapter(ins)
  if not ins.boundAdapterId or ins.boundAdapterId == "" then return end
  local cfg = read_astrbot_config()
  if not cfg or type(cfg.platform) ~= "table" then return end
  local changed = false
  for i = #cfg.platform, 1, -1 do
    local item = cfg.platform[i]
    if type(item) == "table" and item.id == ins.boundAdapterId then
      table.remove(cfg.platform, i); changed = true
    end
  end
  if changed then write_astrbot_config(cfg) end
end

-- 绑定状态: "configured" 端口/token 一致 | "mismatch" 存在但不一致 |
--           "unbound" 无适配器 | "nocfg" AstrBot 未安装
function NC.binding_state(ins)
  if not read_astrbot_config() then return "nocfg" end
  local port = ins.oneBotPort or ONEBOT_FIRST
  local token = ins.wsToken or ""
  for _, a in ipairs(NC.list_adapters()) do
    if a.id == ins.boundAdapterId and ins.boundAdapterId ~= "" then
      if a.enabled and a.port == port and token ~= "" and a.token == token then return "configured" end
      return "mismatch"
    end
  end
  return "unbound"
end

-- ---------- launcher 脚本 ----------
local LAUNCHER_TMPL = [==[
#!/bin/bash
set -u

BASE_HOME="/root"
INSTANCE_ID='__ID__'
INSTANCE_HOME="$BASE_HOME/napcat_data/instances/${INSTANCE_ID}_home"
INSTANCE_WORKDIR="$BASE_HOME/napcat_data/instances/${INSTANCE_ID}_napcat"
INSTANCE_DISPLAY="__DISPLAY__"
WEBUI_PORT="__PORT__"

mkdir -p "$INSTANCE_HOME" "$INSTANCE_WORKDIR/config" "$INSTANCE_WORKDIR/logs" "$INSTANCE_WORKDIR/cache"
mkdir -p "$INSTANCE_HOME/.config" "$INSTANCE_HOME/.cache" "$INSTANCE_HOME/.local/share"

if [ -d "$BASE_HOME/napcat/config" ]; then
  cp -n "$BASE_HOME/napcat/config/"*.json "$INSTANCE_WORKDIR/config/" 2>/dev/null || true
fi

cat > "$INSTANCE_WORKDIR/config/webui.json" <<'WEBUIEOF'
__WEBUI_JSON__
WEBUIEOF

# 固定 WebUI 登录 token: NapCat 每次启动都会按该环境变量把 webui token 写死为同一值,
# 保证重启后 token 不变, 打开登录页即可自动登录, 无需重新读取/输入 token。
export NAPCAT_WEBUI_SECRET_KEY="__TOKEN__"

echo "[napcat-instance] id=$INSTANCE_ID"
echo "[napcat-instance] DISPLAY=:$INSTANCE_DISPLAY"
echo "[napcat-instance] NAPCAT_WORKDIR=$INSTANCE_WORKDIR"
echo "[napcat-instance] WEBUI_PORT=$WEBUI_PORT"

if [ -f "$INSTANCE_WORKDIR/xvfb.pid" ]; then
  kill "$(cat "$INSTANCE_WORKDIR/xvfb.pid")" 2>/dev/null || true
fi
pkill -f "Xvfb :$INSTANCE_DISPLAY" 2>/dev/null || true
rm -f "/tmp/.X${INSTANCE_DISPLAY}-lock" "/tmp/.X11-unix/X${INSTANCE_DISPLAY}" 2>/dev/null || true
mkdir -p /tmp/.X11-unix
chmod 1777 /tmp/.X11-unix 2>/dev/null || true

Xvfb ":$INSTANCE_DISPLAY" -screen 0 800x600x16 +extension GLX +render > "$INSTANCE_WORKDIR/xvfb.log" 2>&1 &
echo "$!" > "$INSTANCE_WORKDIR/xvfb.pid"
for i in $(seq 1 50); do
  if [ -S "/tmp/.X11-unix/X${INSTANCE_DISPLAY}" ]; then
    break
  fi
  if ! kill -0 "$(cat "$INSTANCE_WORKDIR/xvfb.pid")" 2>/dev/null; then
    echo "[napcat-instance] Xvfb 启动失败"
    cat "$INSTANCE_WORKDIR/xvfb.log" 2>/dev/null || true
    exit 1
  fi
  sleep 0.1
done
if [ ! -S "/tmp/.X11-unix/X${INSTANCE_DISPLAY}" ]; then
  echo "[napcat-instance] Xvfb 未就绪，无法启动 QQ"
  cat "$INSTANCE_WORKDIR/xvfb.log" 2>/dev/null || true
  exit 1
fi
export DISPLAY=":$INSTANCE_DISPLAY"
export NAPCAT_WORKDIR="$INSTANCE_WORKDIR"
export HOME="$INSTANCE_HOME"
export XDG_CONFIG_HOME="$INSTANCE_HOME/.config"
export XDG_CACHE_HOME="$INSTANCE_HOME/.cache"
export XDG_DATA_HOME="$INSTANCE_HOME/.local/share"

mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"

cd "$BASE_HOME"
trap "" SIGPIPE
LD_PRELOAD=./libnapcat_launcher.so qq --no-sandbox 2>/dev/null
]==]

function NC.write_launcher(ins)
  local qq = NC.detect_qq(ins.id) or ins.qq or ""
  -- 稳定 WebUI token: 沿用已持久化的 token; 没有则生成一个并保存。
  -- 配 NAPCAT_WEBUI_SECRET_KEY 后 NapCat 每次启动都会把 token 写回同一个值,
  -- 重启不换 token, 登录页 URL 永远有效。
  local token = NC.read_webui_token(ins)
  if token == "" then
    token = gen_token()
    ins.token = token
    local list = NC.load(); local _, cur = NC.find(list, ins.id)
    if cur then cur.token = token; NC.save(list) end
  end
  local webui = json.encode({
    host = "0.0.0.0", port = ins.webUiPort, prefix = "", token = token,
    loginRate = 3, autoLoginAccount = qq,
  })
  local s = LAUNCHER_TMPL
  s = s:gsub("__ID__", (ins.id:gsub("%%", "%%%%")))
  s = s:gsub("__DISPLAY__", tostring(ins.display))
  s = s:gsub("__PORT__", tostring(ins.webUiPort))
  s = s:gsub("__TOKEN__", (token:gsub("%%", "%%%%")))
  s = s:gsub("__WEBUI_JSON__", (webui:gsub("%%", "%%%%")))
  host.mkdirs(nc_launchers_dir())
  host.write_file(nc_launcher_path(ins.id), s)
end

-- 把快捷登录指令 (autoLoginAccount) 写进实例【正在运行】用的 webui.json。
-- launcher 脚本里也烘焙了一份, 但那只在「由 App 重启实例」时生效; 用户在 WebUI 窗口内
-- 用密码登录后, NapCat 自己维护的这份 live 配置 (内部重启也会读取) 未必带 autoLoginAccount,
-- 因此这里合并写入, 保证密码登录成功后同样保存快捷登录, 下次不用再输密码。
function NC.write_live_webui(ins)
  local qq = NC.detect_qq(ins.id) or ins.qq or ""
  local token = NC.read_webui_token(ins)
  local dir = nc_configdir(ins.id)
  host.mkdirs(dir)
  local path = dir .. "/webui.json"
  local cfg
  local t = host.read_file(path)
  if t and t ~= "" then
    local ok, v = pcall(json.decode, t)
    if ok and type(v) == "table" then cfg = v end
  end
  cfg = cfg or {}
  cfg.host = "0.0.0.0"
  cfg.port = ins.webUiPort
  cfg.prefix = cfg.prefix or ""
  cfg.token = token
  cfg.loginRate = cfg.loginRate or 3
  cfg.autoLoginAccount = qq
  host.write_file(path, json.encode(cfg))
end

-- 端口/display 自愈: 老数据可能出现多个实例共用同一 WebUI 端口 / OneBot 端口 /
-- DISPLAY, 造成互相抢占、登录页打不开。这里保证三者全列表唯一
-- (已登录实例优先保留原端口), 并给所有实例刷新 launcher。
local function nc_first_free(fr, to, used)
  for p = fr, to do
    local taken = false
    for _, u in ipairs(used) do if u == p then taken = true; break end end
    if not taken then return p end
  end
  return nil
end

function NC.reconcile()
  local list = NC.load()
  if #list == 0 then return end
  local function logged(v) return NC.detect_qq(v.id) ~= nil end
  local changed = false
  local groups = {
    { "webUiPort", WEBUI_FIRST,  WEBUI_LAST, { ports.get("dashboard"), ports.get("onebot") } },
    { "oneBotPort", ONEBOT_FIRST, ONEBOT_LAST, { ports.get("dashboard") } },
    { "display",   DISPLAY_FIRST, 99,          { napcat_x_display() } },
  }
  for _, g in ipairs(groups) do
    local f, fr, to, extra = g[1], g[2], g[3], g[4]
    local used = {}
    for _, u in ipairs(extra) do used[u] = true end
    local function keep(v)
      local val = v[f]
      if val and val >= fr and val <= to and not used[val] then
        used[val] = true
        return true
      end
      return false
    end
    for _, v in ipairs(list) do if logged(v) then keep(v) end end
    for _, v in ipairs(list) do
      if not logged(v) and not keep(v) then
        local p = nc_first_free(fr, to, used)
        if p then v[f] = p; used[p] = true; changed = true end
      end
    end
  end
  if changed then NC.save(list) end
  for _, v in ipairs(list) do NC.write_launcher(v) end
end

-- 打开某实例的 WebUI 登录页: 未运行则先启动并等待就绪, 运行中直接打开。
-- token 已由 launcher 的 NAPCAT_WEBUI_SECRET_KEY 固定, 打开即自动登录。
function NC.open_webui(ins, running)
  local id = ins.id
  local function wait(tries)
    if tries > 45 then host.toast("WebUI 启动超时, 请到终端查看日志"); return end
    local list = NC.load(); local _, cur = NC.find(list, id)
    local it = cur or ins
    local port = it.webUiPort or ins.webUiPort
    if not port then host.toast("实例端口缺失"); return end
    host.http({
      url = "http://127.0.0.1:" .. port .. "/",
      timeout = 3,
      on_done = function(res)
        if res and res.status then
          local l2 = NC.load(); local _, c2 = NC.find(l2, id)
          local cur2 = c2 or it
          host.webview_open(NC.webui_url(cur2), cur2.name)
        else
          host.delay(1000, function() wait(tries + 1) end)
        end
      end,
      on_error = function() host.delay(1000, function() wait(tries + 1) end) end,
    })
  end
  if not running then
    host.toast("正在启动 " .. (ins.name or id) .. " …")
    NC.start(id)
  end
  wait(0)
end

-- ---------- 生命周期 ----------
function NC.add(name)
  local list = NC.load()
  local usedDisp = { [napcat_x_display()] = true }
  for _, v in ipairs(list) do usedDisp[v.display] = true end
  local display
  for d = DISPLAY_FIRST, 99 do if not usedDisp[d] then display = d; break end end
  if not display then host.toast("没有可用 DISPLAY"); return end

  local wexcl = { ports.get("dashboard"), ports.get("onebot") }
  for _, v in ipairs(list) do wexcl[#wexcl + 1] = v.webUiPort end
  host.free_port(WEBUI_FIRST, WEBUI_LAST, wexcl, function(webPort)
    if not webPort then host.toast("没有可用 WebUI 端口"); return end
    local oexcl = { ports.get("dashboard") }
    for _, v in ipairs(list) do if v.oneBotPort then oexcl[#oexcl + 1] = v.oneBotPort end end
    host.free_port(ONEBOT_FIRST, ONEBOT_LAST, oexcl, function(obPort)
      if not obPort then host.toast("没有可用 OneBot 端口"); return end
      local idx = #list + 1
      local nm = (name and name:gsub("^%s+", ""):gsub("%s+$", "") ~= "") and name or ("账号" .. idx)
      local ins = {
        id = "qq" .. idx .. "_" .. tostring(os.time()) .. tostring(math.random(1000, 9999)),
        name = nm, qq = "", webUiPort = webPort, display = display,
        oneBotPort = obPort, token = gen_token(), wsToken = gen_token(),
        boundWebSocketName = WS_NAME, boundAdapterId = "",
      }
      list[#list + 1] = ins
      NC.save(list)
      NC.ensure_onebot(ins)
      -- 创建即绑定: 在 AstrBot 里写入对应 aiocqhttp 适配器 (AstrBot 未装则跳过, 启动时补绑)
      local r = NC.sync_adapter(ins)
      if r == "created" or r == "ok" then host.toast("已创建 " .. nm .. " 并绑定 AstrBot 适配器")
      else host.toast("已创建 " .. nm .. " (AstrBot 未安装, 启动后自动绑定)") end
    end)
  end)
end

function NC.edit(id, name, webPort)
  local list = NC.load(); local _, ins = NC.find(list, id)
  if not ins then return end
  if name and name ~= "" then ins.name = name end
  if webPort and webPort ~= ins.webUiPort then
    if webPort < WEBUI_FIRST or webPort > WEBUI_LAST then
      host.toast("WebUI 端口需在 " .. WEBUI_FIRST .. "-" .. WEBUI_LAST); return
    end
    for _, v in ipairs(list) do
      if v.id ~= id and v.webUiPort == webPort then host.toast("端口已被占用"); return end
    end
    ins.webUiPort = webPort
  end
  NC.save(list)
  NC.write_launcher(ins)
  NC.write_live_webui(ins)
end

function NC.start(id, quiet)
  refresh_global_net_shims()
  NC.reconcile()
  local list = NC.load(); local _, ins = NC.find(list, id)
  if not ins then return end
  NC.ensure_quicklogin(ins)
  local launcher = "/root/napcat_data/launchers/launcher_" .. id .. ".sh"
  local cmd = "echo [napcat] run " .. launcher .. "; " ..
    "chmod +x " .. launcher .. "; bash " .. launcher
  proc_set_want("napcat:" .. id, true)
  if quiet then
    -- 冷启动自动恢复: 静默启动, 不切终端、不弹提示
    proc_spawn(cmd, ins.name or id, "napcat:" .. id)
  else
    host.spawn(cmd, ins.name or id, "napcat:" .. id)
    host.toast("账号 " .. (ins.name or id) .. " 已启动")
  end
end

local function nc_cleanup_cmd(id, display)
  local work = "/root/napcat_data/instances/" .. id .. "_napcat"
  local home = "/root/napcat_data/instances/" .. id .. "_home"
  local c = {
    'if [ -f ' .. work .. '/qq.pid ]; then kill "$(cat ' .. work .. '/qq.pid)" 2>/dev/null || true; fi',
    'if [ -f ' .. work .. '/xvfb.pid ]; then kill "$(cat ' .. work .. '/xvfb.pid)" 2>/dev/null || true; fi',
    'pkill -f "launcher_' .. id .. '.sh" || true',
    'pkill -f "napcat_data/instances/' .. id .. '_napcat" || true',
    'pkill -f "napcat_data/instances/' .. id .. '_home" || true',
  }
  if display and display > 0 then c[#c + 1] = 'pkill -f "Xvfb :' .. display .. '" || true' end
  c[#c + 1] = 'rm -f ' .. work .. '/qq.pid'
  c[#c + 1] = 'rm -f ' .. work .. '/xvfb.pid'
  return table.concat(c, "; ")
end

function NC.stop(id)
  proc_set_want("napcat:" .. id, false)
  host.stop("napcat:" .. id)
  local list = NC.load(); local _, ins = NC.find(list, id)
  host.exec(nc_cleanup_cmd(id, ins and ins.display or -1))
end

function NC.logout(id)
  NC.stop(id)
  host.exec('rm -rf /root/napcat_data/instances/' .. id .. '_napcat; ' ..
    'rm -rf /root/napcat_data/instances/' .. id .. '_home; ' ..
    'rm -f /root/napcat_data/launchers/launcher_' .. id .. '.sh')
  local list = NC.load(); local _, ins = NC.find(list, id)
  if ins then
    NC.unbind_adapter(ins)   -- 从 AstrBot 移除该账号的适配器
    ins.qq = ""; ins.token = ""; ins.boundWebSocketName = ""; ins.boundAdapterId = ""
    NC.save(list)
  end
end

function NC.delete(id)
  NC.logout(id)
  local list = NC.load(); local i = NC.find(list, id)
  if i then table.remove(list, i); NC.save(list) end
end

-- NapCat 会把 WebUI 登录 token 写入实例配置文件。每次需要打开/复制
-- WebUI 时直接读取文件，避免依赖容易漏日志或串实例的终端输出监听。
function NC.read_webui_token(ins)
  if not ins or not ins.id then return "" end
  local body = host.read_file(nc_configdir(ins.id) .. "/webui.json")
  if not body or body == "" then return tostring(ins.token or "") end

  local ok, cfg = pcall(json.decode, body)
  if not ok or type(cfg) ~= "table" then return tostring(ins.token or "") end
  local token = tostring(cfg.token or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if token == "" then return tostring(ins.token or "") end

  if ins.token ~= token then
    ins.token = token
    local list = NC.load()
    local _, saved = NC.find(list, ins.id)
    if saved and saved.token ~= token then
      saved.token = token
      NC.save(list)
    end
  end
  return token
end

function NC.webui_url(ins)
  local token = NC.read_webui_token(ins)
  local url = "http://127.0.0.1:" .. ins.webUiPort .. "/webui"
  if token ~= "" then url = url .. "?token=" .. token end
  return url
end

-- 探测已登录 QQ 并保存快速登录指令 (autoLoginAccount)。
-- 无论扫码还是手动密码登录, NapCat 登录后都会生成 napcat_<qq>.json, 一旦探测到就
-- 立即回写 launcher (含 WebUI 内重启也会用到), 保证下次启动自动快速登录。
function NC.ensure_quicklogin(ins)
  local qq = NC.detect_qq(ins.id)
  if not qq or qq == "" then return false end
  local changed = false
  local list = NC.load()
  local _, cur = NC.find(list, ins.id)
  if cur then
    if cur.qq ~= qq then cur.qq = qq; changed = true end
    if changed then NC.save(list) end
  elseif ins.qq ~= qq then
    ins.qq = qq
    changed = true
  end
  NC.ensure_ws(ins)
  NC.sync_adapter(ins)
  NC.write_launcher(ins)
  NC.write_live_webui(ins)
  return changed
end

-- launcher 里是否已写入该账号的快速登录指令
local function nc_launcher_has_quicklogin(ins, qq)
  if not qq or qq == "" then return false end
  local s = host.read_file(nc_launcher_path(ins.id))
  if not s then return false end
  return s:find('"autoLoginAccount"%s*:%s*"' .. qq .. '"') ~= nil
end

-- 运行中的实例 (WebUI 窗口) 当前生效的 webui.json 里是否已含该账号的快速登录指令
local function nc_webui_has_quicklogin(ins, qq)
  if not qq or qq == "" then return false end
  local s = host.read_file(nc_configdir(ins.id) .. "/webui.json")
  if not s then return false end
  return s:find('"autoLoginAccount"%s*:%s*"' .. qq .. '"') ~= nil
end

-- 启动时自愈一次: 修正历史遗留的端口/display 冲突并刷新全部 launcher (含固定 token)。
NC.reconcile()

-- 运行中自动检测登录: 周期扫描各实例 config, 一旦发现已登录账号 (含手动密码登录),
-- 立即保存 QQ 与快速登录指令, 避免下次启动还要重新扫码/输密码。
host.interval(6000, function()
  for _, ins in ipairs(NC.load()) do
    if ins.id and ins.id ~= "" then
      local qq = NC.detect_qq(ins.id)
      if qq and qq ~= "" and (qq ~= ins.qq
          or not nc_launcher_has_quicklogin(ins, qq)
          or not nc_webui_has_quicklogin(ins, qq)) then
        local changed = NC.ensure_quicklogin(ins)
        if changed then host.set("napcat_ws_rebuild", host.now_ms()) end
      end
    end
  end
end)

-- ============================================================
-- 主页 UI
-- ============================================================

-- AstrBot 穿透使用帮助
local function astrbot_tunnel_help()
  host.dialog({
    title = "AstrBot 穿透 · 使用帮助",
    build = function()
      local h = math.floor((host.device_info().screenH or 800) / 4)
      return stack({
        box({ height = h, child = scroll({ markdown(
          "**三步上手**\n\n" ..
          "1. 「环境管理」→ 安装「网络穿透」(只需一次)\n" ..
          "2. 回本卡片点「一键穿透」, 终端约几秒后出现公网地址\n" ..
          "3. 点「穿透地址」→ 复制, 发给对方或在任意设备浏览器打开\n\n" ..
          "**卡片按钮速查**\n\n" ..
          "- 启动 / 停止: 运行或停止 AstrBot 本体\n" ..
          "- 打开 WebUI: 用本机浏览器进入管理面板\n" ..
          "- 监听端口: 点铅笔图标可修改面板端口\n" ..
          "- 一键穿透 / 停止穿透: 开启或关闭公网映射\n" ..
          "- 穿透地址: 查看 / 复制 / 直接打开当前公网网址\n" ..
          "- 右上角「钥匙」: 忘记面板密码时, 一键重置初始密码\n\n" ..
          "**注意事项**\n\n" ..
          "- 每次重开穿透, 公网地址都会变, 需重新复制\n" ..
          "- 公网地址谁拿到都能打开登录页, 请务必修改密码 (忘记可用钥匙重置)\n" ..
          "- 停止穿透后地址立即失效; 本机 127.0.0.1 访问不受影响"
          ) }) }),
      })
    end,
  })
end

-- 密码管理入口 (函数体在文件末尾赋值): AstrBot 卡片右上角钥匙按钮直接打开重置对话框
local reset_password

local function quick_start_card(ctx)
  local running = ctx.running and ctx.running["astrbot"]
  local tunnel_running = ctx.running and ctx.running["astrbot_tunnel"]
  local installed = env_installed("astrbot")
  local dash = ports.get("dashboard")
  return card(nil, {
    row({
      text("AstrBot", { weight = "bold", size = 16 }),
      spacer(4),
      not installed and chip("未安装", { color = "onSurface" })
        or running and chip("运行中", { color = "green" })
        or chip("就绪", { color = "orange" }),
      spacer(),
      iconbutton("edit_outlined", function()
        host.input({ title = "AstrBot 监听端口", default = tostring(dash), hint = "6185" }, function(v)
          if v and v ~= "" and tonumber(v) then
            ports.set("dashboard", tonumber(v))
            host.toast("端口已保存，重启 AstrBot 后生效")
          end
        end)
      end),
      iconbutton("vpn_key", function()
        if reset_password then reset_password() end
      end, { tooltip = "重置初始密码" }),
    }, { cross = "center", gap = 8 }),
    spacer(8),
    row({
      expanded(button(running and "停止" or "启动", function()
        astrbot_toggle(running)
      end, { variant = "tonal", color = "blue", icon = running and "stop" or "play_arrow" })),
      spacer(12),
      expanded(button("打开 WebUI", function()
        host.webview_open("http://127.0.0.1:" .. dash .. "/", "AstrBot")
      end, { variant = "tonal", icon = "language" })),
    }, { gap = 12 }),
    spacer(8),
    row({
      chip(tunnel_running and "穿透中" or "未穿透", { color = tunnel_running and "green" or "onSurface" }),
      spacer(8),
      expanded(button("穿透地址", function()
        host.dialog({
          title = "AstrBot 穿透地址",
          build = function()
            local p = tunnel_url_path("astrbot")
            local base = host.exists(p) and ((host.read_file(p) or ""):match("^%s*(.-)%s*$")) or ""
            return column({
              tile(ctx.running and ctx.running["astrbot_tunnel"] and "停止穿透" or "一键穿透", {
                icon = ctx.running and ctx.running["astrbot_tunnel"] and "link_off" or "vpn_key",
                subtitle = ctx.running and ctx.running["astrbot_tunnel"] and "点击停止" or "点击开启",
                onTap = function()
                  astrbot_tunnel_toggle(ctx.running and ctx.running["astrbot_tunnel"])
                  host.close_dialog()
                end,
              }),
              tile("WebUI 地址", {
                icon = "link",
                subtitle = base ~= "" and base or "暂无，请先一键穿透",
                onTap = function()
                  if base ~= "" then
                    host.open_url(base)
                  else
                    host.toast("暂无外网地址，请先「一键穿透」")
                  end
                end,
                trailing = iconbutton("content_copy", function()
                  if base ~= "" then
                    host.clipboard.copy(base); host.toast("已复制穿透地址")
                  else
                    host.toast("暂无外网地址")
                  end
                end),
              }),
            }, { gap = 8 })
          end,
          actions = {
            { label = "关闭", variant = "text" },
          },
        })
      end, { variant = "text", icon = "link" })),
      iconbutton("help_outline", astrbot_tunnel_help, { tooltip = "穿透帮助" }),
    }, { gap = 8, cross = "center" }),
  })
end

-- 执行云崽插件安装命令: 输入 git 仓库地址, 克隆到 plugins 目录并装依赖
local function yunzai_plugin_install()
  host.input({ title = "执行插件安装", hint = "插件 Git 仓库地址" }, function(url)
    url = url and tostring(url):match("^%s*(.-)%s*$") or ""
    if url == "" then return end
    local name = url:match("([^/]+)%.git$") or url:match("([^/]+)/*$")
    if not name or name == "" then host.toast("无法识别插件名"); return end
    local dir = "/root/Yunzai/plugins/" .. name
    host.spawn(
      "if [ ! -d /root/Yunzai/plugins ]; then echo '云崽未安装, 请先安装'; exit 1; fi\n" ..
      "if [ -e " .. dir .. " ]; then echo '插件目录已存在: " .. dir .. "'; exit 1; fi\n" ..
      "echo '正在克隆插件: " .. name .. "'\n" ..
      "git clone " .. url .. " " .. dir .. "\n" ..
      "if [ -f " .. dir .. "/package.json ]; then echo '检测到依赖, 正在安装...'; cd " .. dir .. " && npm install; fi\n" ..
      "echo '插件安装完成, 重启云崽生效'",
      "Yunzai 插件安装", "yunzai_plug")
  end)
end

-- TRss-Yunzai 使用说明
local function yunzai_help()
  host.dialog({
    title = "TRss-Yunzai · 使用说明",
    build = function()
      local h = math.floor((host.device_info().screenH or 800) / 3)
      return stack({
        box({ height = h, child = scroll({ markdown(
           "**关于 TRss-Yunzai**\n\n" ..
           "TRss-Yunzai (云崽) 是一个支持多账号、多协议的 QQ 机器人框架，内置 OneBot11、ICQQ、QQBot、微信、KOOK 等协议端。\n\n" ..
           "**接入 AstrBot**\n\n" ..
           "安装「Yunzai 链接插件」后，AstrBot 收到的消息转给云崽，云崽的插件与指令就能直接在 AstrBot 上运行，回复发回原平台。云崽侧无需改动，复用内置 GSUIDCore 适配器。插件在 AstrBot 插件市场可直接下载，也支持从链接安装。\n\n" ..
           "**快速上手**\n\n" ..
           "1. 「环境管理」→ 安装 Node.js、Redis 与 TRss-Yunzai，本卡片点「启动」运行云崽\n" ..
           "2. AstrBot WebUI → 插件 → 插件市场搜索「Yunzai 链接插件」下载；搜不到就选「从链接安装」，填入下方地址\n" ..
           "3. 插件配置填 `PORT=2536` (其余默认)，发 `/连接yunzai` 可手动重连\n" ..
           "4. 云崽侧装插件: 点本卡片「插件安装」，输入 Git 地址，装完重启生效\n\n" ..
           "**相关链接**\n\n" ..
           "- [Yunzai 链接插件](https://github.com/darling-148/astrbot_plugin_yunzai_adapter.git)\n" ..
           "- [TRss-Yunzai 仓库](https://github.com/TimeRainStarSky/Yunzai)\n" ..
           "- [AstrBot 插件文档](https://docs.astrbot.app/use/plugin.html)"
           ) }) }),
      })
    end,
  })
end

local function yunzai_open_webui()
  local ub = host.ubuntu_path()
  local guoba_dirs = {
    ub .. "/root/Yunzai/plugins/Guoba-Plugin",
    ub .. "/root/Yunzai/plugins/guoba-plugin",
  }
  local function guoba_installed()
    for _, dir in ipairs(guoba_dirs) do
      if host.exists(dir .. "/package.json") then return true end
    end
    return false
  end

  if guoba_installed() then
    host.webview_open("http://localhost:2536/guoba", "锅巴管理")
    return
  end

  host.toast("未检测到锅巴插件, 正在安装…")
  host.spawn(table.concat({
    "cd /root/Yunzai || exit 1",
    "if [ -d plugins/Guoba-Plugin ]; then rm -rf plugins/Guoba-Plugin; fi",
    "echo '正在克隆锅巴插件…'",
    "git clone --depth 1 https://gitee.com/guoba-yunzai/guoba-plugin.git plugins/Guoba-Plugin || exit 1",
    "echo '正在安装锅巴插件依赖…'",
    "pnpm install || exit 1",
    "echo '锅巴插件安装完成'",
  }, "\n"), "锅巴插件安装", "guoba_install", function()
    if guoba_installed() then
      host.toast("锅巴插件安装完成, 请手动重启云崽后再打开 WebUI")
    else
      host.toast("锅巴插件安装失败, 请到终端查看日志")
    end
  end)
end

local function yunzai_card(ctx)
  local running = ctx.running and ctx.running["yunzai"]
  local ub = host.ubuntu_path()
  local installed = host.exists(ub .. "/root/Yunzai")
  local complete = installed and host.exists(ub .. "/root/Yunzai/package.json") and
    host.exists(ub .. "/root/Yunzai/node_modules")
  return card(nil, {
    row({
      text("TRss-Yunzai", { weight = "bold", size = 16 }),
      spacer(4),
      running and chip("运行中", { color = "green" })
        or installed and not complete and chip("未完成", { color = "orange" })
        or installed and chip("就绪", { color = "orange" })
        or chip("未安装", { color = "onSurface" }),
      iconbutton("help_outline", yunzai_help, { tooltip = "使用说明" }),
      spacer(),
      button("插件安装", yunzai_plugin_install, { variant = "text", icon = "terminal" }),
    }, { cross = "center", gap = 8 }),
    spacer(8),
    row({
      expanded(button(running and "停止" or "启动", function()
        yunzai_toggle(running)
      end, { variant = "tonal", color = "blue", icon = running and "stop" or "play_arrow" })),
      spacer(12),
      installed and expanded(button("打开 WebUI", yunzai_open_webui, { variant = "tonal", icon = "language" })) or nil,
    }, { gap = 12 }),
  })
end

-- gsuid 使用帮助
local function gsuid_help()
  host.dialog({
    title = "gsuid_core · 使用帮助",
    build = function()
      local h = math.floor((host.device_info().screenH or 800) / 3)
      return stack({
        box({ height = h, child = scroll({ markdown(
           "**「gsuid_core 链接」插件 (必装)**\n\n" ..
           "gsuid_core 不直接连接聊天软件，需配合 Bot 的 GsCore 适配器:\n" ..
           "- 作用: 在 Bot 与 gsuid_core 之间转发消息，绑定后 QQ 消息由 gsuid_core 处理并回复\n" ..
           "- 安装: 打开 Bot WebUI → 插件市场 → 搜索「gsuid_core/GsCore」→ 安装\n\n" ..
          "**支持的第三方 Bot**\n\n" ..
          "- **AstrBot** (推荐) — WebUI 插件市场搜索「GsCore适配器」一键安装\n" ..
          "- **NoneBot2** — [GitHub适配器](https://github.com/KimigaiiWuyi/GenshinUID/tree/v4-nonebot2)\n" ..
          "- **HoshinoBot** — [GitHub适配器](https://github.com/KimigaiiWuyi/GenshinUID/tree/v4-hoshino)\n" ..
          "- **ZeroBot** — [GitHub适配器](https://github.com/RemKeeper/GSUID_Utils_ZeroBot)\n" ..
          "- **Yunzai-Bot** — [GitHub适配器](https://github.com/xiowo/yunzai-gscore-adapter)\n" ..
          "- **ElainaBot_v2** — [GitHub适配器](https://github.com/xiowo/elainabot_gscore_adapter)\n" ..
          "- **Koishi** — [GitHub适配器](https://github.com/GithubCin/gscore-adpater)\n" ..
          "- **NapCat (TypeScript直连)** — [GitHub插件](https://github.com/xiowo/napcat-plugin-gscore-adapter)\n\n" ..
          "**首次使用**\n\n" ..
          "1. 「环境管理」→ 安装 gsuid_core 与「网络穿透」\n" ..
          "2. 按上方说明安装对应 Bot 的 GsCore 适配器插件\n\n" ..
          "**登陆 / 发出地址怎么填**\n\n" ..
           "1. 先点「启动」运行 gsuid_core，再点「一键穿透」把 8765 发布为公网地址\n" ..
          "2. 点「登陆发出地址」→ 复制 trycloudflare.com 网址\n" ..
          "3. 把它填入 Bot 插件配置的「登陆 / 发出地址」\n\n" ..
          "**管理页面**\n\n" ..
           "- 打开 WebUI: 本机浏览器直达 gsuid_core 管理页 (127.0.0.1:8765/app)\n" ..
          "- 穿透登陆WebUI地址: 获取公网管理页网址 (隧道地址 + /app)\n\n" ..
          "**注意事项**\n\n" ..
          "- 每次重开穿透，公网地址都会变，填过的地方需同步更新\n" ..
          "- 停止穿透后所有外网地址立即失效；本机地址不受影响\n" ..
          "- 插件安装: 输入插件 Git 仓库地址即可克隆并装依赖\n\n" ..
          "[📖 完整文档](https://docs.sayu-bot.com/LinkBots/AdapterList.html)"
          ) }) }),
      })
    end,
  })
end

-- 执行 gsuid_core 插件安装命令: 输入 git 仓库地址, 克隆到 plugins 目录并装依赖
local function gsuid_plugin_install()
  host.input({ title = "执行插件安装", hint = "插件 Git 仓库地址" }, function(url)
    url = url and tostring(url):match("^%s*(.-)%s*$") or ""
    if url == "" then return end
    local name = url:match("([^/]+)%.git$") or url:match("([^/]+)/*$")
    if not name or name == "" then host.toast("无法识别插件名"); return end
    local dir = "/root/gsuid_core/gsuid_core/plugins/" .. name
    host.spawn(
      "if [ ! -d /root/gsuid_core/gsuid_core/plugins ]; then echo 'gsuid_core 未安装, 请先安装'; exit 1; fi\n" ..
      "if [ -e " .. dir .. " ]; then echo '插件目录已存在: " .. dir .. "'; exit 1; fi\n" ..
      "echo '正在克隆插件: " .. name .. "'\n" ..
      "git clone " .. url .. " " .. dir .. "\n" ..
      "if [ -f " .. dir .. "/requirements.txt ]; then echo '检测到依赖, 正在安装...'; /root/gsuid_core/.venv/bin/pip install -r " .. dir .. "/requirements.txt; fi\n" ..
      "echo '插件安装完成, 重启 gsuid_core 生效'",
      "gsuid_core 插件安装", "gsuid_plug")
  end)
end

local function gsuid_card(ctx)
  local running = ctx.running and ctx.running["gsuid"]
  local tunnel_running = ctx.running and ctx.running["gsuid_tunnel"]
  local ub = host.ubuntu_path()
  local installed = host.exists(ub .. "/root/gsuid_core/pyproject.toml") and
    host.exists(ub .. "/root/gsuid_core/.venv")
  return card(nil, {
    row({
      text("gsuid_core", { weight = "bold", size = 16 }),
      spacer(4),
      running and chip("运行中", { color = "green" })
        or installed and chip("就绪", { color = "orange" })
        or chip("未安装", { color = "onSurface" }),
      spacer(),
      button("插件安装", gsuid_plugin_install, { variant = "text", icon = "terminal" }),
    }, { cross = "center", gap = 8 }),
    spacer(8),
    row({
      expanded(button(running and "停止" or "启动", function()
        gsuid_toggle(running)
      end, { variant = "tonal", color = "blue", icon = running and "stop" or "play_arrow" })),
      spacer(12),
      installed and expanded(button("打开 WebUI", function()
        host.webview_open("http://localhost:8765/app", "gsuid_core 管理")
      end, { variant = "tonal", icon = "language" })) or nil,
    }, { gap = 12 }),
    spacer(8),
    row({
      chip(tunnel_running and "穿透中" or "未穿透", { color = tunnel_running and "green" or "onSurface" }),
      spacer(8),
      expanded(button("穿透地址", function()
        host.dialog({
          title = "gsuid_core 穿透地址",
          build = function()
            local p = tunnel_url_path("gsuid")
            local base = host.exists(p) and ((host.read_file(p) or ""):match("^%s*(.-)%s*$")) or ""
            return column({
               tile(ctx.running and ctx.running["gsuid_tunnel"] and "停止穿透" or "一键穿透", {
                 icon = ctx.running and ctx.running["gsuid_tunnel"] and "link_off" or "vpn_key",
                 subtitle = ctx.running and ctx.running["gsuid_tunnel"] and "点击停止" or "点击开启",
                 onTap = function()
                   gsuid_tunnel_toggle(ctx.running and ctx.running["gsuid_tunnel"])
                   host.close_dialog()
                 end,
               }),
              tile("登陆/发出 地址", {
                icon = "link",
                subtitle = base ~= "" and base or "暂无，请先一键穿透",
                onTap = function()
                  if base ~= "" then
                    host.open_url(base)
                  else
                    host.toast("暂无外网地址，请先「一键穿透」")
                  end
                end,
                trailing = iconbutton("content_copy", function()
                  if base ~= "" then
                    host.clipboard.copy(base); host.toast("已复制登陆/发出地址")
                  else
                    host.toast("暂无外网地址")
                  end
                end),
              }),
              tile("管理页 地址", {
                icon = "language",
                subtitle = base ~= "" and (base .. "/app") or "暂无，请先一键穿透",
                onTap = function()
                  if base ~= "" then
                    host.open_url(base .. "/app")
                  else
                    host.toast("暂无外网地址，请先「一键穿透」")
                  end
                end,
                trailing = iconbutton("content_copy", function()
                  if base ~= "" then
                    host.clipboard.copy(base .. "/app"); host.toast("已复制管理页地址")
                  else
                    host.toast("暂无外网地址")
                  end
                end),
              }),
            }, { gap = 8 })
          end,
          actions = {
            { label = "关闭", variant = "text" },
          },
        })
      end, { variant = "text", icon = "link" })),
      iconbutton("help_outline", gsuid_help, { tooltip = "使用帮助" }),
    }, { gap = 12, cross = "center" }),
  })
end

local function env_card(ctx)
  local children = {
    tile("GitHub 代理", {
      icon = "cloud_sync_outlined",
      subtitle = "当前: " .. GH.display() .. " · 点击测速并选择镜像",
      trailing = icon("chevron_right"),
      onTap = GH.open_dialog,
    }),
  }
  local base_ok = env_installed("base")
  local uv_ok = env_installed("uv")
  local redis_ok = env_installed("redis")
  local node_ok = env_installed("nodejs")
  local qq_ok = env_installed("qq")
  local NEEDS_UV = { astrbot = true, gsuid = true }
  local NEEDS_REDIS = { yunzai = true }
  local NEEDS_NODE = { yunzai = true }
  local NEEDS_QQ = { napcat = true }
  for _, s in ipairs(ENV_STEPS) do
    if s.id ~= "nonebot" then
      local done = env_installed(s.id)
      local installing = ctx and ctx.running and (ctx.running["env_install_" .. s.id] or ctx.running["env_offline_" .. s.id])
      local lock_reason
      if s.id ~= "base" and not base_ok then
        lock_reason = "需先安装「基础命令」"
      else
        local missing = {}
        if NEEDS_UV[s.id] and not uv_ok then missing[#missing + 1] = "uv" end
        if NEEDS_NODE[s.id] and not node_ok then missing[#missing + 1] = "node.js.24" end
        if NEEDS_REDIS[s.id] and not redis_ok then missing[#missing + 1] = "Redis" end
        if NEEDS_QQ[s.id] and not qq_ok then missing[#missing + 1] = "LinuxQQ" end
        if #missing > 0 then
          local labels = {}
          for i, m in ipairs(missing) do labels[i] = "「" .. m .. "」" end
          lock_reason = "需先安装" .. table.concat(labels, "、")
        end
      end
      local locked = lock_reason ~= nil
      local sub = s.sub
      local btns
      if locked then
        btns = { button("锁定", function()
          host.toast(lock_reason .. "，已锁定")
        end, { variant = "text", icon = "lock" }) }
      else
        btns = { button(installing and "安装中" or (done and "重装" or "安装"), function()
          if installing then
            host.toast(s.title .. " 正在安装中，请查看终端")
            return
          end
          local act = done and "重装" or "安装"
          local spec = OFFLINE_SPEC[s.id]
          host.dialog({
            title = s.title .. " · " .. act,
            build = function()
              local rows = {}
              if STEP_RUN[s.id] then
                rows[#rows + 1] = tile("在线" .. act, {
                  icon = "cloud_download",
                  subtitle = "通过网络下载并安装",
                  onTap = function()
                    close_then(function() STEP_RUN[s.id](done) end)
                  end,
                })
              end
              if spec then
                rows[#rows + 1] = tile("离线" .. act, {
                  icon = "folder_zip",
                  subtitle = spec.desc,
                  onTap = function()
                    close_then(function() run_offline_step(s.id, done) end)
                  end,
                })
              end
              return column(rows, { gap = 8 })
            end,
            actions = { { label = "取消", variant = "text" } },
          })
        end, { variant = "tonal" }) }
      end
      children[#children + 1] = tile(s.title, {
        icon = installing and "downloading" or (done and "check_circle" or "error_outline"),
        iconColor = installing and "primary" or (done and "green" or "orange"),
        subtitle = locked and (lock_reason .. "，已锁定") or (installing and "正在安装..." or sub),
        trailing = row(btns, { gap = 8 }),
      })
    end
  end
  return expansion("环境管理", children, { icon = "build_outlined" })
end

local function add_napcat()
  host.input({ title = "新建 NapCat 账号", hint = "账号备注名 (留空自动命名)" }, function(name)
    NC.add(name or "")
  end)
end

-- AstrBot 绑定对话框: 现在绑定是全自动的 (创建账号即写入适配器)。
-- 这里只展示绑定状态, 并提供「重新对齐」以应对刚扫码登录 / 手动改过配置的情况。
local function bind_bot_dialog(ins)
  local id = ins.id
  host.dialog({
    title = "绑定 AstrBot",
    build = function()
      local list = NC.load(); local _, cur = NC.find(list, id)
      cur = cur or ins
      local st = NC.binding_state(cur)
      local map = {
        configured = { "已绑定 · 端口/令牌一致", "green" },
        mismatch   = { "适配器与账号端口/令牌不一致, 点下方重新对齐", "orange" },
        unbound    = { "AstrBot 中尚无该账号适配器, 点下方创建", "onSurface" },
        nocfg      = { "AstrBot 尚未安装 (启动后自动绑定)", "red" },
      }
      local info = map[st] or map.unbound
      return column({
        chip(info[1], { color = info[2] }),
        text(cur.name or id, { weight = "bold" }),
        text("反向 WS 端口 " .. tostring(cur.oneBotPort or "?"), { size = 12, color = "onSurface" }),
        text("适配器 " .. ((cur.boundAdapterId ~= "" and cur.boundAdapterId) or "(未创建)")
          .. " · token " .. ((cur.wsToken and cur.wsToken ~= "") and "随机(已设置)" or "空"),
          { size = 12, color = "onSurface" }),
        text("创建账号时已自动在 AstrBot 写入 aiocqhttp 适配器; 无需手动配置 pre-config。",
          { size = 12, color = "onSurface" }),
      }, { cross = "stretch", gap = 8 })
    end,
    actions = {
      { label = "关闭", variant = "text" },
      { label = "重新对齐", variant = "filled", onTap = function()
        local list = NC.load(); local _, cur = NC.find(list, id)
        if not cur then return end
        NC.ensure_ws(cur)
        local r = NC.sync_adapter(cur)
        if r == "nocfg" then host.toast("AstrBot 尚未安装, 启动后会自动绑定")
        else host.toast("已重新对齐, 重启 AstrBot 生效") end
      end },
    },
  })
end

local function napcat_tile(ins)
  local running = ins.running
  local logged = ins.qq and ins.qq ~= ""
  local webuiToken = NC.read_webui_token(ins)
  return tile(ins.name, {
    icon = running and "play_circle" or "pause_circle_outline",
    iconColor = running and "green" or nil,
    subtitle = "QQ " .. (logged and ins.qq or "未登录，启动后扫码"),
    trailing = row({
      iconbutton("language", function()
        host.webview_open(NC.webui_url(ins), ins.name)
      end, { tooltip = "打开 WebUI" }),
      iconbutton(running and "stop" or "play_arrow", function()
        if running then NC.stop(ins.id) else NC.start(ins.id) end
      end, { tooltip = running and "停止" or "启动" }),
      menu("more_vert", {
        { label = "编辑", icon = "edit", onTap = function()
          host.dialog({
            title = "编辑账号 - " .. ins.name,
            build = function()
              local ws_astrbot = NC.has_ws_client(ins, "astrbot")
              local ws_yunzai = NC.has_ws_client(ins, "yunzai")
              return column({
                text("反向 WS 状态", { weight = "bold", size = 14 }),
                spacer(4),
                row({
                  chip(ws_astrbot and "AstrBot ✓" or "AstrBot", { color = ws_astrbot and "green" or "onSurface" }),
                  spacer(8),
                  chip(ws_yunzai and "TRss-Yunzai ✓" or "TRss-Yunzai", { color = ws_yunzai and "green" or "onSurface" }),
                }, { cross = "center" }),
                spacer(12),
                text("修改备注名", { weight = "bold", size = 14 }),
                spacer(4),
                textfield({ label = "备注名", value = ins.name, onChanged = function(v)
                  ins._editing_name = v
                end }),
              }, { cross = "stretch", gap = 4 })
            end,
            actions = {
              { label = "保存", variant = "filled", onTap = function()
                if ins._editing_name and ins._editing_name ~= "" and ins._editing_name ~= ins.name then
                  NC.edit(ins.id, ins._editing_name, ins.webUiPort)
                end
                host.close_dialog()
              end },
            },
          })
        end },
        { label = "绑定 AstrBot", onTap = function() bind_bot_dialog(ins) end },
        { label = NC.has_ws_client(ins, "astrbot") and "AstrBot(反向ws) ✓" or "AstrBot(反向ws)", icon = NC.has_ws_client(ins, "astrbot") and "check_circle" or "close", onTap = function()
          if NC.has_ws_client(ins, "astrbot") then
            NC.remove_ws_client(ins, "astrbot")
            host.toast("AstrBot 反向 WS 已关闭")
          else
            NC.add_ws_client(ins, "astrbot")
            host.toast("AstrBot 反向 WS 已开启")
          end
          host.set("napcat_ws_rebuild", host.now_ms())
          if running then NC.stop(ins.id); NC.start(ins.id) end
        end },
        { label = NC.has_ws_client(ins, "yunzai") and "TRss-Yunzai(反向ws) ✓" or "TRss-Yunzai(反向ws)", icon = NC.has_ws_client(ins, "yunzai") and "check_circle" or "close", onTap = function()
          if NC.has_ws_client(ins, "yunzai") then
            NC.remove_ws_client(ins, "yunzai")
            host.toast("TRss-Yunzai 反向 WS 已关闭")
          else
            NC.add_ws_client(ins, "yunzai")
            host.toast("TRss-Yunzai 反向 WS 已开启")
          end
          host.set("napcat_ws_rebuild", host.now_ms())
          if running then NC.stop(ins.id); NC.start(ins.id) end
        end },
        { label = (NC.has_ws_client(ins, "astrbot") and NC.has_ws_client(ins, "yunzai")) and "AstrBot+TRss-Yunzai(反向ws) ✓" or "AstrBot+TRss-Yunzai(反向ws)", icon = (NC.has_ws_client(ins, "astrbot") and NC.has_ws_client(ins, "yunzai")) and "check_circle" or "close", onTap = function()
          local ab = NC.has_ws_client(ins, "astrbot")
          local yz = NC.has_ws_client(ins, "yunzai")
          if ab and yz then
            NC.remove_ws_client(ins, "astrbot")
            NC.remove_ws_client(ins, "yunzai")
            host.toast("AstrBot + TRss-Yunzai 反向 WS 已关闭")
          else
            if not ab then NC.add_ws_client(ins, "astrbot") end
            if not yz then NC.add_ws_client(ins, "yunzai") end
            host.toast("AstrBot + TRss-Yunzai 反向 WS 已开启")
          end
          host.set("napcat_ws_rebuild", host.now_ms())
          if running then NC.stop(ins.id); NC.start(ins.id) end
        end },
        { label = "复制 token", icon = "key", enabled = webuiToken ~= "", onTap = function()
          local token = NC.read_webui_token(ins)
          if token == "" then host.toast("尚未读取到 WebUI token"); return end
          host.clipboard.copy(token); host.toast("已复制 token")
        end },
        { label = "复制完整链接", icon = "link", onTap = function()
          host.clipboard.copy(NC.webui_url(ins)); host.toast("已复制链接")
        end },
        { label = "退出登录", icon = "logout", danger = true, onTap = function()
          host.confirm("确定退出该账号登录?", function(y) if y then NC.logout(ins.id) end end)
        end },
        { label = "删除", icon = "delete", danger = true, onTap = function()
          host.confirm("确定删除该账号?", function(y) if y then NC.delete(ins.id) end end)
        end },
      }, { title = ins.name }),
    }, { main = "end" }),
  })
end

local function napcat_card(ctx)
  local children = {
    row({
      icon("pets"),
      spacer(8),
      expanded(text("NapCat 账号", { weight = "bold", size = 16 })),
      iconbutton("add", function() add_napcat() end, { tooltip = "添加账号" }),
    }, { cross = "center" }),
  }
  local list = NC.load()
  if #list == 0 then
    children[#children + 1] = padding(text("暂无账号，点击右上角 + 添加", { color = "onSurface" }), 8)
  else
    for _, ins in ipairs(list) do
      ins.running = ctx.running and ctx.running["napcat:" .. ins.id] or false
      children[#children + 1] = napcat_tile(ins)
    end
  end
  return card(nil, children)
end

local function do_backup(cb)
  local ub = host.ubuntu_path()
  if not host.exists(ub .. "/root/AstrBot/data") then
    host.toast("AstrBot 数据目录不存在"); if cb then cb(false) end; return
  end
  local dir = host.backup_dir()
  host.mkdirs(dir)
  local name = "AstrBotBubble-backup-" .. os.date("%Y%m%d-%H%M%S") .. ".tar.gz"
  local path = dir .. "/" .. name
  host.run(host.bin_path() .. "/busybox",
    { "tar", "-czf", path, "-C", ub .. "/root/AstrBot", "data" },
    function(res)
      if res.code == 0 then
        host.toast("备份成功: " .. name); if cb then cb(true) end
      else
        host.toast("备份失败: " .. (res.stderr or "")); if cb then cb(false) end
      end
    end)
end

local function do_restore()
  local dir = host.backup_dir()
  local files = {}
  for _, e in ipairs(host.list_dir(dir)) do
    if (not e.isDir) and e.name:match("^AstrBotBubble%-backup%-") and e.name:match("%.tar%.gz$") then
      files[#files + 1] = e
    end
  end
  if #files == 0 then host.toast("未找到备份文件"); return end
  host.dialog({
    title = "选择备份还原",
    build = function()
      local kids = {}
      for _, f in ipairs(files) do
        kids[#kids + 1] = tile(f.name, {
          icon = "restore",
          onTap = function()
            host.confirm("还原将覆盖当前数据，确定?", function(y)
              if y then
                local ub = host.ubuntu_path()
                host.run(host.bin_path() .. "/busybox",
                  { "tar", "-xzf", f.path, "-C", ub .. "/root/AstrBot" },
                  function(res)
                    host.close_dialog()
                    if res.code == 0 then
                      host.toast("还原成功，应用即将退出"); host.exit_app()
                    else
                      host.toast("还原失败: " .. (res.stderr or ""))
                    end
                  end)
              end
            end)
          end,
        })
      end
      return column(kids, { cross = "stretch" })
    end,
  })
end

local function manage_section()
  return expansion("AstrBot 管理", {
    tile("备份 AstrBot 数据", {
      icon = "backup_outlined", subtitle = "打包 data 到下载目录",
      trailing = button("备份", function() do_backup() end, { variant = "tonal" }),
    }),
    tile("还原 AstrBot 数据", {
      icon = "restore", subtitle = "从备份文件恢复 data",
      trailing = button("还原", do_restore, { variant = "tonal" }),
    }),
    tile("清除 AstrBot 数据", {
      icon = "delete_outline", subtitle = "删除 data 数据目录 (不可恢复)",
      trailing = button("清除", function()
        host.confirm("确定要清除 AstrBot 数据吗?", function(yes)
          if yes then host.delete_dir(host.ubuntu_path() .. "/root/AstrBot/data"); host.exit_app() end
        end)
      end, { danger = true }),
    }),
    tile("重置 Python 环境", {
      icon = "refresh", subtitle = "删除 .venv 并重建依赖",
      trailing = button("重置", function()
        host.confirm("确定要重置 Python 环境吗?", function(yes)
          if yes then host.delete_dir(host.ubuntu_path() .. "/root/AstrBot/.venv"); host.exit_app() end
        end)
      end, { danger = true }),
    }),
  }, { icon = "settings_outlined" })
end

-- ============================================================
-- 文件主页 (filemgr): Root 权限窗口 + 删除 root 文件
-- ============================================================
local fm_owners = {}       -- 路径 -> { [名字]=所有者 }
local fm_pending = {}      -- 路径 -> true (归属探测中)
local fm_sel = {}          -- 选中: [路径] = isDir
local fm_selmode = false   -- 选择模式开关
local fm_clip = nil        -- 剪贴板: { mode="copy"|"cut", paths={...} }
local fm_dir_cache = {}    -- 路径 -> list_dir 结果 (false=已尝试但失败): 轮询实时更新
local fm_tap_hist = {}     -- 目录键 -> 上次点击时刻 (双击退回域首页)
local fm_mem = {}          -- 域键(phone/root) -> 该域最后一次所在路径 (含进入的子文件夹)
local fm_poll_timer = nil  -- 实时刷新轮询定时器 (页面每次重建时先清旧再建新)
local fm_poll_sig = nil    -- 上次目录内容签名 (内容有变化才重建界面, 避免闪烁)
local fm_poll_path = nil   -- 上次轮询的路径

local fm_refresh_ui  -- 前置声明 (权限回调里会用到)

-- ---------- 手机共享存储权限 ----------
-- 未经授权时不调用任何共享存储文件 API (否则宿主会自动弹授权窗口,
-- 轮询定时器反复触发会造成来回跳转授权)。只在用户明确点击时申请一次,
-- 授权返回后按需刷新; 用户未授权则停在该状态, 不自动再次弹窗。
local fm_phone_root_cache = nil
local fm_perm_waiting = false
local fm_perm_queue = {}

local function fm_phone_root()
  if fm_phone_root_cache then return fm_phone_root_cache end
  local ok, p = pcall(host.storage_path)
  if ok and type(p) == "string" and p ~= "" then
    fm_phone_root_cache = p:gsub("/+$", "")
  else
    fm_phone_root_cache = "/storage/emulated/0"
  end
  return fm_phone_root_cache
end

local function fm_storage_granted()
  if type(host.storage_access_granted) ~= "function" then return true end
  local ok, g = pcall(host.storage_access_granted)
  return ok and g == true
end

local function fm_is_phone_path(p)
  local P = fm_phone_root()
  p = tostring(p or ""):gsub("/+$", "")
  return p == P or p:sub(1, #P + 1) == P .. "/"
end

local function fm_need_grant(p)
  return fm_is_phone_path(p) and not fm_storage_granted()
end

local function fm_request_storage(cb)
  if fm_storage_granted() then
    if cb then pcall(cb, true) end
    return
  end
  if type(host.request_storage_permission) ~= "function" then
    if cb then pcall(cb, false) end
    return
  end
  if cb then fm_perm_queue[#fm_perm_queue + 1] = cb end
  if fm_perm_waiting then return end
  fm_perm_waiting = true
  local ok = pcall(function()
    host.request_storage_permission(function(granted)
      fm_perm_waiting = false
      local list = fm_perm_queue
      fm_perm_queue = {}
      local g = granted == true
      for _, fn in ipairs(list) do pcall(fn, g) end
      fm_refresh_ui()
    end)
  end)
  if not ok then
    fm_perm_waiting = false
    local list = fm_perm_queue
    fm_perm_queue = {}
    for _, fn in ipairs(list) do pcall(fn, false) end
  end
end

-- 目录内容变更后作废缓存, 下次重建时重新扫描
local function fm_dirty_all()
  for k in pairs(fm_dir_cache) do fm_dir_cache[k] = nil end
  for k in pairs(fm_owners) do fm_owners[k] = nil end
end

-- 路径属于哪个域 (手机目录 / root 目录), 都不属于则返回 nil
local function fm_domain(p)
  local P = fm_phone_root()
  local R = (host.ubuntu_path() .. "/root"):gsub("/+$", "")
  if p == P or p:sub(1, #P + 1) == P .. "/" then return "phone" end
  if p == R or p:sub(1, #R + 1) == R .. "/" then return "root" end
  return nil
end

-- 导航到一个目录: 记录它所属域的最后位置, 以便回来时恢复该文件夹界面
local function fm_go(p)
  if p == "/" then p = host.ubuntu_path() end
  local d = fm_domain(p)
  if d then fm_mem[d] = p end
  fm_dir_cache[p] = nil                     -- 进入即重新扫描 (实时)
  fm_owners[p] = nil
  fm_pending[p] = nil
  state("filemgr.path").set(p)
end

local function sh_q(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function fm_root_on() return host.get("filemgr_root") == "1" end

-- host 绝对路径 -> 容器内绝对路径 (容器根 = ubuntu_path; 绝对路径不依赖命令工作目录)
local function fm_to_container(p)
  local ub = host.ubuntu_path():gsub("/+$", "")
  if p == ub then return "/" end
  local prefix = ub .. "/"
  if p:sub(1, #prefix) == prefix then return "/" .. p:sub(#prefix) end
  return p
end

local function fm_parent(path)
  local p = tostring(path):gsub("/+$", "")
  local a = p:match("^(.*)/[^/]+$")
  if not a then return "/" end
  if a == "" then a = "/" end
  return a
end

-- 容器内以 root 身份 ls -la 一次, 解析每个条目所有者
local function fm_query_owners(path, cb)
  if fm_owners[path] then cb(fm_owners[path]); return end
  if fm_pending[path] then return end
  fm_pending[path] = true
  host.exec("ls -la " .. sh_q(fm_to_container(path)), function(res)
    fm_pending[path] = nil
    local map = {}
    if res and res.code == 0 and res.output then
      for line in tostring(res.output):gmatch("[^\r\n]+") do
        local f = {}
        for tok in line:gmatch("%S+") do f[#f + 1] = tok end
        if #f >= 9 and f[1] ~= "total" then
          map[table.concat(f, " ", 9)] = f[3]
        end
      end
    end
    fm_owners[path] = map
    cb(map)
  end)
end

fm_refresh_ui = function()
  state("filemgr.rev", 0).set(state("filemgr.rev", 0).get() + 1)
end

-- 手机目录 / root 目录切换:
--   单击(100ms 内无第二下) → 切到该域并回到上次所在位置 (记忆保留; 未进入过则域根);
--   双击(500ms 内两连点) → 退回该域首页 (域根), 并作废缓存强制重新加载目录。
local FM_SINGLE_MS = 150    -- 单击执行延迟 (左右切换响应速度)
local FM_DCLICK_MS = 500    -- 双击判定窗口
local function fm_nav_dir(p, key)
  local now = host.now_ms()
  local prev = fm_tap_hist[key]
  fm_tap_hist[key] = now
  local double = prev and (now - prev) < FM_DCLICK_MS
  if double then
    fm_tap_hist[key] = nil
    fm_dir_cache[p] = nil                   -- 作废列表缓存, 下次重建重新扫描
    fm_owners[p] = nil
    fm_pending[p] = nil
    fm_go(p)                                -- 双击 → 域首页
    fm_refresh_ui()                         -- 路径未变时也强制重建界面
    return
  end
  host.delay(FM_SINGLE_MS, function()       -- 单击 → 记忆位置
    local mark = fm_tap_hist[key]
    if not mark then return end             -- 已被双击取代 (点第二下时置 nil)
    local mem = fm_mem[key] or p
    local cur = state("filemgr.path", host.ubuntu_path() .. "/root").get()
    if cur ~= mem then fm_go(mem) end
  end)
end

-- Root 权限: 一键开启/关闭, 无需二次打开窗口
local function fm_root_toggle()
  local on = fm_root_on()
  host.set("filemgr_root", on and "0" or "1")
  fm_refresh_ui()
  host.toast(on and "已关闭 Root 删除模式" or "Root 删除模式已开启")
end

-- 删除一个条目: 容器内 root rm -rf 优先 (可删 root 所有文件), 失败回退 App 文件接口
local function fm_rm_any(path, isDir, cb)
  host.exec("rm -rf " .. sh_q(fm_to_container(path)), function(res)
    if res and res.code == 0 and not host.exists(path) then
      cb(true); return
    end
    if isDir then pcall(host.delete_dir, path) else pcall(host.delete_file, path) end
    cb(not host.exists(path))
  end)
end

-- 删除: 一律容器 root rm (无需开关), 失败回退 App 文件接口
local function fm_del(path, isDir, refresh)
  host.confirm("确定删除?\n\n" .. path, function(yes)
    if not yes then return end
    fm_rm_any(path, isDir, function(ok)
      if ok then host.toast("已删除") else host.toast("删除失败: 文件可能被占用或权限不足") end
      fm_dirty_all()
      refresh()
    end)
  end, { title = "删除文件", ok_text = "删除", cancel_text = "取消", danger = true })
end

-- ---------- 选择模式: 复制 / 剪切 / 粘贴 / 删除 / 重命名 ----------
local function fm_sel_count()
  local n = 0 for _ in pairs(fm_sel) do n = n + 1 end
  return n
end
local function fm_sel_list()
  local out = {}
  for p, isDir in pairs(fm_sel) do out[#out + 1] = { path = p, isDir = isDir } end
  return out
end
local function fm_clear_sel() for k in pairs(fm_sel) do fm_sel[k] = nil end end
local function fm_toggle_sel(p, isDir)
  if fm_sel[p] ~= nil then fm_sel[p] = nil else fm_sel[p] = isDir end
  fm_refresh_ui()
end

-- 复制/剪切到剪贴板, 退出选择模式 (粘贴按钮随后出现在顶栏)
-- 选中时即记录每项 isDir (来自 list_dir 条目, 权威), 粘贴时不再用 list_dir 重判
-- (list_dir 对文件路径返回空表, 会被误判成目录 → 兜底路径会 mkdirs 建出空文件夹)
local function fm_clip_set(mode)
  local items = fm_sel_list()
  if #items == 0 then host.toast("请先选择文件"); return end
  fm_clip = { mode = mode, items = items }
  fm_clear_sel()
  fm_selmode = false
  host.toast((mode == "copy" and "已复制 " or "已剪切 ") .. #items .. " 项, 可到目标目录粘贴")
  fm_refresh_ui()
end

-- 用 App 文件 API 递归复制 (设备路径可用, 手机存储无容器 mv 时的兜底)
local function fm_copy_rec(src, dst)
  host.mkdirs(dst)
  if not host.exists(dst) then return false end
  for _, e in ipairs(host.list_dir(src) or {}) do
    local n = tostring(e.name or "")
    if n ~= "." and n ~= ".." then
      local s, d = src .. "/" .. n, dst .. "/" .. n
      if e.isDir then
        if not fm_copy_rec(s, d) then return false end
      else
        local b = host.read_bytes(s)
        if not b then return false end
        host.write_bytes(d, b)
        if not host.exists(d) then return false end
      end
    end
  end
  return true
end

-- 文件级回退: 读-写目标, 剪切模式再删除源 (host 删除失败则容器 root rm 兜底)
local function fm_fallback_file(src, dst, copy_mode, cb)
  local b = host.read_bytes(src)
  if not b then cb(false); return end
  host.write_bytes(dst, b)
  if not host.exists(dst) then cb(false); return end
  if not copy_mode then
    pcall(host.delete_file, src)
    if host.exists(src) then
      host.exec("rm -f " .. sh_q(fm_to_container(src)), function(r)
        cb(not host.exists(src))
      end)
    else
      cb(true)
    end
  else
    cb(true)
  end
end

-- 移动/复制一个条目: 容器 cp/mv 优先; 失败回退 App 文件 API (读-写-删 / 递归)
-- copy_mode=true 复制(保留源), false 剪切/重命名
local function fm_move_any(src, dst, isDir, copy_mode, cb)
  local op = copy_mode and "cp -r" or "mv"
  host.exec(op .. " " .. sh_q(fm_to_container(src)) .. " " .. sh_q(fm_to_container(dst)), function(res)
    local done
    if copy_mode then
      done = res and res.code == 0 and host.exists(dst)
    else
      done = res and res.code == 0 and (not host.exists(src) or host.exists(dst))
    end
    if done then cb(true); return end
    if isDir then
      local ran, ok = pcall(fm_copy_rec, src, dst)
      if ran and ok and not copy_mode then ok = pcall(host.delete_dir, src) end
      cb(ran and ok)
    else
      fm_fallback_file(src, dst, copy_mode, cb)
    end
  end)
end

local function fm_paste_done(cut, failed, refresh)
  if cut then
    for _, it in ipairs(fm_clip.items) do fm_owners[it.path] = nil end
  end
  if failed == 0 then
    fm_clip = nil
    host.toast("粘贴完成")
  else
    host.toast(failed .. " 项失败")
  end
  fm_dirty_all()
  refresh()
end

-- 粘贴到当前目录
local function fm_paste(dest, refresh)
  if not fm_clip or #fm_clip.items == 0 then host.toast("剪贴板为空, 请先复制/剪切"); return end
  local cut = fm_clip.mode == "cut"
  local total = #fm_clip.items
  local n, failed = 0, 0
  for _, it in ipairs(fm_clip.items) do
    local src = it.path
    local base = tostring(src):match("([^/]+)/*$") or src
    local dst = dest .. "/" .. base
    if host.exists(dst) then
      failed = failed + 1
      n = n + 1
      if n >= total then fm_paste_done(cut, failed, refresh) end
    else
      fm_move_any(src, dst, it.isDir, not cut, function(ok)
        if not ok then failed = failed + 1 end
        n = n + 1
        if n >= total then fm_paste_done(cut, failed, refresh) end
      end)
    end
  end
end

-- 批量删除选中项
local function fm_delete_selected(refresh)
  local items = fm_sel_list()
  if #items == 0 then host.toast("请先选择文件"); return end
  local paths = {}
  for _, it in ipairs(items) do paths[#paths + 1] = it.path end
  host.confirm("确定删除选中的 " .. #items .. " 项?\n\n" .. table.concat(paths, "\n"), function(yes)
    if not yes then return end
    local total, n, failed = #items, 0, 0
    for _, it in ipairs(items) do
      fm_rm_any(it.path, it.isDir, function(ok)
        if ok then fm_owners[it.path] = nil else failed = failed + 1 end
        n = n + 1
        if n >= total then
          if failed == 0 then host.toast("已删除 " .. total .. " 项")
          else host.toast(failed .. " 项删除失败") end
          fm_clear_sel(); fm_selmode = false
          fm_dirty_all()
          refresh()
        end
      end)
    end
  end, { title = "删除选中文件", ok_text = "删除", cancel_text = "取消", danger = true })
end

-- 重命名选中项 (仅支持单选): 改名 = 同目录 mv
local function fm_rename_selected(refresh)
  local items = fm_sel_list()
  if #items ~= 1 then
    host.toast(#items == 0 and "请先选择一个文件" or "重命名仅支持单选, 请只选一项")
    return
  end
  local it = items[1]
  local parent = fm_parent(it.path)
  local old_name = it.path:match("([^/]+)/*$") or it.path
  host.input({ title = "重命名", hint = "新名称", default = old_name }, function(text)
    text = text and tostring(text):match("^%s*(.-)%s*$") or ""
    if text == "" then return end
    if text == old_name then host.toast("名称未变"); return end
    if text:find("[/%:%*%?\"<>|]") then host.toast("名称含非法字符"); return end
    local dst = parent .. "/" .. text
    if host.exists(dst) then host.toast("目标已存在"); return end
    fm_move_any(it.path, dst, it.isDir, false, function(ok)
      if ok then
        fm_owners[it.path] = nil
        fm_clear_sel(); fm_selmode = false
        host.toast("已重命名")
        fm_dirty_all()
        refresh()
      else
        host.toast("重命名失败")
      end
    end)
  end)
end

-- 新建文件夹: 容器 root mkdir 优先 (可建 root 目录), 失败回退 App 接口
local function fm_mkdir_any(path, cb)
  host.exec("mkdir -p " .. sh_q(fm_to_container(path)), function(res)
    if res and res.code == 0 and host.exists(path) then cb(true); return end
    pcall(host.mkdirs, path)
    cb(host.exists(path))
  end)
end

-- 新建文件夹 (在当前目录), 建完退出选择模式
local function fm_new_folder(path, refresh)
  host.input({ title = "新建文件夹", hint = "文件夹名称", default = "新建文件夹" }, function(text)
    text = text and tostring(text):match("^%s*(.-)%s*$") or ""
    if text == "" then return end
    if text:find("[/%:%*%?\"<>|]") then host.toast("名称含非法字符"); return end
    local dst = path .. "/" .. text
    if host.exists(dst) then host.toast("目标已存在"); return end
    fm_mkdir_any(dst, function(ok)
      if ok then
        fm_clear_sel(); fm_selmode = false
        host.toast("已创建文件夹")
        fm_dirty_all()
        refresh()
      else
        host.toast("创建失败")
      end
    end)
  end)
end

app.page("filemgr", function(ctx)
  local path = state("filemgr.path", host.ubuntu_path() .. "/root").get()
  local rev = state("filemgr.rev", 0)
  rev.get()

  local function refresh() rev.set(rev.get() + 1) end
  local function go(p) fm_go(p) end

  -- 目录内容签名: 轮询比对用, 内容变化才重建界面 (无变化不重绘, 避免闪烁)
  local function dir_sig(es)
    local parts = {}
    for _, e in ipairs(es or {}) do
      parts[#parts + 1] = tostring(e.name or "") .. (e.isDir and "/" or "")
    end
    return table.concat(parts, "\n")
  end

  -- 实时刷新: 轮询当前目录, 列表内容有变化才重建界面
  if fm_poll_timer then host.clear_interval(fm_poll_timer); fm_poll_timer = nil end
  fm_poll_timer = host.interval(1500, function()
    local cur = state("filemgr.path", "").get()
    -- 未授权手机存储时不触碰共享目录 (避免轮询反复触发授权弹窗)
    if fm_need_grant(cur) then
      if cur ~= fm_poll_path then
        fm_poll_path, fm_poll_sig = cur, nil
      end
      return
    end
    local es = host.list_dir(cur)
    local sig = dir_sig(es)
    if cur ~= fm_poll_path or sig ~= fm_poll_sig then
      fm_poll_path, fm_poll_sig = cur, sig
      fm_dir_cache[cur] = es or false       -- 同步最新列表到缓存, 重建时直接用
      fm_refresh_ui()
    end
  end)

  -- 进入/重建文件页时强制重新扫描当前目录, 不沿用旧缓存 (立即加载最新目录)
  local need_perm = fm_need_grant(path)
  local entries = false
  if not need_perm then
    entries = host.list_dir(path) or false
    fm_dir_cache[path] = entries
    fm_poll_path, fm_poll_sig = path, dir_sig(entries)
    if entries == false then entries = nil end
  else
    fm_dir_cache[path] = false
    fm_poll_path, fm_poll_sig = path, nil
  end
  local owner_map = fm_owners[path]
  if not need_perm and not owner_map and not fm_pending[path] then
    fm_query_owners(path, function(m) if m then refresh() end end)
  end

  local selmode = fm_selmode
  local selcount = fm_sel_count()

  -- 透明气泡按键 (透明底黑字胶囊)
  local function pill(label, onTap, opts)
    opts = opts or {}
    opts.variant = "filled"
    opts.color = "transparent"
    opts.style = { color = "#000000" }
    return button(label, onTap, opts)
  end

  -- 底部操作区
  local controls
  if selmode then
    controls = column({
      spacer(6),
      wrap({
        chip("已选 " .. selcount .. " 项", { color = "primary" }),
        pill("全选", function()
          for _, e in ipairs(entries) do
            local n = tostring(e.name or "")
            if n ~= "." and n ~= ".." then fm_sel[e.path] = e.isDir end
          end
          fm_refresh_ui()
        end),
        row({
          pill("复制", function() fm_clip_set("copy") end, { icon = "content_copy" }),
          pill("剪切", function() fm_clip_set("cut") end, { icon = "content_cut" }),
        }, { gap = 8 }),
        pill("重命名", function() fm_rename_selected(refresh) end, { icon = "drive_file_rename_outline" }),
        pill("新建文件夹", function() fm_new_folder(path, refresh) end, { icon = "create_new_folder_outlined" }),
        pill("删除", function() fm_delete_selected(refresh) end, { icon = "delete_outline" }),
      }, { spacing = 8, runSpacing = 8 }),
      spacer(8),
      row({
        text("大型文件请用MT文件管理器或者手机自带文件管理器", { size = 10, color = "#9A9A9A" }),
        button("取消", function()
          fm_clip = nil
          fm_clear_sel(); fm_selmode = false; fm_refresh_ui()
        end, { variant = "text", icon = "undo" }),
        button("完成", function()
          fm_clear_sel(); fm_selmode = false; fm_refresh_ui()
        end, { variant = "text" }),
      }, { main = "end", gap = 8 }),
      spacer(8),
      divider(),
    })
  else
    -- 黑色气泡按钮 (默认按键大小与字体), 同一排等宽
    local function nav_btn(label, ic, onTap)
      return expanded(pill(label, onTap))
    end
    local nav_btns = {
      nav_btn("手机", "phone_android", function()
        local phone = host.storage_path()
        if fm_storage_granted() then
          fm_nav_dir(phone, "phone")
        else
          fm_request_storage(function(granted)
            if granted then
              fm_dirty_all()
              fm_nav_dir(phone, "phone")
              fm_refresh_ui()
            else
              host.toast("未授予存储权限")
            end
          end)
        end
      end),
      spacer(4),
      nav_btn("root", "folder_special", function() fm_nav_dir(host.ubuntu_path() .. "/root", "root") end),
      spacer(4),
      nav_btn("多选", "checklist", function() fm_selmode = true; fm_refresh_ui() end),
      spacer(4),
      nav_btn("上级", "arrow_upward", function()
        local p = fm_parent(path)
        if p ~= path then go(p) end
      end),
    }
    if fm_clip then
      nav_btns[#nav_btns + 1] = spacer(4)
      nav_btns[#nav_btns + 1] = nav_btn("粘贴", "content_paste_outlined", function()
        fm_paste(path, refresh)
      end)
    end
    controls = column({
      row(nav_btns, { cross = "center", padding = { h = 6 } }),
      spacer(8),
      divider(),
    })
  end

  -- 列表
  local body = {}
  if need_perm then
    body[#body + 1] = padding(column({
      text("需要手机存储访问权限", { size = 16, weight = "bold", color = "#E8E8E8" }),
      spacer(4),
      text("授权后返回会自动刷新目录；未授权不会反复弹窗。", { size = 12, color = "#9A9A9A", align = "center" }),
      spacer(12),
      button("授予存储权限", function()
        fm_request_storage(function(granted)
          if granted then
            fm_dirty_all()
            fm_refresh_ui()
          else
            host.toast("未授予存储权限")
          end
        end)
      end, { icon = "lock_open", variant = "tonal" }),
    }, { cross = "center", gap = 4 }), 24)
  elseif not entries or #entries == 0 then
    body[#body + 1] = padding(text("目录为空或无法访问", { color = "#D6D6D6" }), 8)
  else
    table.sort(entries, function(a, b)
      if a.isDir ~= b.isDir then return a.isDir end
      local na, nb = tostring(a.name or ""):lower(), tostring(b.name or ""):lower()
      return na < nb
    end)
    for _, e in ipairs(entries) do
      local name = tostring(e.name or "")
      if name ~= "." and name ~= ".." then
        local full = e.path or (path .. "/" .. name)
        local isDir = e.isDir
        local owner = owner_map and owner_map[name]
        local isRoot = owner == "root"
        local selected = fm_sel[full] ~= nil
        local icon_name = isDir and "folder" or (isRoot and "lock" or "insert_drive_file")
        local icon_color = isDir and "primary" or (isRoot and "red" or "#B5B5B5")
        local subtitle = (isDir and "文件夹" or "文件") .. (owner and (" · 所有者 " .. owner) or "")
        local trailing
        if selmode then
          trailing = isRoot and chip("root", { color = "red" }) or nil
        else
          trailing = row({
            isRoot and chip("root", { color = "red" }) or nil,
            iconbutton("delete_outline", function() fm_del(full, isDir, refresh) end,
              { tooltip = "删除", color = "error" }),
          }, { gap = 8 })
        end
        local row_children = {
          icon(icon_name, { color = icon_color }),
        }
        if selmode then
          row_children[#row_children + 1] = spacer(8)
          row_children[#row_children + 1] = icon(selected and "check_box" or "check_box_outline_blank",
            { color = selected and "primary" or "#B5B5B5" })
        end
        row_children[#row_children + 1] = spacer(12)
        row_children[#row_children + 1] = expanded(column({
          text(name, { size = 15, color = "#E8E8E8" }),
          text(subtitle, { size = 12, color = "#9A9A9A" }),
        }, { cross = "start" }))
        row_children[#row_children + 1] = trailing
        body[#body + 1] = inkwell(
          row(row_children, { cross = "center", padding = { h = 16, v = 12 } }),
          { onTap = function()
            if selmode then
              fm_toggle_sel(full, isDir)
            elseif isDir then
              go(full)
            end
          end }
        )
      end
    end
  end

  -- 黑色背景罩: 文件页固定浓度, 不再跟随终端遮罩; 文字用浅色保证可读
  local overlay_bg = "#66000000"
  return column({
    padding(row({
      icon("folder", { color = "primary" }),
      spacer(6),
      expanded(text(fm_to_container(path), { size = 15, color = "#E8E8E8", maxLines = 1, ellipsis = true })),
    }, { cross = "center" }), { top = 8, bottom = 4 }),
    divider(),
    expanded(scroll({ column(body) }, { style = { bg = overlay_bg } })),
    divider(),
    padding(controls, { top = 8, bottom = 8 }),
  }, { fill = true, style = { bg = overlay_bg } })
end)

-- ============================================================
-- AstrBot WebUI 重置初始密码
-- 原理 (对应 AstrBot 的 auth_password.py / password_state.py):
--   - 登录校验优先使用 dashboard.pbkdf2_password; 该字段无效时
--     回退校验 dashboard.password (32 位 MD5)。
--   - 首次部署的随机初始密码只存哈希、无法还原; 忘记时用本功能
--     直接写入一个可用的新密码。
--   - 重置 = 把新口令的 MD5 写入 password 并清空 pbkdf2_password,
--     AstrBot 下次启动即走 MD5 校验路径; 登录后在 WebUI 改密会自动升级回 PBKDF2。
-- ============================================================
local function pwd_config_path()
  return host.ubuntu_path() .. "/root/AstrBot/data/cmd_config.json"
end

local function pwd_read_cfg()
  local t = host.read_file(pwd_config_path())
  if not t then return nil end
  local ok, cfg = pcall(json.decode, t)
  if ok and type(cfg) == "table" and type(cfg.dashboard) == "table" then return cfg end
  return nil
end

local function pwd_pick(s)
  local i = math.random(#s)
  return s:sub(i, i)
end

-- 生成满足复杂度的密码 (≥8 位, 同时含大写/小写/数字; 排除易混淆字符)
local function pwd_generate(n)
  n = n or 16
  local pools = { "ABCDEFGHJKLMNPQRSTUVWXYZ", "abcdefghijkmnpqrstuvwxyz", "23456789" }
  local all = table.concat(pools)
  local chars = {}
  for _, p in ipairs(pools) do chars[#chars + 1] = pwd_pick(p) end
  while #chars < n do chars[#chars + 1] = pwd_pick(all) end
  for i = #chars, 2, -1 do
    local j = math.random(i)
    chars[i], chars[j] = chars[j], chars[i]
  end
  return table.concat(chars)
end

local function pwd_valid(p)
  if type(p) ~= "string" or #p < 8 then return false end
  return (p:find("[A-Z]") and p:find("[a-z]") and p:find("%d")) ~= nil
end

math.randomseed(os.time() + math.floor((os.clock() % 1) * 1000000))

-- 重置初始密码: 预填随机新密码 (可手动改), 校验复杂度后写入配置。
reset_password = function()
  local cfg = pwd_read_cfg()
  if not cfg then
    host.toast("读取 AstrBot 配置失败 (未安装或文件损坏)")
    return
  end
  local input = pwd_generate(16)
  host.dialog({
    title = "重置初始密码",
    build = function()
      return column({
        text("用户名: " .. tostring(cfg.dashboard.username or "astrbot"),
          { size = 16, color = "onSurface" }),
        spacer(8),
        textfield({
          label = "新密码 (可自行修改)",
          hint = "8 位, 需含大写字母、小写字母、数字",
          value = input,
          onChanged = function(v) input = v end,
        }),
        spacer(4),
        markdown(
          "- 密码至少 **8 位**, 必须同时包含**大写字母、小写字母和数字**\n" ..
          "- 请先**停止 AstrBot** 再确认, 避免被运行中的进程回写覆盖\n" ..
          "- 写入后需**重启 AstrBot** 才生效"),
      }, { gap = 6 })
    end,
    actions = {
      { label = "取消", variant = "text" },
      { label = "确认重置", variant = "filled", danger = true, onTap = function()
        if not pwd_valid(input) then
          host.toast("密码需至少 8 位且同时包含大写字母、小写字母和数字")
          return
        end
        local fresh = pwd_read_cfg()
        if not fresh then host.toast("读取配置失败"); return end
        fresh.dashboard.password = host.hash("md5", input)
        fresh.dashboard.pbkdf2_password = ""
        fresh.dashboard.password_storage_upgraded = false
        fresh.dashboard.password_change_required = false
        host.write_file(pwd_config_path(), json.encode(fresh))
        local check = pwd_read_cfg()
        if check and check.dashboard.password == host.hash("md5", input) then
          host.close_dialog()
          host.toast("密码已写入, 请停止 AstrBot 后重启生效")
          host.log("密码管理: 已重置 WebUI 密码")
        else
          host.error("密码管理: 配置写入校验失败")
          host.toast("写入失败, 请查看日志或检查磁盘空间")
        end
      end },
    },
  })
end

-- 重置初始密码入口在主页「AstrBot」卡片右上角的钥匙按钮 (见 quick_start_card)

-- ============================================================
-- 小工具
-- ============================================================
local function chip_status(ok)
  return chip(ok and "已安装" or "未安装", { color = ok and "green" or "onSurface" })
end
-- ============================================================
-- 动态加载槽位: 按需 loadlua 一个独立模块, 用完卸载 (不常驻/不污染主脚本)
-- 模块级 upvalue, 跨页面重建持久; 生命周期靠 lifecycle 的 onHide/onShow 接到模块 pause/resume
-- ============================================================
local DYN_APPS = {
  { label = "时钟",       icon = "schedule",      path = SCRIPTS .. "/apps/clock.lua" },
  { label = "调色板",     icon = "palette",       path = SCRIPTS .. "/apps/palette.lua" },
  { label = "算力·切走停", icon = "layers_clear",  path = SCRIPTS .. "/apps/compute.lua" },
  { label = "算力·后台续", icon = "bolt",          path = SCRIPTS .. "/apps/compute_bg.lua" },
}
local dyn_current, dyn_paused = nil, false

local function dyn_unload()
  if dyn_current and dyn_current.dispose then pcall(dyn_current.dispose) end
  dyn_current, dyn_paused = nil, false
end
local function dyn_load(path)
  dyn_unload()
  dyn_current = loadlua(path)
end
local function dyn_hide()   -- 不可见: 仅 unload="hidden" 的模块暂停; "back" 的继续跑
  if dyn_current and dyn_current.unload == "hidden" and dyn_current.pause and not dyn_paused then
    pcall(dyn_current.pause); dyn_paused = true
  end
end
local function dyn_show()   -- 回到可见: 恢复被暂停的模块
  if dyn_current and dyn_paused and dyn_current.resume then
    pcall(dyn_current.resume); dyn_paused = false
  end
end

-- 文件查看器: .md 渲染为 Markdown, 其它按纯文本; 完整内容 (超大才截断), 可滚动。
local function open_file_viewer(name, path)
  local body = host.read_file(path)
  if not body then host.toast("无法读取 (可能是二进制文件)"); return end
  if #body > 100000 then body = body:sub(1, 100000) .. "\n\n…(文件过大, 已截断)" end
  local is_md = tostring(name):lower():match("%.md$") ~= nil
  host.dialog({
    title = tostring(name),
    build = function()
      return box({ height = 230, child = scroll({
        is_md and markdown(body) or text(body, { size = 12 }),
      }) })
    end,
    actions = { { label = "关闭", variant = "text" } },
  })
end

-- 顶栏按钮说明: 图标 + 功能文字 (row 里长文本用 expanded 防溢出)
local function btn_desc(iconName, desc)
  return row({
    icon(iconName, { size = 24, color = "primary" }),
    spacer(12),
    expanded(text(desc, { size = 13 })),
  }, { cross = "center" })
end

-- ============================================================
-- 画廊 gallery: UI 组件展示 (页内多标签)
-- ============================================================
-- ============================================================
-- 画廊 gallery: UI 组件展示 (页内多标签)
-- ============================================================
-- 打字机: UTF-8 逐字循环输出 (reactive 刷新, 只重绘这一个文本, 不重建整页)
local TYPER_LINES = {
  "欢迎来到 Sandbox",
  "用纯 Lua 声明式定义界面",
  "reactive 让文本逐字刷新, 不重建整页",
}
local function utf8_chars(s)
  local t = {}
  for c in s:gmatch("[\1-\127\194-\244][\128-\191]*") do t[#t + 1] = c end
  return t
end
local typer_timer, typer_line, typer_n = nil, 1, 0
local function typer_tick()
  local chars = utf8_chars(TYPER_LINES[typer_line])
  typer_n = typer_n + 1
  if typer_n > #chars + 8 then          -- 打完停留几拍 → 切下一句
    typer_n = 0
    typer_line = typer_line % #TYPER_LINES + 1
    return
  end
  local k = math.min(typer_n, #chars)
  reactive("gallery.typer").set(table.concat(chars, "", 1, k) .. (typer_n <= #chars and " ▌" or ""))
end
local function typer_start() if not typer_timer then typer_timer = host.interval(130, typer_tick) end end
local function typer_stop() if typer_timer then host.clear_interval(typer_timer); typer_timer = nil end end

local function swatch(name, color)
  return column({
    box({ width = 50, height = 50, child = center(icon(name, { size = 24, color = "white" })),
      style = { bg = color, radius = 15, shadow = { color = "#33000000", blur = 8, dy = 3 } } }),
    spacer(5),
    text(name, { size = 10, color = "onSurface" }),
  }, { cross = "center" })
end

local function gallery_basic()
  reactive("gallery.typer", "")
  typer_start()
  return column({
    card("打字机 · reactive 逐字刷新", {
      box({ height = 32, child = align(text("", { bind = "gallery.typer", size = 18, weight = "bold", color = "primary" }), "centerLeft") }),
      text("host.interval + reactive 循环输出, 只重绘这一行文本。", { size = 12, color = "onSurface" }),
    }),
    card("排版层级", {
      text("Display 大标题", { size = 30, weight = "bold" }),
      spacer(4),
      text("Section · 小节标题", { size = 18, weight = "bold", color = "primary" }),
      spacer(8),
      text("正文段落:界面就是组件树,每个组件是一个普通 Lua 表,可自由拼接、按条件生成。",
        { size = 14 }),
      spacer(6),
      text("Caption · 辅助说明文字", { size = 12, color = "onSurface" }),
    }),
    card("富文本混排", {
      richtext({
        { text = "同一行内支持 " },
        { text = "加粗", weight = "bold" },
        { text = "、" },
        { text = "彩色", color = "primary", weight = "bold" },
        { text = "、" },
        { text = "下划线", underline = true },
        { text = "、" },
        { text = "斜体", italic = true, color = "teal" },
        { text = " 自由组合。" },
      }),
    }),
    card("图标", {
      wrap({
        swatch("favorite", "red"),
        swatch("bolt", "amber"),
        swatch("rocket_launch", "indigo"),
        swatch("eco", "green"),
        swatch("cloud", "teal"),
        swatch("palette", "purple"),
      }, { spacing = 16, runSpacing = 14 }),
    }),
    card("头像 / 标签 / 角标", {
      row({
        avatar({ icon = "person", color = "indigo" }),
        spacer(10),
        avatar({ text = "AI", color = "teal" }),
        spacer(16),
        badge(icon("notifications_outlined", { size = 28 }), { label = "9", color = "red" }),
        spacer(16),
        chip("标签", { color = "primary" }),
        spacer(8),
        chip("完成", { color = "green" }),
      }, { cross = "center" }),
    }),
    card("进度", {
      row({ spinner({ size = 22 }), spacer(12), expanded(text("环形加载(不确定)")) }, { cross = "center" }),
      spacer(14),
      row({ expanded(text("下载", { size = 13 })), text("35%", { size = 13, color = "onSurface" }) }),
      spacer(5),
      progress(0.35),
      spacer(12),
      row({ expanded(text("完成", { size = 13 })), text("70%", { size = 13, color = "onSurface" }) }),
      spacer(5),
      progress(0.7, { color = "green" }),
    }),
  }, { gap = 12 })
end

local function gallery_interactive()
  local sw    = state("g.switch", true)
  local ck    = state("g.check", false)
  local sld   = state("g.slider", 40)
  local seg   = state("g.seg", "b")
  local sel   = state("g.select", "cn")
  local rad   = state("g.radio", "a")
  local echo  = state("g.text", "")
  return column({
    card("按钮", {
      wrap({
        button("Filled", function() host.toast("filled") end),
        button("Tonal", function() host.toast("tonal") end, { variant = "tonal" }),
        button("Outlined", function() host.toast("outlined") end, { variant = "outlined" }),
        button("Text", function() host.toast("text") end, { variant = "text" }),
      }, { spacing = 8, runSpacing = 8 }),
      spacer(8),
      row({
        button("发送", function() host.toast("发送") end, { icon = "send" }),
        spacer(8),
        button("删除", function() host.toast("删除") end, { icon = "delete", danger = true }),
        spacer(8),
        iconbutton("thumb_up", function() host.toast("赞") end, { tooltip = "点赞" }),
      }, { cross = "center" }),
    }),
    card("开关 / 复选 / 单选", {
      toggle({ title = "启用通知", value = sw.get(), onChanged = function(v) sw.set(v) end }),
      checkbox({ title = "记住我", value = ck.get(), onChanged = function(v) ck.set(v) end }),
      radio({ title = "主题", value = rad.get(), axis = "row",
        options = { { label = "浅色", value = "a" }, { label = "深色", value = "b" }, { label = "跟随", value = "c" } },
        onChanged = function(v) rad.set(v) end }),
    }),
    card("滑块 / 分段 / 下拉", {
      text("音量: " .. tostring(math.floor(sld.get()))),
      slider({ value = sld.get(), min = 0, max = 100, onChanged = function(v) sld.set(v) end }),
      spacer(6),
      segmented({ value = seg.get(),
        options = { { label = "日", value = "a" }, { label = "周", value = "b" }, { label = "月", value = "c" } },
        onChanged = function(v) seg.set(v) end }),
      spacer(10),
      select({ title = "语言", value = sel.get(),
        options = { { label = "简体中文", value = "cn" }, { label = "English", value = "en" }, { label = "日本語", value = "jp" } },
        onChanged = function(v) sel.set(v) end }),
    }),
    card("输入框", {
      textfield({ label = "说点什么", hint = "输入后回显", value = echo.get(),
        onChanged = function(v) echo.set(v) end }),
      spacer(6),
      text(echo.get() == "" and "(尚未输入)" or ("你输入了: " .. echo.get()), { color = "onSurface" }),
    }),
  }, { gap = 12 })
end

local function gallery_layout()
  local boxes = {}
  local palette = { "red", "orange", "amber", "green", "teal", "blue", "indigo", "purple" }
  for i, c in ipairs(palette) do
    boxes[i] = box({ height = 54, child = center(text(c, { color = "white", size = 11 })),
      style = { bg = c, radius = 10 } })
  end
  return column({
    card("网格 grid", {
      grid(boxes, { columns = 4, gap = 8, ratio = 1.2 }),
    }),
    card("流式 wrap", {
      wrap((function()
        local t = {}
        for _, s in ipairs({ "Lua", "Flutter", "love2d", "SQLite", "HTTP", "WebSocket", "Agent", "Sandbox" }) do
          t[#t + 1] = chip(s, { color = "primary" })
        end
        return t
      end)(), { spacing = 8, runSpacing = 8 }),
    }),
    expansion("可展开面板 expansion", {
      text("expansion 里可以放任意内容,点标题展开/收起。"),
      spacer(6),
      tile("子项 A", { icon = "circle", subtitle = "说明" }),
      tile("子项 B", { icon = "circle", subtitle = "说明" }),
    }, { icon = "expand_more" }),
    card("数据表 datatable", {
      datatable({
        headers = { "组件", "用途" },
        rows = {
          { "card", "毛玻璃卡片" },
          { "grid", "网格布局" },
          { "list", "虚拟化列表" },
          { "tabs", "页内多标签" },
        },
      }),
    }),
  }, { gap = 12 })
end

local function gallery_feedback()
  return column({
    card("轻提示 / 对话框", {
      wrap({
        button("Toast", function() host.toast("这是一条 toast") end, { variant = "tonal" }),
        button("确认框", function()
          host.confirm("确定执行该操作?", function(yes) host.toast(yes and "已确认" or "已取消") end,
            { title = "请确认", ok_text = "执行" })
        end, { variant = "tonal" }),
        button("输入框", function()
          host.input({ title = "输入名称", hint = "在此输入", default = "" },
            function(t) if t then host.toast("你输入: " .. t) end end)
        end, { variant = "tonal" }),
      }, { spacing = 8, runSpacing = 8 }),
    }),
    card("自定义对话框 / 底部菜单", {
      wrap({
        button("Dialog", function()
          host.dialog({
            title = "自定义对话框",
            build = function() return column({ text("对话框内容可放任意组件:"), spacer(6), progress(0.6) }) end,
            actions = {
              { label = "取消", variant = "text" },
              { label = "好的", variant = "filled", onTap = function() host.toast("ok") end },
            },
          })
        end, { variant = "tonal" }),
        button("Sheet", function()
          host.sheet({ title = "更多操作", items = {
            { label = "分享", icon = "share", onTap = function() host.toast("分享") end },
            { label = "编辑", icon = "edit", onTap = function() host.toast("编辑") end },
            { label = "删除", icon = "delete", danger = true, onTap = function() host.toast("删除") end },
          } })
        end, { variant = "tonal" }),
      }, { spacing = 8, runSpacing = 8 }),
    }),
    card("系统通知", {
      text("推送到状态栏, 点击可拉起 App。", { size = 13, color = "onSurface" }),
      spacer(8),
      button("发送通知", function()
        host.notify{ title = "Sandbox", body = "这是一条来自 Lua 的通知 · " .. os.date("%H:%M:%S") }
        host.toast("已发送到状态栏")
      end, { icon = "notifications_active_outlined" }),
    }),
  }, { gap = 12 })
end

app.page("gallery", function()
  local t = state("gallery.tab", 1)
  local dynrev = state("gallery.dynrev", 0)   -- 触发动态槽位重建
  local function refresh() dynrev.set(dynrev.get() + 1) end

  local dyn_content
  if dyn_current and dyn_current.build then
    dyn_content = column({
      row({
        button("返回", function() dyn_unload(); refresh() end, { variant = "text", icon = "arrow_back" }),
        spacer(8),
        expanded(text(dyn_current.title or "动态应用", { weight = "bold" })),
        chip(dyn_current.unload == "back" and "后台续跑" or "切走即停",
          { color = dyn_current.unload == "back" and "secondary" or "primary" }),
      }, { cross = "center" }),
      divider(),
      box({ height = 300, child = dyn_current.build() }),
    }, { gap = 8 })
  else
    local tiles = {}
    for _, a in ipairs(DYN_APPS) do
      tiles[#tiles + 1] = tile(a.label, {
        icon = a.icon, subtitle = a.path:match("[^/]+$"),
        trailing = icon("chevron_right", { color = "onSurface" }),
        onTap = function() dyn_load(a.path); refresh() end,
      })
    end
    dyn_content = column({
      card({
        text("动态加载 loadlua", { weight = "bold" }),
        text("按需加载独立 .lua 模块, 用完卸载: 不常驻内存、不污染主脚本。切走标签会依模块声明暂停或续跑。",
          { size = 12, color = "onSurface" }),
      }),
      card(tiles),
    }, { gap = 12 })
  end

  return tabs({
    active = t.get(),
    onSelect = function(i) t.set(i) end,
    items = {
      { title = "基础", icon = "text_fields",
        content = lifecycle({ child = gallery_basic(), onShow = typer_start, onHide = typer_stop }) },
      { title = "交互", icon = "touch_app",       content = gallery_interactive() },
      { title = "布局", icon = "dashboard",       content = gallery_layout() },
      { title = "反馈", icon = "notifications",   content = gallery_feedback() },
      { title = "动态", icon = "dashboard_customize_outlined",
        content = lifecycle({ child = dyn_content, onHide = dyn_hide, onShow = dyn_show }) },
    },
  })
end)

-- ============================================================
-- 网络 network: HTTP / WebSocket / 通知 / 工具箱
-- ============================================================
-- ============================================================
-- 网络 network: HTTP / WebSocket / 通知 / 工具箱
-- ============================================================
local ws_handle = nil

app.page("network", function()
  local url = state("net.url", "https://www.baidu.com")
  local wsurl = state("net.wsurl", (host.ws_echo_url and host.ws_echo_url()) or "wss://echo.websocket.events")
  local wsin = state("net.wsin", "hello sandbox")
  local tin  = state("net.toolin", "sandbox")

  reactive("net.http", "点「发送」发起 GET 请求")
  reactive("net.ws", "(未连接)")
  reactive("net.wsstate", "未连接")

  local function do_http()
    reactive("net.http").set("请求中…")
    host.http{
      url = url.get(), method = "GET", timeout = 20,
      on_done = function(res)
        local b = tostring(res.body or "")
        if #b > 600 then b = b:sub(1, 600) .. "\n…(已截断)" end
        reactive("net.http").set("HTTP " .. tostring(res.status) .. "\n" .. b)
      end,
      on_error = function(err) reactive("net.http").set("错误: " .. tostring(err)) end,
    }
  end

  local function ws_connect()
    if ws_handle then pcall(function() ws_handle:close() end); ws_handle = nil end
    reactive("net.ws").set("")
    reactive("net.wsstate").set("连接中…")
    ws_handle = host.websocket{
      url = wsurl.get(),
      on_open = function() reactive("net.wsstate").set("已连接") end,
      on_message = function(data) reactive("net.ws").set(tostring(data)) end,
      on_close = function() reactive("net.wsstate").set("已关闭") end,
      on_error = function(e) reactive("net.wsstate").set("错误: " .. tostring(e)) end,
    }
  end

  local tool = tin.get()
  return {
    card("HTTP 请求", {
      textfield({ label = "URL", value = url.get(), onChanged = function(v) url.set(v) end }),
      spacer(8),
      row({
        button("发送 GET", do_http, { icon = "download" }),
        spacer(8),
        button("清空", function() reactive("net.http").set("") end, { variant = "text" }),
      }),
      spacer(10),
      box({ height = 180, child = scroll({ text("", { bind = "net.http", size = 12 }) }),
        style = { bg = "#11000000", radius = 10, padding = 10 } }),
    }),
    card("WebSocket (echo 回声)", {
      row({ icon("bolt", { color = "teal" }), spacer(6),
        expanded(text("", { bind = "net.wsstate", color = "onSurface" })) }, { cross = "center" }),
      spacer(8),
      textfield({ label = "服务地址 (wss://)", value = wsurl.get(), onChanged = function(v) wsurl.set(v) end }),
      spacer(8),
      textfield({ label = "发送内容", value = wsin.get(), onChanged = function(v) wsin.set(v) end }),
      spacer(8),
      wrap({
        button("连接", ws_connect, { variant = "tonal", icon = "link" }),
        button("发送", function()
          if ws_handle then ws_handle:send(wsin.get()) else host.toast("请先连接") end
        end, { icon = "send" }),
        button("断开", function()
          if ws_handle then ws_handle:close(); ws_handle = nil end
        end, { variant = "text" }),
      }, { spacing = 8, runSpacing = 8 }),
      spacer(10),
      text("收到: ", { size = 12, color = "onSurface" }),
      text("", { bind = "net.ws" }),
      spacer(6),
      text("默认已指向 App 内置的本地回声服务器 (ws://127.0.0.1), 无需外网即可连通。",
        { size = 11, color = "onSurface" }),
    }),
    card("工具箱 (哈希 / 编码)", {
      textfield({ label = "输入文本", value = tool, onChanged = function(v) tin.set(v) end }),
      spacer(8),
      datatable({
        headers = { "算法", "结果" },
        rows = {
          { "md5",    host.md5(tool) },
          { "sha256", (host.sha256(tool)):sub(1, 32) .. "…" },
          { "base64", host.base64_encode(tool) },
          { "uuid",   host.uuid() },
        },
      }),
    }),
  }
end)

-- ============================================================
-- 游戏 games: love2d 画布 + 生命周期演示
-- ============================================================
app.page("games", function()
  local t = state("games.tab", 1)
  reactive("game.score", "0")
  return tabs({
    active = t.get(),
    keepalive = false,   -- 切走标签即卸载子树 (love{keepalive=false} 的游戏会真正销毁进程)
    onSelect = function(i) t.set(i) end,
    items = {
      {
        title = "俄罗斯方块", icon = "grid_view",
        -- 固定在第一个标签 (默认进入游戏页即显示); 无提示卡片, 计分与暂停键都在画布内。
        -- id 4 只归本游戏独占。
        -- keepalive=true: 切到其它标签/页面后进程保留 (只挂起), 回来直接恢复, 不重新冷启动。
        -- prewarm=true: 应用启动后先静默预热游戏进程, 首次打开游戏页免去冷启动等待。
        content = love{
          id = 4, game = SCRIPTS .. "/games/tetris", keepalive = true, prewarm = true,
        },
      },
      {
        title = "跑酷", icon = "directions_run",
        content = column({
          card({
            row({
              expanded(column({
                text("点击屏幕跳跃 · keepalive=false", { weight = "bold" }),
                text("切到其它标签 → 进程销毁, 回来全新开始。", { size = 12, color = "onSurface" }),
              })),
              text("得分", { size = 13, color = "onSurface" }),
              spacer(6),
              text("", { bind = "game.score", size = 22, weight = "bold", color = "primary" }),
            }, { cross = "center" }),
          }),
          love{
            id = 1, game = SCRIPTS .. "/games/runner", height = 320, keepalive = false,
            onEvent = function(msg)
              if type(msg) == "table" then
                local v = (msg.data and msg.data.value) or msg.value or (msg.data and msg.data.score) or msg.score
                if type(v) == "number" then reactive("game.score").set(tostring(math.floor(v))) end
              end
            end,
          },
          button("重开", function() love.send(1, "reset") end, { icon = "refresh", variant = "tonal" }),
        }, { gap = 10 }),
      },
      {
        title = "横屏", icon = "screen_rotation",
        content = (function()
          local dir = state("games.rot", "cw")
          return column({
            card({
              row({
                expanded(column({
                  text("横屏渲染 · rotate", { weight = "bold" }),
                  text("主框架仍竖屏; 引擎按横屏渲染、触摸同步换算, 把手机转 90° 即可正立游玩。",
                    { size = 12, color = "onSurface" }),
                })),
                spacer(8),
                segmented({
                  value = dir.get(),
                  options = { { label = "顺时针", value = "cw" }, { label = "逆时针", value = "ccw" } },
                  onChanged = function(v) dir.set(v) end,
                }),
              }, { cross = "center" }),
            }),
            expanded(love{ id = 2, game = SCRIPTS .. "/games/bounce", rotate = dir.get(), keepalive = false }),
          }, { fill = true, gap = 10 })
        end)(),
      },
      {
        title = "多指", icon = "touch_app",
        content = column({
          card({ text("多点触摸测试", { weight = "bold" }),
            text("多个手指同时触摸, 每个手指显示不同颜色的圆圈。", { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 6, game = SCRIPTS .. "/games/multitouch", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "物理", icon = "science",
        content = column({
          card({ text("Box2D 物理引擎测试", { weight = "bold" }),
            text("点击屏幕生成小球, 受重力下落, 相互碰撞。", { size = 12, color = "onSurface" }) }),
          -- 与「多指」共用 id 6: 两者都是 keepalive=false, tabs keepalive=false 保证切走即销毁进程
          expanded(love{ id = 6, game = SCRIPTS .. "/games/physics", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "诊断", icon = "bug_report",
        content = column({
          card({ text("引擎能力全面验证", { weight = "bold" }),
            text("测试图形/音频/文件系统/物理/数学/图像/字体等模块。", { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 5, game = SCRIPTS .. "/games/syscheck", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "输入", icon = "keyboard",
        content = column({
          card({ text("文字输入测试", { weight = "bold" }),
            text("在画布上聚焦后直接用键盘/输入法打字，实时回显 + 事件记录。", { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 8, game = SCRIPTS .. "/games/text_input", keepalive = false, ime = true }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "线程", icon = "memory",
        content = column({
          card({ text("多线程测试", { weight = "bold" }),
            text("3 个 worker 线程并行: 计数器、素数搜索、斐波那契。通过 Channel 把结果推回主线程实时显示。",
              { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 9, game = SCRIPTS .. "/games/thread_demo", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "传感器", icon = "sensors",
        content = column({
          card({ text("传感器测试", { weight = "bold" }),
            text("加速度计驱动小球运动，陀螺仪显示方向。点击画面开关传感器。",
              { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 3, game = SCRIPTS .. "/games/sensor_demo", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
    },
  })
end)

-- ============================================================
-- Lua 沙盒能力入口 (由默认皮肤融合而来, 与 AstrBot 管理功能并存)
-- ============================================================
local function sandbox_card()
  local children = {
    text("组件画廊 / 网络 / 文件存储 / 游戏 / 音乐 / 录音 —— 全部由本目录 Lua 脚本声明式定义。",
      { size = 12, color = "onSurface" }),
    spacer(8),
    tile("组件画廊", {
      icon = "widgets_outlined",
      subtitle = "按钮 / 表单 / 布局 / 反馈 / 动态加载",
      trailing = icon("chevron_right", { color = "onSurface" }),
      onTap = function() host.nav.go(4) end,
    }),
    tile("网络能力", {
      icon = "cloud_outlined",
      subtitle = "HTTP / WebSocket / 哈希编码",
      trailing = icon("chevron_right", { color = "onSurface" }),
      onTap = function() host.nav.go(5) end,
    }),
    -- 文件存储能力入口
    tile("文件存储", {
      icon = "folder_open_outlined",
      subtitle = "读写 / 目录 / SQLite",
      trailing = icon("chevron_right", { color = "onSurface" }),
      onTap = function() host.nav.go(9) end,
    }),
    tile("love2d 游戏", {
      icon = "sports_esports_outlined",
      subtitle = "俄罗斯方块 / 跑酷 / 横屏 / 物理 / 多指 / 传感器",
      trailing = icon("chevron_right", { color = "onSurface" }),
      onTap = function() host.nav.go(6) end,
    }),
    tile("音乐播放器", {
      icon = "music_note",
      subtitle = "本地音乐 / 在线搜索 / 系统媒体控件",
      trailing = icon("chevron_right", { color = "onSurface" }),
      onTap = function() host.nav.go(7) end,
    }),
    tile("录音机", {
      icon = "mic",
      subtitle = "录音 / 暂停 / 回放",
      trailing = icon("chevron_right", { color = "onSurface" }),
      onTap = function() host.nav.go(8) end,
    }),
  }
  return expansion("Lua 沙盒能力",
    { padding(column(children, { gap = 6 }), { left = 12, right = 12, top = 6, bottom = 10 }) },
    { icon = "widgets_outlined" })
end

-- ============================================================
-- 「关于」独立卡片 (从沙盒能力卡片拆分)
-- ============================================================
local function about_card()
  local dev = host.device_info() or {}
  local children = {}
  local function about_group(title)
    if #children > 0 then children[#children + 1] = spacer(12) end
    children[#children + 1] = text(title, { size = 14, weight = "bold" })
    children[#children + 1] = spacer(10)
  end
  about_group("主页顶栏按钮")
  children[#children + 1] = btn_desc("refresh", "重新加载 Lua 脚本")
  children[#children + 1] = spacer(10)
  children[#children + 1] = btn_desc("construction", "脚本定制。脚本目录挂载至 /app-lua-runtime, 可用 opencode 定制")
  children[#children + 1] = spacer(10)
  children[#children + 1] = btn_desc("smart_toy_outlined", "在容器中使用 opencode AI 助手 (/root 目录)")
  children[#children + 1] = spacer(10)
  children[#children + 1] = btn_desc("settings", "应用设置")
  about_group("设置页顶栏按钮")
  children[#children + 1] = btn_desc("file_download_outlined", "从外部加载并替换 Lua 脚本 (ZIP 打包整个 lua 目录, 注意不要嵌套文件夹)")
  children[#children + 1] = spacer(10)
  children[#children + 1] = btn_desc("file_upload_outlined", "将 lua 目录备份至系统下载目录")
  children[#children + 1] = spacer(10)
  children[#children + 1] = btn_desc("article_outlined", "查看 Lua 脚本运行日志")
  about_group("导航栏手势")
  children[#children + 1] = btn_desc("language", "在 Web 页面, 再次点击导航栏 WebUI 图标以唤起 Web 导航栏")
  children[#children + 1] = spacer(10)
  children[#children + 1] = btn_desc("terminal", "在终端页面, 再次点击导航栏终端图标以显示更多操作")
  about_group("文档与设备")
  children[#children + 1] = tile("查看文档", {
    subtitle = "AGENTS.md · 完整 Lua API",
    icon = "menu_book_outlined",
    trailing = icon("chevron_right", { color = "onSurface" }),
    onTap = function() open_file_viewer("AGENTS.md", SCRIPTS .. "/AGENTS.md") end,
  })
  children[#children + 1] = tile("设备", {
    subtitle = tostring(dev.brand or "?") .. " " .. tostring(dev.model or "") ..
      "  ·  系统 " .. tostring(dev.osVersion or "?"),
    icon = "smartphone",
  })
  return expansion("关于",
    { padding(column(children, { gap = 6 }), { left = 12, right = 12, top = 6, bottom = 10 }) },
    { icon = "info_outline" })
end

-- ============================================================
-- 冷启动自动恢复: 主页首次构建后, 把上次处于运行状态的服务静默拉起。
-- - 不插入步骤界面, 不切换终端页 (走 spawn_bg)
-- - 已在运行 / 未安装 / 用户中途关闭的会跳过
-- - 错开启动, 避免清除数据后首次解压 rootfs 时并发
-- ============================================================
local proc_restore_scheduled = false

local function proc_restore_all()
  -- 用户主动停止（通知栏「停止运行」/ 设置退出 / 系统强行停止）后，再次打开不自动启动：
  -- 尊重「停止即停止」，并清空自启状态（下次手动启动会重新置位）。
  local user_stopped = host.last_exit_user_stopped and host.last_exit_user_stopped() == true
  local still_running = host.is_running or function() return false end
  local delay = 300
  if user_stopped then
    for _, k in ipairs({ "astrbot", "yunzai", "gsuid", "gsuid_tunnel", "astrbot_tunnel" }) do
      proc_set_want(k, false)
    end
    for _, ins in ipairs(NC.load()) do proc_set_want("napcat:" .. ins.id, false) end
    host.log("上次为用户主动停止, 本次跳过后台服务自动恢复")
    return
  end
  local jobs = {}
  local function add(key, title, cmd, ok)
    jobs[#jobs + 1] = { key = key, title = title, cmd = cmd, ok = ok }
  end

  add("astrbot", "AstrBot", astrbot_start_command(), function() return env_installed("astrbot") end)
  add("yunzai", "TRss-Yunzai", yunzai_start_command(), function()
    local ub = host.ubuntu_path()
    return host.exists(ub .. "/root/Yunzai/package.json") and host.exists(ub .. "/root/Yunzai/node_modules")
  end)
  add("gsuid", "gsuid_core", gsuid_start_command(), function() return env_installed("gsuid") end)
  add("gsuid_tunnel", "gsuid_core 穿透", tunnel_start_command("gsuid", 8765, "gsuid_core"),
    function() return host.exists(host.ubuntu_path() .. "/usr/local/bin/cloudflared") end)
  add("astrbot_tunnel", "AstrBot 穿透", tunnel_start_command("astrbot", ports.get("dashboard"), "AstrBot"),
    function() return host.exists(host.ubuntu_path() .. "/usr/local/bin/cloudflared") end)

  for _, job in ipairs(jobs) do
    local key, title, cmd, ok = job.key, job.title, job.cmd, job.ok
    if proc_want(key) and not still_running(key) and (not ok or ok()) then
      host.delay(delay, function()
        -- 二次确认: 期间用户可能已手动启动或关闭该服务
        if proc_want(key) and not still_running(key) then
          if key == "yunzai" then
            yunzai_cancel_redis_shutdown()
            yunzai_start_service(true, title)
          else
            proc_spawn(cmd, title, key)
          end
        end
      end)
      delay = delay + 1200
    end
  end

  -- NapCat 实例逐个恢复
  for _, ins in ipairs(NC.load()) do
    local key = "napcat:" .. ins.id
    if proc_want(key) and not still_running(key) then
      host.delay(delay, function()
        if proc_want(key) and not still_running(key) then
          NC.start(ins.id, true)
        end
      end)
      delay = delay + 1200
    end
  end
end

app.page("home", function(ctx)
  if not proc_restore_scheduled then
    proc_restore_scheduled = true
    host.delay(350, proc_restore_all)
  end
  local cards = {}
  local function add(c) if c then cards[#cards + 1] = c end end
  add(quick_start_card(ctx))
  add(yunzai_card(ctx))
  add(gsuid_card(ctx))
  add(napcat_card(ctx))
  add(env_card(ctx))
  add(manage_section())
  add(sandbox_card())
  add(about_card())
  return cards
end)

-- 主页顶栏的两个 Agent 入口按钮已移至受保护的 agent/main.lua,
-- 与本文件解耦: 即使这里被改坏, agent 启动入口依然稳定存在。

-- ============================================================
-- 文件存储页
-- 浏览 / 读写 / 持久化键值 / SQLite 待办 / 原生共享存储
-- ============================================================
local todo_db = store.open("demo_todo")
todo_db.exec[[CREATE TABLE IF NOT EXISTS todo(
  id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, done INT DEFAULT 0, ts INT)]]

app.page("storage", function()
  local cwd  = state("storage.cwd", SCRIPTS)
  local note = state("storage.note", host.read_file(host.home_path() .. "/sandbox_demo.txt") or "")

  -- 文件浏览器
  local entries = host.list_dir(cwd.get()) or {}
  table.sort(entries, function(a, b)
    if a.isDir ~= b.isDir then return a.isDir end
    return tostring(a.name) < tostring(b.name)
  end)
  local rows = {}
  if cwd.get() ~= SCRIPTS then
    rows[#rows + 1] = tile("..", { icon = "arrow_upward", onTap = function()
      cwd.set((cwd.get()):gsub("/[^/]+$", ""))
    end })
  end
  for _, e in ipairs(entries) do
    rows[#rows + 1] = tile(tostring(e.name), {
      icon = e.isDir and "folder" or "insert_drive_file_outlined",
      subtitle = e.isDir and "目录" or nil,
      onTap = function()
        if e.isDir then
          cwd.set(e.path)
        else
          open_file_viewer(e.name, e.path)
        end
      end,
    })
  end

  -- 持久化计数器
  local cnt = tonumber(host.get("demo.counter")) or 0

  -- SQLite 待办
  local todos = todo_db.query("SELECT * FROM todo ORDER BY id DESC")
  local todo_rows = {}
  for _, r in ipairs(todos) do
    local done = tostring(r.done) == "1"
    todo_rows[#todo_rows + 1] = tile(tostring(r.text), {
      icon = done and "check_box" or "check_box_outline_blank",
      trailing = iconbutton("delete_outline", function()
        todo_db.run("DELETE FROM todo WHERE id=?", { r.id })
        host.toast("已删除")
      end),
      onTap = function()
        todo_db.run("UPDATE todo SET done=? WHERE id=?", { done and 0 or 1, r.id })
      end,
    })
  end

  return {
    card("脚本目录浏览器", {
      text(cwd.get(), { size = 11, color = "onSurface", maxLines = 2, ellipsis = true }),
      divider(),
      box({ height = 240, child = list(rows, { scroll = true }) }),
    }),
    card("读写文本文件", {
      text("落盘到 " .. host.home_path() .. "/sandbox_demo.txt", { size = 11, color = "onSurface" }),
      spacer(6),
      textfield({ label = "内容", value = note.get(), onChanged = function(v) note.set(v) end }),
      spacer(8),
      row({
        button("保存", function()
          host.write_file(host.home_path() .. "/sandbox_demo.txt", note.get())
          host.toast("已保存")
        end, { icon = "save_outlined" }),
        spacer(8),
        button("读取", function()
          local p = host.home_path() .. "/sandbox_demo.txt"
          local body = host.read_file(p)
          if not body then host.toast("文件不存在, 请先保存"); return end
          note.set(body)
          host.dialog({
            title = "读取内容",
            build = function()
              return box({ height = 300, child = scroll({
                text(#body > 0 and body or "(空文件)", { size = 13 }),
              }) })
            end,
            actions = { { label = "关闭", variant = "text" } },
          })
        end, { variant = "tonal" }),
      }),
    }),
    card("持久化键值 (重启仍在)", {
      row({
        expanded(text("计数器: " .. cnt, { size = 18, weight = "bold" })),
        iconbutton("remove", function() host.set("demo.counter", cnt - 1) end),
        iconbutton("add", function() host.set("demo.counter", cnt + 1) end),
      }, { cross = "center" }),
      text("host.set/get · 存于原生设置", { size = 11, color = "onSurface" }),
    }),
    card("SQLite 待办", {
      row({
        expanded(text("共 " .. #todos .. " 条", { color = "onSurface" })),
        button("添加", function()
          host.input({ title = "新待办", hint = "要做什么?" }, function(t)
            if t and t ~= "" then
              todo_db.run("INSERT INTO todo(text,ts) VALUES(?,?)", { t, os.time() })
              host.toast("已添加")
            end
          end)
        end, { icon = "add", variant = "tonal" }),
      }, { cross = "center" }),
      divider(),
      (#todo_rows > 0) and column(todo_rows, { gap = 2 }) or text("(点「添加」新建)", { color = "onSurface" }),
    }),
    card("原生共享存储", {
      text("根目录: " .. tostring(host.storage_path()), { size = 12, color = "onSurface" }),
      spacer(8),
      button("写入 Download/sandbox_hello.txt", function()
        local p = host.storage_path() .. "/Download/sandbox_hello.txt"
        host.write_file(p, "Hello from Sandbox · " .. os.date())
        host.toast("已写入 (首次会弹权限申请)")
      end, { icon = "sd_storage_outlined", variant = "tonal" }),
    }),
  }
end)

require("music.main")
require("recorder")

host.log("main.lua 加载 Sandbox 完成")
