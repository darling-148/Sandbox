-- Android DIY Sandbox · Lua 声明式界面脚本
-- 当前界面: 主页(Lua 沙盒能力 / 环境管理 / 关于) · WebUI · 文件 · 终端 · 画廊 · 网络 · 游戏 · 音乐 · 录音
-- API 详见同目录 AGENTS.md。改完 → 主页顶栏刷新键 或 `bash agent/sandbox reload` 生效。

local agent = require("agent")

nav.tabs({
  { title = "主页",  icon = "home_outlined",    page = "home" },
  { title = "WebUI", icon = "language",         page = webview() },
  { title = "文件",  icon = "folder_outlined",  page = "filemgr" },
  { title = "终端",  icon = "terminal",         page = terminal() },
  { title = "画廊",  icon = "widgets_outlined", page = "gallery" },
  { title = "网络",  icon = "cloud_outlined",   page = "network" },
  { title = "游戏",  icon = "sports_esports_outlined", page = "games" },
  { title = "音乐",  icon = "music_note",       page = "music" },
  { title = "录音",  icon = "mic",              page = "recorder" },
})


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
            -- 先关闭弹窗, 再写入设置并触发页面重建, 避免弹窗留在界面上
            host.close_dialog()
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

-- ============================================================
-- 环境管理: GitHub 代理 / 基础命令 / uv / OpenCode
-- ============================================================
local function env_installed(step)
  local ub = host.ubuntu_path()
  if step == "base" then
    return host.exists(ub .. "/usr/bin/git") and host.exists(ub .. "/usr/bin/curl") and host.exists(ub .. "/usr/bin/sudo")
  elseif step == "uv" then
    return host.exists(ub .. "/root/.local/bin/uv")
  elseif step == "opencode" then
    return agent.installed()
  end
  return false
end

local ENV_STEPS = {
  { id = "base",     title = "基础命令", sub = "sudo / git / curl" },
  { id = "uv",       title = "uv",       sub = "Python 依赖管理工具" },
  { id = "opencode", title = "OpenCode", sub = "AI 编码助手" },
}

local function env_pre(force)
  return table.concat({
    'export TMPDIR="' .. host.tmp_path() .. '"',
    'export SANDBOX_GITHUB_PROXY="' .. GH.effective_proxy() .. '"',
    'export SANDBOX_FORCE_REINSTALL_STEP="' .. (force or "") .. '"',
    'export L_NOT_INSTALLED=未安装',
    'export L_INSTALLING=安装中',
    'export L_INSTALLED=已安装',
    'export UV_LINK_MODE=copy',
    'export UV_DEFAULT_INDEX="https://pypi.tuna.tsinghua.edu.cn/simple"',
    'export UV_PYTHON_INSTALL_MIRROR="' ..
      GH.prefix("https://github.com/astral-sh/python-build-standalone/releases/download") .. '"',
  }, "\n")
end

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
    opencode)
      progress_echo "opencode 重装准备中"
      rm -f "$HOME/.opencode/bin/opencode" "$HOME/.opencode/bin/.opencode-installed"
      ;;
  esac
}
maybe_prepare_reinstall(){
  if [ "$SANDBOX_FORCE_REINSTALL_STEP" = "$1" ]; then
    prepare_reinstall_step "$1"
  fi
}
]==]


local SH_NET = [==[
network_test() {
  target_proxy=""
  case "$SANDBOX_GITHUB_PROXY" in
    ""|direct|auto) echo "Github 直连"; return 0 ;;
    *) target_proxy="$SANDBOX_GITHUB_PROXY"; echo "使用代理: $target_proxy"; return 0 ;;
  esac
}
]==]

local SH_BASE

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

local SH_UV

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

-- 通用离线安装执行: 把用户选中的本地路径通过环境变量传入容器内的离线安装函数
local function spawn_offline(reinstall, step_id, pkg, kind, blocks, body, title)
  local pre = env_pre(reinstall and step_id or "")
    .. "\nexport SANDBOX_OFFLINE_PKG=" .. shquote(pkg)
    .. "\nexport SANDBOX_OFFLINE_KIND=" .. (kind == "dir" and "dir" or "file") .. "\n"
  local cmd = pre .. "\n" .. SH_HELPERS .. SH_OFFLINE .. (blocks or "")
    .. "\necho \"离线包映射路径: $SANDBOX_OFFLINE_PKG\"\n" .. body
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
install_base_offline "$SANDBOX_OFFLINE_PKG" "$SANDBOX_OFFLINE_KIND" || { echo "基础命令离线安装失败"; exit 1; }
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
install_uv_offline "$SANDBOX_OFFLINE_PKG" || { echo "uv 离线安装失败"; exit 1; }
]==], "uv 离线安装")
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
install_opencode_offline "$SANDBOX_OFFLINE_PKG" || { echo "opencode 离线安装失败"; exit 1; }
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
      host.delay(16, function() spec.run(reinstall, p, isDir and "dir" or "file") end)
    end, { title = "确认离线安装 " .. spec.label, ok_text = "确认安装", cancel_text = "重新选择" })
  end)
end

local STEP_RUN = {
  base = step_base,
  uv = step_uv,
  opencode = function(reinstall) agent.install(reinstall) end,
}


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
local open_file_viewer  -- 前置声明: 文件页点击文件查看内容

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
        text("大型文件请用MT文件管理器或者手机自带文件管理器", { size = 10, color = "#FFFFFF" }),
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
      text("需要手机存储访问权限", { size = 16, weight = "bold", color = "#FFFFFF" }),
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
          text(name, { size = 15, color = "#FFFFFF" }),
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
            else
              open_file_viewer(name, full)
            end
          end }
        )
      end
    end
  end

  return column({
    padding(row({
      icon("folder", { color = "primary" }),
      spacer(6),
      expanded(text(fm_to_container(path), { size = 15, color = "#FFFFFF", maxLines = 1, ellipsis = true })),
      pill("Lua脚本目录", function() fm_go(SCRIPTS) end),
    }, { cross = "center" }), { top = 8, bottom = 4 }),
    divider(),
    expanded(scroll({ column(body) })),
    divider(),
    padding(controls, { top = 8, bottom = 8 }),
  }, { fill = true })
end)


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
open_file_viewer = function(name, path)
  local body = host.read_file(path)
  if not body then host.toast("无法读取 (可能是二进制文件)"); return end
  if #body > 100000 then body = body:sub(1, 100000) .. "\n\n…(文件过大, 已截断)" end
  local is_md = tostring(name):lower():match("%.md$") ~= nil
  host.dialog({
    title = tostring(name),
    build = function()
      return box({ height = 230, child = scroll({
        is_md and markdown(body, { style = { color = "#FFFFFF" } })
          or text(body, { size = 12, color = "#FFFFFF" }),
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
    onSelect = function(i)
      if i == 2 then reactive("game.score").set("0") end
      t.set(i)
    end,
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
          expanded(love{
            id = 1, game = SCRIPTS .. "/games/runner", keepalive = false,
            onEvent = function(msg)
              if type(msg) == "table" then
                if msg.type == "start" then reactive("game.score").set("0") end
                local v = (msg.data and msg.data.value) or msg.value or (msg.data and msg.data.score) or msg.score
                if type(v) == "number" then reactive("game.score").set(tostring(math.floor(v))) end
              end
            end,
          }),
          button("重开", function()
            reactive("game.score").set("0")
            love.send(1, "reset")
          end, { icon = "refresh", variant = "tonal" }),
        }, { fill = true, gap = 10 }),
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
          expanded(love{ id = 5, game = SCRIPTS .. "/games/multitouch", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "物理", icon = "science",
        content = column({
          card({ text("Box2D 物理引擎测试", { weight = "bold" }),
            text("点击屏幕生成小球, 受重力下落, 相互碰撞。", { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 6, game = SCRIPTS .. "/games/physics", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "诊断", icon = "bug_report",
        content = column({
          card({ text("引擎能力全面验证", { weight = "bold" }),
            text("测试图形/音频/文件系统/物理/数学/图像/字体等模块。", { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 8, game = SCRIPTS .. "/games/syscheck", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "输入", icon = "keyboard",
        content = column({
          card({ text("文字输入测试", { weight = "bold" }),
            text("在画布上聚焦后直接用键盘/输入法打字，实时回显 + 事件记录。", { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 9, game = SCRIPTS .. "/games/text_input", keepalive = false, ime = true }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "线程", icon = "memory",
        content = column({
          card({ text("多线程测试", { weight = "bold" }),
            text("3 个 worker 线程并行: 计数器、素数搜索、斐波那契。通过 Channel 把结果推回主线程实时显示。",
              { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 1, game = SCRIPTS .. "/games/thread_demo", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
      {
        title = "传感器", icon = "sensors",
        content = column({
          card({ text("传感器测试", { weight = "bold" }),
            text("加速度计驱动小球运动，陀螺仪显示方向。点击画面开关传感器。",
              { size = 12, color = "onSurface" }) }),
          expanded(love{ id = 2, game = SCRIPTS .. "/games/sensor_demo", keepalive = false }),
        }, { fill = true, gap = 10 }),
      },
    },
  })
end)


-- ============================================================
-- 主页 home (克隆 /root/7.zip 主页展示效果)
-- ============================================================
local function feature_card(iconName, title, sub, tabIndex, color)
  return inkwell(
    card({
      row({
        box({ width = 46, height = 46, child = center(icon(iconName, { size = 26, color = color or "primary" })),
          style = { bg = (color or "primary"), radius = 12, opacity = 0.14 } }),
        spacer(12),
        expanded(column({
          text(title, { weight = "bold", size = 15 }),
          text(sub, { size = 12, color = "grey" }),
        }, { gap = 2 })),
        icon("chevron_right", { color = "grey" }),
      }, { cross = "center" }),
    }),
    { onTap = function() host.nav.go(tabIndex) end }
  )
end

-- 动态贴图 (widgets/): 主页上用 loadlua 切换不同样式的贴图
local STICKERS = {
  { name = "极光", path = SCRIPTS .. "/widgets/aurora.lua" },
  { name = "极简", path = SCRIPTS .. "/widgets/mono.lua" },
  { name = "霓虹", path = SCRIPTS .. "/widgets/neon.lua" },
}

local function env_step_dialog(s, done)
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
end

app.page("home", function(ctx)
  local dev = host.device_info() or {}
  return {
    -- Hero: 动态 love 贴图 + 标题
    card({
      clip(love{ id = 3, game = SCRIPTS .. "/games/demo", height = 150, freeze = true }, { radius = 14 }),
      spacer(12),
      text("Sandbox", { size = 22, weight = "bold" }),
      text("一个用 Lua 声明式定义的空壳运行时 · v" .. tostring(dev.appVersion or "0.2.0"),
        { size = 12, color = "grey" }),
    }),

    section("探索能力", {
      column({
        feature_card("widgets_outlined",        "组件画廊", "按钮 / 表单 / 布局 / 反馈", 4, "indigo"),
        feature_card("cloud_outlined",           "网络能力", "HTTP / WebSocket / 通知",   5, "teal"),
        feature_card("folder_open_outlined",     "文件存储", "读写 / 目录 / SQLite",      2, "orange"),
        feature_card("sports_esports_outlined",  "love2d",  "小游戏 · 生命周期演示",     6, "pink"),
      }, { gap = 10 }),
    }),

    -- 动态贴图: 用 loadlua 切换 widgets/ 里的样式模块 (按需加载、用完即弃)
    section("动态贴图 (loadlua)", {
      (function()
        local sel = state("home.sticker", 1)
        local mod = loadlua(STICKERS[sel.get()].path)
        local btns = {}
        for i, s in ipairs(STICKERS) do
          btns[#btns + 1] = button(s.name, function() sel.set(i) end,
            { variant = (i == sel.get()) and "filled" or "tonal" })
        end
        return card({
          (mod and mod.build) and mod.build() or text("(加载失败)", { color = "grey" }),
          spacer(12),
          row(btns, { gap = 8 }),
        })
      end)(),
    }),

    -- opencode / 环境
    section("Agent 环境 (opencode)", {
      card({
        text("沙盒的 AI Agent 能力基于 Ubuntu 容器内的 opencode。顶栏右侧 (设置齿轮左边) 两枚按钮即入口。",
          { size = 13, color = "grey" }),
        spacer(10),
        tile("GitHub 代理", {
          subtitle = "当前: " .. GH.display() .. " · 点击测速并选择镜像",
          icon = "swap_horiz",
          onTap = GH.open_dialog,
        }),
        spacer(6),
        column((function()
          local rows = {}
          for _, s in ipairs(ENV_STEPS) do
            local ok = env_installed(s.id)
            local installing = ctx and ctx.running and
              (ctx.running["env_install_" .. s.id] or ctx.running["env_offline_" .. s.id])
            rows[#rows + 1] = tile(s.title, {
              subtitle = s.sub,
              icon = installing and "downloading" or (ok and "check_circle" or "radio_button_unchecked"),
              trailing = row({
                chip_status(ok),
                spacer(8),
                button(installing and "安装中" or (ok and "重装" or "安装"), function()
                  if installing then
                    host.toast(s.title .. " 正在安装中，请查看终端")
                    return
                  end
                  env_step_dialog(s, ok)
                end, { variant = ok and "text" or "tonal" }),
              }, { cross = "center" }),
            })
          end
          return rows
        end)(), { gap = 2 }),
      }),
    }),

    section("关于", {
      card("主页顶栏按钮", {
        btn_desc("refresh", "重新加载 Lua 脚本"),
        spacer(12),
        btn_desc("construction", "Lua 脚本 DIY 开发。脚本目录挂载至 Ubuntu 的 /app-lua-runtime, 用 opencode 定制"),
        spacer(12),
        btn_desc("smart_toy_outlined", "在容器中使用 opencode (/root 目录)"),
        spacer(12),
        btn_desc("settings", "应用设置"),
      }),
      spacer(10),
      card("设置页顶栏按钮", {
        btn_desc("file_download_outlined", "从外部加载并替换 Lua 脚本 (ZIP 打包整个 lua 目录, 注意不要嵌套文件夹)"),
        spacer(12),
        btn_desc("file_upload_outlined", "将 lua 目录备份至系统下载目录"),
        spacer(12),
        btn_desc("article_outlined", "查看 Lua 脚本运行日志"),
      }),
      spacer(10),
      card("导航栏手势", {
        btn_desc("language", "在 Web 页面, 再次点击导航栏 Web 图标以唤起 Web 导航栏"),
        spacer(12),
        btn_desc("terminal", "在终端页面, 再次点击导航栏终端图标以显示更多操作"),
      }),
      spacer(10),
      card({
        tile("查看文档", { subtitle = "AGENTS.md · 完整 Lua API", icon = "menu_book_outlined",
          onTap = function() open_file_viewer("AGENTS.md", SCRIPTS .. "/AGENTS.md") end }),
        tile("设备", { subtitle = tostring(dev.brand or "?") .. " " .. tostring(dev.model or "") ..
          "  ·  Android " .. tostring(dev.osVersion or "?"), icon = "smartphone" }),
      }),
    }),
  }
end)

require("music.main")
require("recorder")

host.log("main.lua 加载完成")
