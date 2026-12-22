-- 录音机页面: 界面在 Lua 侧, 录音/保存/回放由 games/recorder (love 进程) 负责。
-- 保存位置: 手机共享存储 Download 目录。

local function first_line_name(p)
  return tostring(p or ""):match("([^/]+)$") or tostring(p or "")
end

local SAVE_DIR_FALLBACK = "/storage/emulated/0/Download"
local _saveDir = nil

-- 延迟解析共享存储路径: 只有真正读写录音目录时才触发宿主存储权限申请,
-- 避免应用启动 / 首次安装加载脚本时就弹授权窗口。
local function save_dir()
  if _saveDir then return _saveDir end
  local ok, p = pcall(function() return host.storage_path() end)
  if ok and type(p) == "string" and p ~= "" then
    _saveDir = (p:gsub("/+$", "")) .. "/Download"
  else
    _saveDir = SAVE_DIR_FALLBACK
  end
  return _saveDir
end

-- ---------- 手机共享存储权限 ----------
-- 未经授权时不调用共享存储文件 API, 避免自动弹授权窗口。
-- 仅在用户点击刷新 / 保存时申请一次; 授权返回后自动继续, 拒绝后不反复弹窗。
local _permWaiting = false
local _permQueue = {}

local function storage_granted()
  if type(host.storage_access_granted) ~= "function" then return true end
  local ok, g = pcall(host.storage_access_granted)
  return ok and g == true
end

local function request_storage(cb)
  if storage_granted() then
    if cb then pcall(cb, true) end
    return
  end
  if type(host.request_storage_permission) ~= "function" then
    if cb then pcall(cb, false) end
    return
  end
  if cb then _permQueue[#_permQueue + 1] = cb end
  if _permWaiting then return end
  _permWaiting = true
  local ok = pcall(function()
    host.request_storage_permission(function(granted)
      _permWaiting = false
      local list = _permQueue
      _permQueue = {}
      local g = granted == true
      for _, fn in ipairs(list) do pcall(fn, g) end
    end)
  end)
  if not ok then
    _permWaiting = false
    local list = _permQueue
    _permQueue = {}
    for _, fn in ipairs(list) do pcall(fn, false) end
  end
end

local GAME_PATH = SCRIPTS .. "/games/recorder"

local timeKey   = "recorder.time"
local statusKey = "recorder.status"

reactive(timeKey,   "00:00.00")
reactive(statusKey, "待机")

local _rebuild = nil
local _recState = "idle"     -- idle / recording / paused
local _position = 0
local _current = nil         -- { duration = number }  (最近一次录好的、尚未丢弃的录音)
local _currentSaved = false
local _currentSavedPath = nil
local _play = nil            -- { kind, path, playing, paused, position, duration }
local _error = nil
local _gameReady = false
local _pending = {}
local _saved = nil           -- nil=尚未读取; table=已读取的已保存录音列表
local _savedError = nil      -- 读取保存目录失败提示

local function fmt(sec)
  local s = tonumber(sec) or 0
  if s < 60 then return string.format("%02d:%05.2f", 0, s) end
  return string.format("%02d:%02d", math.floor(s / 60), math.floor(s % 60))
end

local function fmt_simple(sec)
  sec = tonumber(sec) or 0
  return string.format("%02d:%02d", math.floor(sec / 60), math.floor(sec % 60))
end

local function fmt_duration(sec)
  sec = tonumber(sec) or 0
  if sec < 60 then return string.format("%.1f 秒", sec) end
  return fmt_simple(sec)
end

local function status_label()
  if _recState == "recording" then return "录音中…" end
  if _recState == "paused" then return "已暂停录音" end
  if _play then
    if _play.playing then
      if _play.kind == "current" then return "播放录音中…" end
      return "正在播放: " .. first_line_name(_play.path)
    elseif _play.paused then
      return "播放已暂停"
    end
  end
  if _current then
    if _currentSaved then return "已保存" end
    return "已停止（可试听或保存）"
  end
  return "待机"
end

local function push_time()
  local t
  if _recState == "recording" or _recState == "paused" then
    t = fmt(_position)
  elseif _play then
    t = fmt(_play.position or 0)
  elseif _current then
    t = fmt_simple(_current.duration or 0)
  else
    t = "00:00.00"
  end
  reactive(timeKey).set(t)
end

local function push_status()
  reactive(statusKey).set(status_label())
end

local function do_rebuild()
  push_status()
  push_time()
  if _rebuild then _rebuild.set(_rebuild.get() + 1) end
end

-- ============================================================
-- 已保存录音播放: 统一交给录音引擎进程, 不经过宿主音频服务
-- ============================================================
local stop_saved_playback, play_saved_file
local send_game

stop_saved_playback = function()
  send_game("play_stop")
  if _play and _play.kind == "file" then _play = nil end
end

play_saved_file = function(f)
  if not f or not f.path or f.path == "" then return end
  _error = nil
  send_game("play_stop")
  send_game("play_file", { path = f.path })
end

-- ============================================================
-- 与录音游戏进程通信 (love canvas id = 0)
-- ============================================================
local function flush_pending()
  if not _gameReady then return end
  local q = _pending
  _pending = {}
  for _, m in ipairs(q) do
    pcall(function() love.send(0, m[1], m[2]) end)
  end
end

send_game = function(typ, data)
  if _gameReady then
    pcall(function() love.send(0, typ, data) end)
  else
    _pending[#_pending + 1] = { typ, data }
  end
end

local function make_save_name()
  local t = os.date("*t")
  local ms = math.floor(((_current and _current.duration) or 0) * 1000 + 0.5)
  if ms < 0 then ms = 0 end
  return string.format("录音_%04d%02d%02d_%02d%02d%02d_%dms.wav",
    t.year, t.month, t.day, t.hour, t.min, t.sec, ms)
end

local function parse_saved_name(name)
  local stamp, ms = tostring(name):match("^录音_(%d%d%d%d%d%d%d%d_%d%d%d%d%d%d)_(%d+)ms%.wav$")
  if not stamp then return nil end
  local y, mo, d, h, mi, s = stamp:match("^(%d%d%d%d)(%d%d)(%d%d)_(%d%d)(%d%d)(%d%d)$")
  if not y then return nil end
  local label = string.format("%s-%s-%s %s:%s:%s", y, mo, d, h, mi, s)
  return label, (tonumber(ms) or 0) / 1000
end

local function scan_saved()
  local out = {}
  if not storage_granted() then
    return out, false, "perm"
  end
  local dir = save_dir()
  local ok, items = pcall(host.list_dir, dir)
  if not ok or type(items) ~= "table" then
    return out, false, "io"
  end
  for _, it in ipairs(items) do
    if type(it) == "table" and not it.isDir then
      local name = it.name or first_line_name(it.path)
      local label, dur = parse_saved_name(name)
      if label then
        local path = it.path
        if not path or path == "" then path = dir .. "/" .. name end
        out[#out + 1] = { name = name, path = path, label = label, duration = dur }
      end
    end
  end
  table.sort(out, function(a, b) return a.name > b.name end)
  return out, true
end

local function refresh_saved()
  local list, ok, reason = scan_saved()
  _saved = list
  if ok then
    _savedError = nil
  elseif reason == "perm" then
    _savedError = "未授予存储权限，点击刷新可重新授权"
  else
    _savedError = "无法读取保存目录（请授予存储权限后重试）"
  end
end

-- 用户主动点击刷新: 未授权时只在这里申请一次权限; 授权返回后自动读取,
-- 拒绝则停在提示状态, 不会自动再次弹出授权窗口。
local function request_refresh_saved()
  if storage_granted() then
    refresh_saved()
    do_rebuild()
    return
  end
  request_storage(function(granted)
    if granted then
      refresh_saved()
    else
      _savedError = "未授予存储权限，点击刷新可重新授权"
      if _saved == nil then _saved = {} end
    end
    do_rebuild()
  end)
end

local function confirm_delete(message, on_delete)
  host.confirm(message or "确定删除这条录音吗？", function(yes)
    if not yes then return end
    on_delete()
  end, { title = "删除录音", ok_text = "删除", cancel_text = "取消" })
end

local function on_game_event(msg)
  if type(msg) ~= "table" then return end
  local typ = msg.type
  local d = (type(msg.data) == "table" and msg.data) or msg
  _gameReady = true

  if typ == "rec_ready" then
    flush_pending()
  elseif typ == "rec_started" then
    _recState = "recording"
    _position = 0
    _current = nil
    _currentSaved = false
    _currentSavedPath = nil
    _error = nil
    _play = nil
    do_rebuild()
  elseif typ == "rec_state" then
    if _recState == "recording" then
      _position = tonumber(d.position) or _position
      push_time()
    end
  elseif typ == "rec_paused" then
    _recState = "paused"
    _position = tonumber(d.position) or _position
    do_rebuild()
  elseif typ == "rec_resumed" then
    _recState = "recording"
    do_rebuild()
  elseif typ == "rec_stopped" then
    _recState = "idle"
    local dur = tonumber(d.duration) or 0
    local samples = tonumber(d.samples) or 0
    if samples > 0 or dur > 0 then
      _current = { duration = dur }
      _position = dur
    else
      _current = nil
      _position = 0
    end
    _currentSaved = false
    _currentSavedPath = nil
    do_rebuild()
  elseif typ == "rec_discarded" then
    _recState = "idle"
    _current = nil
    _currentSaved = false
    _currentSavedPath = nil
    _position = 0
    _play = nil
    do_rebuild()
  elseif typ == "rec_error" then
    _error = tostring(d.msg or "录音错误")
    do_rebuild()
  elseif typ == "rec_saved" then
    _currentSaved = true
    _currentSavedPath = d.path
    _error = nil
    if storage_granted() then
      refresh_saved()
    else
      _saved = nil
      _savedError = nil
    end
    do_rebuild()
  elseif typ == "rec_save_fallback" then
    local function write_fallback()
      local ok, err = pcall(host.write_bytes, d.path, d.b64)
      local exists = ok
      if exists and host.exists then
        local ok2, ex = pcall(host.exists, d.path)
        if ok2 then exists = ex and true or false end
      end
      if exists then
        _currentSaved = true
        _currentSavedPath = d.path
        _error = nil
        refresh_saved()
      else
        _error = "保存失败: " .. tostring(err or d.path)
      end
      do_rebuild()
    end
    if storage_granted() then
      write_fallback()
    else
      request_storage(function(granted)
        if granted then
          write_fallback()
        else
          _error = "保存失败：未授予存储权限"
          do_rebuild()
        end
      end)
    end
  elseif typ == "play_state" then
    local prev = _play
    local playing = d.playing == true
    local paused = d.paused == true
    local nk = d.kind or (prev and prev.kind)
    local np = d.path
    local changed = (not prev) or prev.kind ~= nk or tostring(prev.path) ~= tostring(np)
      or prev.playing ~= playing or prev.paused ~= paused
    _play = {
      kind = nk,
      path = np,
      playing = playing,
      paused = paused,
      position = tonumber(d.position) or 0,
      duration = tonumber(d.duration) or (prev and prev.duration) or 0,
    }
    if changed then
      do_rebuild()
    elseif _recState == "idle" then
      push_time()
    end
  elseif typ == "play_end" then
    _play = nil
    if _current then _position = _current.duration or 0 end
    do_rebuild()
  end
end

-- ============================================================
-- 页面
-- ============================================================
app.page("recorder", function()
  _rebuild = state("rec.rebuild", 0)
  _rebuild.get()   -- 订阅: 不读一次, 后续 set 不会触发页面重建

  -- 录音引擎进程可能冷启动较慢: 在 ready 到达前重试 ping, 避免开始录音指令丢失
  local pingTries = 0
  local function ping_once()
    if _gameReady then return end
    pingTries = pingTries + 1
    pcall(function() love.send(0, "ping") end)
    if pingTries < 6 then host.delay(500, ping_once) end
  end
  host.delay(200, ping_once)

  -- 控制按键
  local buttons = {}
  if _recState == "recording" then
    buttons[#buttons + 1] = iconbutton("stop", function() send_game("stop") end,
      { tooltip = "停止录音", color = "error" })
    buttons[#buttons + 1] = iconbutton("pause", function() send_game("pause") end,
      { tooltip = "暂停录音" })
  elseif _recState == "paused" then
    buttons[#buttons + 1] = iconbutton("stop", function() send_game("stop") end,
      { tooltip = "停止录音", color = "error" })
    buttons[#buttons + 1] = iconbutton("play_arrow", function() send_game("resume") end,
      { tooltip = "继续录音", color = "primary" })
  else
    buttons[#buttons + 1] = iconbutton("mic", function()
      stop_saved_playback()
      send_game("start")
    end, { tooltip = "开始录音", color = "primary" })
  end

  if _current and _recState == "idle" then
    local active = _play and _play.kind == "current"
    if active and _play.playing then
      buttons[#buttons + 1] = iconbutton("pause", function() send_game("play_pause") end,
        { tooltip = "暂停播放", color = "primary" })
    elseif active and _play.paused then
      buttons[#buttons + 1] = iconbutton("play_arrow", function() send_game("play_resume") end,
        { tooltip = "继续播放", color = "primary" })
    else
      buttons[#buttons + 1] = iconbutton("play_arrow", function()
        stop_saved_playback()
        send_game("play_current")
      end, { tooltip = "播放录音", color = "primary" })
    end

    if not _currentSaved then
      buttons[#buttons + 1] = button("保存文件", function()
        send_game("save", { name = make_save_name() })
      end, { icon = "save_alt", variant = "tonal" })
    else
      buttons[#buttons + 1] = chip("已保存", { color = "primary" })
    end

    buttons[#buttons + 1] = iconbutton("delete", function()
      local function do_discard()
        if _play and _play.kind == "file" then stop_saved_playback() end
        send_game("discard")
      end
      if _currentSaved and _currentSavedPath and _currentSavedPath ~= "" then
        confirm_delete("确定删除该录音并同步删除已保存的录音文件吗？", function()
          local ok, err = pcall(host.delete_file, _currentSavedPath)
          if not ok then
            _error = "删除已保存文件失败: " .. tostring(err)
            do_rebuild()
            return
          end
          local p = _currentSavedPath
          _currentSaved = false
          _currentSavedPath = nil
          if _play and _play.kind == "file" and _play.path == p then
            stop_saved_playback()
          end
          _error = nil
          refresh_saved()
          do_discard()
        end)
      else
        do_discard()
      end
    end, { tooltip = _currentSaved and "删除录音及已保存文件" or "丢弃录音", color = "error" })
  end

  -- 下载目录已保存录音列表: 不在页面构建时自动扫描, 也不在启动时读取。
  -- 只有用户主动读取/刷新或保存录音后才访问共享存储目录, 按需申请存储权限。
  local savedChildren = {
    text("保存目录: " .. (_saveDir or SAVE_DIR_FALLBACK), { size = 12, color = "onSurface" }),
    divider(),
  }
  local function saved_refresh_icon()
    return iconbutton("refresh", request_refresh_saved, { tooltip = "刷新已保存录音" })
  end
  if _saved == nil then
    savedChildren[#savedChildren + 1] = row({
      expanded(text("尚未读取已保存录音", { size = 13, color = "onSurface" })),
      saved_refresh_icon(),
    }, { cross = "center" })
  elseif _savedError then
    savedChildren[#savedChildren + 1] = row({
      expanded(text(_savedError, { size = 12, color = "error" })),
      saved_refresh_icon(),
    }, { cross = "center" })
  else
    local saved = _saved
    savedChildren[#savedChildren + 1] = row({
      expanded(text("共 " .. #saved .. " 条录音", { size = 12, color = "onSurface" })),
      saved_refresh_icon(),
    }, { cross = "center" })
    if #saved == 0 then
      savedChildren[#savedChildren + 1] = text("（暂无录音文件）", { size = 13, color = "onSurface" })
    else
      for _, f in ipairs(saved) do
        local active = _play and _play.kind == "file" and _play.path == f.path
        local iconName, tip, onTap = "play_arrow", "播放", nil
        if active and _play.playing then
          iconName, tip = "pause", "暂停播放"
          onTap = function()
            send_game("play_pause")
          end
        elseif active and _play.paused then
          iconName, tip = "play_arrow", "继续播放"
          onTap = function()
            send_game("play_resume")
          end
        else
          onTap = function() play_saved_file(f) end
        end

        local subText
        if active then
          subText = string.format("%s / %s",
            fmt_simple(_play.position or 0),
            fmt_simple(_play.duration or f.duration or 0))
        else
          subText = "时长 " .. fmt_duration(f.duration)
        end

        savedChildren[#savedChildren + 1] = row({
          icon("audiotrack", { color = active and "primary" or "onSurface" }),
          spacer(8),
          expanded(column({
            text(f.label, active and { size = 14, weight = "bold" } or { size = 14 }),
            text(subText, { size = 12, color = active and "primary" or "onSurface" }),
          }, { gap = 0 })),
          iconbutton(iconName, onTap, { tooltip = tip, color = "primary" }),
          iconbutton("delete_outline", function()
            confirm_delete("确定删除这条录音吗？", function()
              if active then
                if _play and _play.kind == "file" then
                  stop_saved_playback()
                else
                  send_game("play_stop")
                end
              end
              local ok, err = pcall(host.delete_file, f.path)
              if not ok then
                _error = "删除失败: " .. tostring(err)
              else
                _error = nil
                if _currentSavedPath == f.path then
                  _currentSaved = false
                  _currentSavedPath = nil
                end
                refresh_saved()
              end
              do_rebuild()
            end)
          end, { tooltip = "删除", color = "error" }),
        }, { cross = "center", gap = 4 })
      end
    end
  end

  local er = _error or ""

  -- 隐藏的 love 录音引擎画布: 放在页面顶层而不是卡片内部, 避免影响卡片布局。
  -- 1x1 + 透明, 只用来承载麦克风 / WAV 写入 / 回放进程。
  local engine = love{
    id = 0,
    game = GAME_PATH,
    width = 1,
    height = 1,
    keepalive = true,
    onEvent = on_game_event,
  }

  return {
    engine,
    card("录音机", {
      row({ text("", { bind = timeKey, size = 44, weight = "bold" }) }, { main = "center" }),
      row({ text("", { bind = statusKey, size = 14, color = "onSurface" }) }, { main = "center" }),
      spacer(16),
      row(buttons, { main = "center", gap = 12 }),
      #er > 0 and text(er, { size = 12, color = "error", align = "center" }) or nil,
    }, { padding = 20 }),

    card("已保存的录音", savedChildren, { padding = 16 }),
  }
end)
