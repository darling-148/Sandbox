-- agent.lua · opencode 引擎模块 (独立于界面, 可热更新)
-- 职责: opencode 二进制的安装/升级, 以及用 v2 `opencode serve` 一键启动 (内置 WebUI/配对登录/本机),
-- 就绪后在 WebView 标签打开其工作目录。界面编排在 main.lua; 本模块只暴露纯逻辑函数。
-- API 详见 docs/lua_api.md

local M = {}

local function bin_host() return host.ubuntu_path() .. "/root/.opencode/bin/opencode" end
local function installed_marker()
  return host.ubuntu_path() .. "/root/.opencode/bin/.opencode-installed"
end

-- 是否已通过官方安装脚本安装 opencode v2
function M.installed()
  if not host.exists(bin_host()) then return false end
  local ok, v = pcall(host.read_file, installed_marker())
  return ok and v ~= ""
end

-- ==================== 安装 / 升级 ====================
-- 基础命令 (sudo/git/curl) 缺失时先安装, 与 main.lua 环境管理「基础命令」步骤一致
-- (opencode 官方安装脚本依赖 curl; git 供后续插件/仓库使用), 克隆自 main.lua 的 SH_HELPERS/SH_BASE
local SH_BASE = [==[
progress_echo(){
  echo -e "\033[31m- $@\033[0m"
  echo "$@" > "$TMPDIR/progress_des"
}
install_sudo_curl_git(){
  missing=()
  for cmd in sudo git curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then missing+=("$cmd"); fi
  done
  if [ ${#missing[@]} -eq 0 ]; then progress_echo "基础命令已安装"; return 0; fi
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

local SH_OPENCODE = [==[
ensure_tools(){
  for c in curl tar; do
    if ! command -v "$c" >/dev/null 2>&1; then
      export DEBIAN_FRONTEND=noninteractive
      apt-get -o Acquire::ForceIPv4=true update >/dev/null 2>&1 || true
      apt-get -o Acquire::ForceIPv4=true install -y curl tar >/dev/null 2>&1 || true
      break
    fi
  done
}
install_opencode(){
  INSTALL_DIR="$HOME/.opencode/bin"
  mkdir -p "$INSTALL_DIR"
  ensure_tools
  echo "使用官方安装脚本安装 opencode v2 ..."
  curl -fsSL https://opencode.ai/v2/install | bash
  if [ ! -x "$INSTALL_DIR/opencode" ]; then echo "opencode 安装失败: 未找到 $INSTALL_DIR/opencode"; exit 1; fi
  "$INSTALL_DIR/opencode" --version > "$INSTALL_DIR/.opencode-installed" 2>/dev/null || echo "v2" > "$INSTALL_DIR/.opencode-installed"
  grep -q '.opencode/bin' "$HOME/.bashrc" 2>/dev/null || echo 'export PATH=$HOME/.opencode/bin:$PATH' >> "$HOME/.bashrc"
  echo "opencode 安装完成: $("$INSTALL_DIR/opencode" --version 2>/dev/null || echo '(版本未知)')"
}
]==]

-- reinstall: 是否覆盖重装 (升级同样走此路径)
function M.install(reinstall)
  local pre = 'export TMPDIR="' .. host.tmp_path() .. '"'
  -- 先装基础命令 (缺失时自动 apt 安装, 已装秒过), 再装 opencode
  local body = "\ninstall_sudo_curl_git\ninstall_opencode\n"
  if reinstall then
    body = '\ninstall_sudo_curl_git\nrm -f "$HOME/.local/bin/opencode" "$HOME/.local/bin/.opencode-version" "$HOME/.opencode/bin/opencode" "$HOME/.opencode/bin/.opencode-installed"\ninstall_opencode\n'
  end
  host.spawn(pre .. "\n" .. SH_BASE .. SH_OPENCODE .. body, "opencode 安装", "env_install_opencode")
end

-- ==================== 运行 / 启动 ====================
-- v2 WebUI 由 serve 提供且默认启用密码; 本机固定密码 + /api/pair 换取一次性登录链接,
-- 配对登录后仅打开 auth/connect 链接, 不再自动打开 /<base64url(dir)>/session 深链
-- (例如 /L3Jvb3Q/session), WebUI 停留在自身首页。
local saved_port = tonumber(host.get("opencode_port"))
local S = { port = saved_port, running = saved_port ~= nil, password = "sandbox-opencode" }

M.running = function() return S.running == true end

local function base_url() return "http://127.0.0.1:" .. (S.port or "") end

local function auth_headers()
  return { Authorization = "Basic " .. host.base64_encode("opencode:" .. S.password) }
end

local function clear_state()
  S.running = false
  S.port = nil
  host.set("opencode_port", "")
end

if S.port then
  host.http({
    url = base_url() .. "/api/info",
    headers = auth_headers(),
    timeout = 2,
    on_done = function(res)
      if not res or res.status ~= 200 then clear_state() end
    end,
    on_error = function() clear_state() end,
  })
end

-- 工作目录 (容器内绝对路径); 可用设置 opencode_workdir 覆盖, 默认 /root。
local function workdir()
  local w = host.get("opencode_workdir")
  if not w or w == "" then return "/root" end
  return w
end

-- base64url (与 opencode core 的 base64Encode 一致: +→- /→_ 去掉 =)
local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function b64url(data)
  local r = ((data:gsub('.', function(x)
    local b = x:byte(); local s = ''
    for i = 8, 1, -1 do s = s .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and '1' or '0') end
    return s
  end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
    if #x < 6 then return '' end
    local c = 0
    for i = 1, 6 do c = c + (x:sub(i, i) == '1' and 2 ^ (6 - i) or 0) end
    return B64:sub(c + 1, c + 1)
  end) .. ({ '', '==', '=' })[#data % 3 + 1])
  return (r:gsub('%+', '-'):gsub('/', '_'):gsub('=', ''))
end

local function open_webui(target_dir, tab_name)
  local dir = target_dir or workdir()
  host.webview_open(base_url() .. "/" .. b64url(dir) .. "/session", tab_name or "opencode")
end

local function pair_and_open(target_dir, tab_name)
  local tab = tab_name or "opencode"
  if not S.port then return end
  host.http({
    url = base_url() .. "/api/pair",
    method = "POST",
    headers = {
      Authorization = "Basic " .. host.base64_encode("opencode:" .. S.password),
      ["Content-Type"] = "application/json",
    },
    body = "",
    timeout = 6,
    on_done = function(res)
      local code = nil
      if res and res.status == 200 then
        local ok, data = pcall(json.decode, res.body or "")
        if ok and type(data) == "table" then code = data.code end
      end
      if not code or code == "" then
        host.toast("opencode 登录配对失败, 可重试")
        return
      end
      host.webview_open(base_url() .. "/auth/connect/" .. code, tab)
      -- 按需不再自动打开 /<base64url(dir)>/session 深链 (例如 /L3Jvb3Q/session):
      -- 配对登录后让 WebUI 停留在自身首页, 避免多开一个标签页。
      --host.delay(2000, function() open_webui(target_dir, tab) end)
    end,
    on_error = function() host.toast("opencode 登录配对失败, 可重试") end,
  })
end

local function wait_ready(tries, on_ready)
  if not S.running or not S.port then return end
  if tries > 60 then host.toast("opencode 启动超时, 可在终端查看日志"); return end
  host.http({
    url = base_url() .. "/api/info",
    headers = auth_headers(),
    timeout = 4,
    on_done = function(res)
      if res and res.status == 200 then
        on_ready()
      else
        host.delay(1000, function() wait_ready(tries + 1, on_ready) end)
      end
    end,
    on_error = function() host.delay(1000, function() wait_ready(tries + 1, on_ready) end) end,
  })
end

local function ensure_installed()
  if M.installed() then return true end
  host.confirm("opencode v2 引擎尚未安装或需升级。是否前往「环境管理」安装?", function(yes)
    if yes then host.nav.go(0) end
  end, { title = "需要 opencode v2", ok_text = "前往安装", cancel_text = "取消" })
  return false
end

local function start_engine(target_dir, on_ready)
  if not ensure_installed() then return end
  if S.port then
    host.http({
      url = base_url() .. "/api/info",
      headers = auth_headers(),
      timeout = 3,
      on_done = function(res)
        if res and res.status == 200 then
          S.running = true
          on_ready()
        else
          clear_state()
          host.toast("opencode 引擎已离线，正在重新启动…")
          start_engine(target_dir, on_ready)
        end
      end,
      on_error = function()
        clear_state()
        host.toast("opencode 引擎已离线，正在重新启动…")
        start_engine(target_dir, on_ready)
      end,
    })
    return
  end
  host.toast("正在启动 opencode…")
  host.free_port(41000, 45000, {}, function(p)
    if not p then host.toast("无可用端口"); return end
    S.port = p
    host.set("opencode_port", tostring(p))
    local wd = target_dir or workdir()
    local cmd = table.concat({
      'export PATH="$HOME/.opencode/bin:$HOME/.local/bin:$PATH"',
      'export OPENCODE_PASSWORD="' .. S.password .. '"',
      'export OPENCODE_SERVER_PASSWORD="' .. S.password .. '"',
      'mkdir -p "' .. wd .. '"',
      'mkdir -p "$HOME/.opencode/bin"',
      'printf "#!/bin/sh\\nexit 0\\n" > "$HOME/.opencode/bin/xdg-open" && chmod +x "$HOME/.opencode/bin/xdg-open"',
      'cd "' .. wd .. '" || exit 1',
      "echo 'opencode v2 引擎启动 (127.0.0.1:" .. p .. "), 工作目录 " .. wd .. "'",
      "opencode serve --hostname 127.0.0.1 --port " .. p,
    }, "\n")
    host.spawn(cmd, "opencode 引擎", "opencode_web", function()
      clear_state()
    end)
    S.running = true
    wait_ready(0, on_ready)
  end)
end

function M.launch(target_dir, tab_name)
  start_engine(target_dir, function() pair_and_open(target_dir, tab_name) end)
end

function M.start(target_dir)
  start_engine(target_dir, function() host.toast("opencode v2 引擎已启动 (端口 " .. tostring(S.port) .. ")") end)
end

function M.open_webui(target_dir, tab_name)
  if S.running and S.port then
    pair_and_open(target_dir, tab_name)
  else
    host.toast("opencode 尚未启动, 请先点击启动")
  end
end

-- 停止引擎
function M.stop()
  host.stop("opencode_web")
  clear_state()
end

return M
