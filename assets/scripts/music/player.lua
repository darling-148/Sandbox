local lrc = require("music.lrc")
local P   = require("sandbox.audio_player")("player")

local player = {}

local playlist = {}
local current_index = 0
local music_dir = host.get("player.music_dir") or ""
local current_duration = 0
local lyrics = nil

-- 前向声明: 下方媒体按键回调 (media_button) 需引用这些播放控制函数,
-- 而它们在文件后面才定义。声明为 local 上值, 使闭包正确捕获 (否则会被当成 nil 全局)。
local play_index, next_song, prev_song

-- ============================================================
-- Tools
-- ============================================================
local function fmt_time(sec)
  return require("music.lrc").format_time(sec)
end

local AUDIO_EXTS = {
  mp3 = true, flac = true, wav = true, ogg = true,
  m4a = true, aac = true, wma = true, opus = true,
  ape = true, aiff = true, aif = true,
}

local COVER_NAMES = {
  "cover.jpg", "cover.png", "cover.webp",
  "folder.jpg", "folder.png",
  "album.jpg", "album.png",
  "AlbumArt.jpg", "AlbumArt.png",
  "front.jpg", "front.png",
  "Cover.jpg", "Cover.png",
}

local function get_ext(filename)
  local ext = filename:match("%.([^%.]+)$")
  return ext and ext:lower() or ""
end

local function is_audio_file(filename)
  return AUDIO_EXTS[get_ext(filename)] == true
end

local function find_cover_art(music_path)
  local dir = music_path:match("^(.*)/")
  if not dir then return nil end
  for _, name in ipairs(COVER_NAMES) do
    local p = dir .. "/" .. name
    if host.exists(p) then return p end
  end
  return nil
end

local function find_lrc_file(music_path)
  local base = music_path:gsub("%.[^%.]+$", "")
  local p = base .. ".lrc"
  if host.exists(p) then return p end
  p = base .. ".LRC"
  if host.exists(p) then return p end
  return nil
end

-- ============================================================
-- Reactive keys
-- ============================================================
local KEYS = {
  title     = "player.title",
  artist    = "player.artist",
  album     = "player.album",
  position  = "player.position",
  position_val = "player.position_val",
  duration  = "player.duration",
  duration_val = "player.duration_val",
  playing   = "player.playing",
  art_path  = "player.art_path",
  lyric_text = "player.lyric_text",
  lyric_prev = "player.lyric_prev",
  lyric_next = "player.lyric_next",
  music_dir = "player.music_dir",
  song_count = "player.song_count",
  backend   = "player.backend",
}

local function R(key, default)
  return reactive(key, default)
end

-- ============================================================
-- Progress/lyrics + page rebuild
-- ============================================================
local _rebuild = nil
local _ended = false

-- 播放进度事件可能非常频繁 (每个音频状态帧都会触发)。若每次都 set reactive,
-- 会引发大量无意义的 Flutter 重绘, 导致播放时整个 App 卡顿。这里做两级优化:
--   1) 节流: 最多每 300ms 处理一次状态事件;
--   2) 去重: 只有格式化后的秒数 / 歌词行真正变化时才 set。
local _last_state_ms = 0
local _last_pos_text, _last_pos_sec, _last_playing, _last_lyric_idx
-- 进度条拖动/跳转保护:
--   * _seek_target + _seek_guard_until: 跳转发出后忽略旧播放位置的状态回包, 直到引擎
--     回报接近目标位置或超时, 避免滑块被旧位置弹回。
--   * _ignore_pos_until_ms: 歌曲停止/结束时短暂忽略残余 state 位置回包, 防止进度条
--     被末尾位置重新拉回末端而不归零。
local _seek_target = nil
local _seek_guard_until = 0
local _seek_seq = 0
local _ignore_pos_until_ms = 0

local function on_state_change()
  if _rebuild then _rebuild.set(_rebuild.get() + 1) end
end

-- 唱片旋转动画: 播放中驱动唱片角度持续转动 (33⅓ 转/分 ≈ 3.49 rad/s)
local _spin_angle = 0
local _spin_timer = nil
local _spin_visible = true
local _last_spin_ms = 0
local SPIN_SPEED = 3.49

local function spin_tick()
  local now = host.now_ms and host.now_ms() or 0
  local dt = (_last_spin_ms > 0) and ((now - _last_spin_ms) / 1000) or 0.04
  _last_spin_ms = now
  if dt < 0 then dt = 0 end
  if dt > 0.2 then dt = 0.2 end
  _spin_angle = (_spin_angle + SPIN_SPEED * dt) % (math.pi * 2)
  on_state_change()
end

local function start_spin()
  if _spin_timer or not _spin_visible then return end
  _last_spin_ms = host.now_ms and host.now_ms() or 0
  _spin_timer = host.interval(40, spin_tick)
end

local function stop_spin()
  if _spin_timer then
    host.clear_interval(_spin_timer)
    _spin_timer = nil
  end
  _last_spin_ms = 0
end

local function sync_spin()
  if _spin_visible and P.playing then start_spin() else stop_spin() end
end

local function reset_position_ui()
  _last_pos_text = fmt_time(0)
  _last_pos_sec = 0
  R(KEYS.position).set(_last_pos_text)
  R(KEYS.position_val).set(0)
end

P:on("state", function(data)
  local now = host.now_ms and host.now_ms() or 0
  if now - _last_state_ms < 300 then return end
  _last_state_ms = now

  local pos = tonumber(data.position) or 0
  local dur = tonumber(data.duration) or 0
  if dur > 0 and dur ~= current_duration then
    current_duration = dur
    R(KEYS.duration).set(fmt_time(dur))
    R(KEYS.duration_val).set(dur)
    -- 时长变化时重建一次, 让进度条 max 及时更新 (本地歌曲扫描时 duration=0)
    on_state_change()
  end

  local skip_pos = now < _ignore_pos_until_ms
  if _seek_target then
    if now <= _seek_guard_until then
      if math.abs(pos - _seek_target) <= 0.75 then
        _seek_target = nil
      else
        skip_pos = true
      end
    else
      _seek_target = nil
    end
  end

  if not skip_pos then
    local pos_text = fmt_time(pos)
    if pos_text ~= _last_pos_text then
      _last_pos_text = pos_text
      R(KEYS.position).set(pos_text)
    end

    -- 进度条按整秒更新即可, 避免每帧推动 Slider 重绘。
    local pos_sec = math.floor(pos)
    if pos_sec ~= _last_pos_sec then
      _last_pos_sec = pos_sec
      R(KEYS.position_val).set(pos)
    end

    if lyrics and #lyrics > 0 then
      local idx = lrc.find_index(lyrics, pos)
      if idx and idx ~= _last_lyric_idx then
        _last_lyric_idx = idx
        R(KEYS.lyric_text).set(lyrics[idx].text)
        R(KEYS.lyric_prev).set(idx > 1 and lyrics[idx - 1].text or "")
        R(KEYS.lyric_next).set(idx < #lyrics and lyrics[idx + 1].text or "")
      end
    end
  end

  local playing = data.playing == true
  if playing ~= _last_playing then
    _last_playing = playing
    R(KEYS.playing).set(playing)
    if playing then start_spin() else stop_spin() end
  end
end)

-- 拖动进度条: 立即反馈 UI (位置即时跟手), 稍作防抖后只发送最终 seek, 并加保护窗
-- 避免引擎仍在途的旧状态把滑块弹回。
local function seek_to(v)
  v = tonumber(v) or 0
  if v < 0 then v = 0 end
  local dur = (P.duration > 0 and P.duration) or current_duration
  if dur and dur > 0 and v > dur then v = dur end

  _seek_seq = _seek_seq + 1
  local seq = _seek_seq
  local now = host.now_ms and host.now_ms() or 0
  _seek_target = v
  _seek_guard_until = now + 1500

  local pos_text = fmt_time(v)
  if pos_text ~= _last_pos_text then
    _last_pos_text = pos_text
    R(KEYS.position).set(pos_text)
  end
  _last_pos_sec = math.floor(v)
  R(KEYS.position_val).set(v)

  host.delay(60, function()
    if seq ~= _seek_seq then return end
    _seek_target = v
    _seek_guard_until = (host.now_ms and host.now_ms() or 0) + 1500
    P:seek(v)
  end)
end

local function push_playing(v)
  if v ~= _last_playing then
    _last_playing = v
    R(KEYS.playing).set(v)
  end
end

P:on("started", function()
  _seek_target = nil; _seek_guard_until = 0; _ignore_pos_until_ms = 0
  push_playing(true); _ended=false; P:updateMediaSession({ state = "playing" }); sync_spin(); on_state_change()
end)
P:on("paused",  function() push_playing(false); P:updateMediaSession({ state = "paused" });  sync_spin(); on_state_change() end)
P:on("resumed", function() push_playing(true);  P:updateMediaSession({ state = "playing" }); sync_spin(); on_state_change() end)
P:on("stopped", function()
  _ended=true; push_playing(false)
  _seek_seq = _seek_seq + 1; _seek_target = nil; _seek_guard_until = 0
  _ignore_pos_until_ms = (host.now_ms and host.now_ms() or 0) + 600
  reset_position_ui()
  P:updateMediaSession({ state = "stopped" }); sync_spin(); on_state_change()
end)
P:on("ended",   function()
  _ended=true; push_playing(false)
  _seek_seq = _seek_seq + 1; _seek_target = nil; _seek_guard_until = 0
  _ignore_pos_until_ms = (host.now_ms and host.now_ms() or 0) + 600
  reset_position_ui()
  P:updateMediaSession({ state = "stopped" }); sync_spin(); on_state_change()
  -- 本地歌曲播放完毕自动切换下一首 (最后一首回到第一首)。
  -- 只响应 ended (自然播完); stopped 是主动停止, 不触发自动切歌。
  if #playlist > 0 then next_song() end
end)
P:on("error",   function(msg) on_state_change() end)

-- System media buttons. 命名以便播放开始时重新抢占系统会话 (整个 App 只有一个系统媒体
-- 会话, 本地播放器与在线搜索共享它; 谁在播放谁就抢占按键回调)。
local function media_button(action, position)
  if action == "play" then
    if #playlist > 0 then
      if current_index == 0 then play_index(1)
      elseif _ended then _ended = false; P:play(playlist[current_index].path)
      else P:resume() end
    end
  elseif action == "pause" then P:pause()
  elseif action == "skip_next" then next_song()
  elseif action == "skip_prev" then prev_song()
  elseif action == "seek" then if position then P:seek(tonumber(position) or 0) end end
end
P:onMediaButton(media_button)

-- ============================================================
-- Playback control
-- ============================================================

local function apply_lyric_position(pos)
  if not lyrics or #lyrics == 0 then
    _last_lyric_idx = nil
    R(KEYS.lyric_text).set("")
    R(KEYS.lyric_prev).set("")
    R(KEYS.lyric_next).set("")
    return
  end
  local idx = lrc.find_index(lyrics, pos or 0)
  if idx then
    _last_lyric_idx = idx
    R(KEYS.lyric_text).set(lyrics[idx].text)
    R(KEYS.lyric_prev).set(idx > 1 and lyrics[idx - 1].text or "")
    R(KEYS.lyric_next).set(idx < #lyrics and lyrics[idx + 1].text or "")
  else
    _last_lyric_idx = nil
    R(KEYS.lyric_text).set("")
    R(KEYS.lyric_prev).set("")
    R(KEYS.lyric_next).set("")
  end
end

local function set_lyrics_from_text(text)
  if not text or text == "" then return false end
  local ok, parsed = pcall(lrc.parse, text)
  if ok and parsed and #parsed > 0 then
    lyrics = parsed
    _last_lyric_idx = nil
    apply_lyric_position(P.position or 0)
    return true
  end
  return false
end

function play_index(idx)
  if idx < 1 or idx > #playlist then return end
  _ended = false
  if current_index > 0 then P:stop() end

  current_index = idx
  local song = playlist[idx]

  _seek_seq = _seek_seq + 1; _seek_target = nil; _seek_guard_until = 0
  _ignore_pos_until_ms = (host.now_ms and host.now_ms() or 0) + 600
  reset_position_ui()
  current_duration = song.duration or 0
  lyrics = nil
  _last_lyric_idx = nil

  R(KEYS.title).set(song.title)
  R(KEYS.artist).set(song.artist)
  R(KEYS.album).set(song.album)
  R(KEYS.duration).set(fmt_time(current_duration))
  R(KEYS.lyric_text).set("")
  R(KEYS.lyric_prev).set("")
  R(KEYS.lyric_next).set("")

  local art = song.art_path or find_cover_art(song.path)
  if art then song.art_path = art; R(KEYS.art_path).set(art)
  else R(KEYS.art_path).set("") end

  local lrc_path = song.lrc_path or find_lrc_file(song.path)
  if lrc_path then
    song.lrc_path = lrc_path
    local ok, content = pcall(host.read_file, lrc_path)
    if ok and content then set_lyrics_from_text(content) end
  end

  P:play(song.path)
  P:enableMediaSession({
    title    = song.title,
    artist   = song.artist,
    album    = song.album,
    duration = current_duration,
    artwork  = song.art_path,   -- 本地封面文件 (find_cover_art 得到)
  })
  -- 本地播放器开始播放 → 抢占系统媒体按键回调 (从在线搜索手里接管)。
  P:onMediaButton(media_button)
end

local function toggle_play_pause()
  if #playlist == 0 then host.toast("\232\175\183\229\133\136\230\137\171\230\143\143\233\159\179\228\185\144\231\155\174\229\189\149"); return end
  if current_index == 0 then play_index(1); return end
  if P.playing then P:pause()
  elseif _ended then _ended = false; P:play(playlist[current_index].path)
  else P:resume() end
end

function next_song()
  if #playlist == 0 then return end
  local idx = current_index + 1
  if idx > #playlist then idx = 1 end
  play_index(idx)
end

function prev_song()
  if #playlist == 0 then return end
  local idx = current_index - 1
  if idx < 1 then idx = #playlist end
  play_index(idx)
end

-- ============================================================
-- Scan directory
-- ============================================================

local function rescan_and_rebuild()
  if music_dir == "" then return end
  local root = tostring(music_dir):gsub("/+$", "")
  local root_prefix = root .. "/"
  local files = {}
  local visited = {}
  local max_depth = 32

  -- 递归扫描所选目录及其所有子目录中的音频文件
  local function scan(dir, depth)
    if depth > max_depth then return end
    local norm = tostring(dir):gsub("/+$", "")
    if visited[norm] then return end
    visited[norm] = true
    local ok, items = pcall(host.list_dir, dir)
    if not ok or type(items) ~= "table" then return end
    for _, it in ipairs(items) do
      local name = tostring(it.name or "")
      if name ~= "" and name ~= "." and name ~= ".." then
        local full = it.path or (norm .. "/" .. name)
        if it.isDir then
          scan(full, depth + 1)
        elseif is_audio_file(name) then
          local rel = full
          if full:sub(1, #root_prefix) == root_prefix then
            rel = full:sub(#root_prefix + 1)
          end
          table.insert(files, {
            path = full, name = name, rel = rel,
            title = name:gsub("%.[^%.]+$", ""),
            artist = "\230\156\170\231\159\165\232\137\186\230\156\175\229\174\182",
            album = "", duration = 0,
            lrc_path = nil, art_path = nil,
          })
        end
      end
    end
  end
  scan(root, 0)

  table.sort(files, function(a, b)
    return tostring(a.rel):lower() < tostring(b.rel):lower()
  end)

  playlist = files
  current_index = 0; lyrics = nil
  R(KEYS.lyric_text).set("")
  R(KEYS.lyric_prev).set("")
  R(KEYS.lyric_next).set("")
  P:stop()

  R(KEYS.song_count).set(#files .. " \233\166\150")

  if #files > 0 then
    for _, song in ipairs(files) do
      song.lrc_path = find_lrc_file(song.path)
      song.art_path = find_cover_art(song.path)
    end
    host.toast("\229\183\178\230\137\171\230\143\143\229\136\176 " .. #files .. " \233\166\150\230\173\140\230\155\178")
  else
    host.toast("\230\156\170\230\137\190\229\136\176\233\159\179\228\185\144\230\150\135\228\187\182")
  end
end

-- ============================================================
-- 目录选择器: 浏览点选音乐目录 (对话框内逐级进入, 底部保留手动输入兜底)
-- ============================================================
local function pick_dir_dialog(on_pick)
  local function apply(path)
    path = path and tostring(path):match("^%s*(.-)%s*$") or ""
    if path == "" then return end
    if not host.exists(path) then host.toast("路径不存在: " .. path); return end
    on_pick(path)
    host.toast("音乐目录: " .. path)
  end
  local cur = state("music.pickdir", music_dir ~= "" and music_dir or "/storage/emulated/0")
  local rev = state("music.pickdir.rev", 0)
  host.dialog({
    title = "选择音乐目录",
    build = function()
      rev.get()
      local path = cur.get()
      local ok, items = pcall(host.list_dir, path)
      local entries = (ok and items) or {}
      table.sort(entries, function(a, b)
        if a.isDir ~= b.isDir then return a.isDir end
        return tostring(a.name) < tostring(b.name)
      end)
      local rows = {}
      local parent = path:match("^(.*)/[^/]+$")
      if parent then
        rows[#rows + 1] = tile("上一级", {
          icon = "arrow_upward",
          onTap = function() cur.set(parent); rev.set(rev.get() + 1) end,
        })
      end
      for _, e in ipairs(entries) do
        if e.isDir then
          rows[#rows + 1] = tile(tostring(e.name), {
            icon = "folder_outlined",
            onTap = function()
              cur.set(e.path or (path .. "/" .. tostring(e.name))); rev.set(rev.get() + 1)
            end,
          })
        end
      end
      if #rows == 0 then
        rows[#rows + 1] = padding(text("(没有子文件夹)", { size = 12, color = "onSurface" }), 12)
      end
      return column({
        row({
          expanded(text(path, { size = 12, color = "onSurface", maxLines = 2, ellipsis = true })),
          iconbutton("home_outlined", function()
            local d = host.exists("/storage/emulated/0/Music") and "/storage/emulated/0/Music" or "/storage/emulated/0"
            cur.set(d); rev.set(rev.get() + 1)
          end, { tooltip = "回到默认目录" }),
        }, { cross = "center" }),
        spacer(8),
        box({ height = 190, child = scroll({ column(rows) }) }),
      })
    end,
    actions = {
      { label = "取消", variant = "text", color = "#000000" },
      { label = "选择此目录", variant = "text", color = "#000000", onTap = function()
        local p = cur.get()
        host.close_dialog()
        apply(p)
      end },
    },
  })
end

-- ============================================================
-- Build UI
-- ============================================================

local function build_vinyl_art(art_path, playing)
  local label
  if art_path ~= "" then
    label = clip(image(art_path, { width = 48, height = 48 }), { shape = "circle", radius = 24 })
  else
    label = box({
      width = 48, height = 48,
      child = center(icon("music_note", { size = 20, color = "white" })),
      style = { bg = "#5b3a8a", radius = 24 },
    })
  end

  local disc = box({
    width = 95, height = 95,
    style = {
      rotate = _spin_angle,
      radius = 47.5,
      bg = "#0b0b0b",
      border = "#2a2a2a",
      borderWidth = 2,
    },
    child = stack({
      box({ width = 95, height = 95 }),
      positioned(box({ width = 85, height = 85, style = { radius = 42.5, bg = "#111111", border = "#2b2b2b", borderWidth = 1 } }), { left = 5, top = 5 }),
      positioned(box({ width = 74, height = 74, style = { radius = 37, bg = "#161616", border = "#242424", borderWidth = 1 } }), { left = 10.5, top = 10.5 }),
      positioned(box({ width = 63, height = 63, style = { radius = 31.5, bg = "#101010", border = "#2d2d2d", borderWidth = 1 } }), { left = 16, top = 16 }),
      positioned(label, { left = 23.5, top = 23.5 }),
      positioned(box({ width = 48, height = 48, style = { radius = 24, border = "#55FFFFFF", borderWidth = 1 } }), { left = 23.5, top = 23.5 }),
      positioned(box({ width = 7, height = 7, style = { radius = 3.5, bg = "#dcdcdc", border = "#8a8a8a", borderWidth = 1 } }), { left = 44, top = 44 }),
    }),
  })

  local arm_angle = playing and 0.62 or -0.14
  local tonearm = positioned(box({
    width = 90, height = 90,
    style = { rotate = arm_angle },
    child = stack({
      box({ width = 90, height = 90 }),
      positioned(box({ width = 4, height = 41, style = { bg = "#c9c9c9", radius = 2, shadow = { color = "#44000000", blur = 2, dx = 1, dy = 1 } } }), { left = 43, top = 45 }),
      positioned(box({
        width = 16, height = 16,
        child = center(box({ width = 6, height = 6, style = { bg = "#444444", radius = 3 } })),
        style = { bg = "#d8d8d8", radius = 8, border = "#9a9a9a", borderWidth = 1, shadow = { color = "#55000000", blur = 4, dy = 2 } },
      }), { left = 37, top = 37 }),
      positioned(box({ width = 13, height = 8, style = { bg = "#e6e6e6", radius = 3, border = "#8a8a8a", borderWidth = 1, shadow = { color = "#44000000", blur = 2, dy = 1 } } }), { left = 38.5, top = 81 }),
      positioned(box({ width = 3, height = 3, style = { bg = "#333333", radius = 1.5 } }), { left = 43.5, top = 87.5 }),
    }),
  }), { left = 65, top = -5 })

  return box({
    width = 125, height = 120,
    child = stack({
      box({ width = 125, height = 120 }),
      positioned(box({ width = 95, height = 95, style = { radius = 47.5, bg = "#0b0b0b", shadow = { color = "#66000000", blur = 8, dy = 3 } } }), { left = 3, top = 12.5 }),
      positioned(disc, { left = 3, top = 12.5 }),
      tonearm,
    }),
  })
end

function player.build(ctx)
  local r_title     = R(KEYS.title, "\233\128\137\230\139\169\228\184\128\233\166\150\230\173\140\230\155\178")
  local r_artist    = R(KEYS.artist, "")
  local r_album     = R(KEYS.album, "")
  local r_playing   = R(KEYS.playing, false)
  local r_art_path  = R(KEYS.art_path, "")
  local r_music_dir = R(KEYS.music_dir, music_dir)
  R(KEYS.position, "00:00")
  R(KEYS.position_val, 0)
  R(KEYS.duration, "00:00")
  R(KEYS.duration_val, 0)
  R(KEYS.lyric_text, "")
  R(KEYS.lyric_prev, "")
  R(KEYS.lyric_next, "")
  R(KEYS.song_count, "0 \233\166\150")
  R(KEYS.backend, "Love Audio")
  _rebuild = state("player.rebuild", 0)
  _rebuild.get()

  local view_st = state("player.view", "player")

  -- seek slider: max from known duration (updated on song change via rebuild)
  local seek_max = (P.duration > 0 and P.duration) or (current_duration > 0 and current_duration) or 1

  local function build_playlist_view()
    local items = {}
    for i, song in ipairs(playlist) do
      local is_cur = (i == current_index)
      table.insert(items, tile(song.title, {
        subtitle = song.artist .. (song.album ~= "" and (" \194\183 " .. song.album) or ""),
        icon     = is_cur and "play_circle" or "music_note",
        trailing = is_cur and icon("volume_up", { color = "primary", size = 18 }) or nil,
        onTap = function() play_index(i); view_st.set("player") end,
      }))
    end
    if #items == 0 then
      items = {
        text("\230\146\173\230\148\190\229\136\151\232\161\168\228\184\186\231\169\186", { color = "onSurface", align = "center" }),
        text("\232\175\183\229\133\136\230\137\171\230\143\143\233\159\179\228\185\144\231\155\174\229\189\149", { color = "onSurface", align = "center", size = 13 }),
      }
    end
    return column(items, { gap = 0 })
  end

  local function build_player_view()
    local has_song = (current_index > 0 and #playlist > 0)

    local art_comp = build_vinyl_art(r_art_path.get(), r_playing.get())

    local play_pause_btn
    if r_playing.get() then
      play_pause_btn = inkwell(
        icon("pause_circle", { size = 56, color = "primary" }),
        { onTap = toggle_play_pause })
    else
      play_pause_btn = inkwell(
        icon("play_circle", { size = 56, color = "primary" }),
        { onTap = toggle_play_pause })
    end

    local lyrics_section
    if has_song then
      lyrics_section = column({
        divider(), spacer(6),
        text("── 歌词 ──", { size = 12, color = "onSurface", align = "center" }),
        spacer(6),
        text("", { bind = KEYS.lyric_prev, size = 13, color = "onSurface", align = "center", maxLines = 1, ellipsis = true }),
        spacer(4),
        text("", { bind = KEYS.lyric_text, size = 16, color = "primary", weight = "bold", align = "center", maxLines = 1, ellipsis = true }),
        spacer(4),
        text("", { bind = KEYS.lyric_next, size = 13, color = "onSurface", align = "center", maxLines = 1, ellipsis = true }),
        spacer(8),
      }, { gap = 0 })
    else
      lyrics_section = column({
        divider(), spacer(20),
        text("\230\154\130\230\151\160\230\173\140\232\175\141", { size = 13, color = "onSurface", align = "center" }),
        spacer(20),
      })
    end

    return column({
      center(card({ padding(center(art_comp), 8) })),
      spacer(8),
      center(column({
        text("", { bind = KEYS.title, size = 18, weight = "bold", align = "center", maxLines = 1, ellipsis = true }),
        spacer(2),
        row({
          text("", { bind = KEYS.artist, size = 14, color = "onSurface", maxLines = 1, ellipsis = true }),
          text("", { bind = KEYS.album,  size = 14, color = "onSurface", maxLines = 1, ellipsis = true }),
        }, { main = "center", gap = 8 }),
      }, { gap = 0 })),
      spacer(16),
      padding(
        row({
          text("", { bind = KEYS.position, size = 11, color = "onSurface" }),
          spacer(6),
          expanded(slider({
            bind = KEYS.position_val,
            min = 0,
            max = seek_max,
            onChanged = function(v) seek_to(v) end,
          })),
          spacer(6),
          text("", { bind = KEYS.duration, size = 11, color = "onSurface" }),
        }),
        { h = 0, v = 0 }),
      spacer(4),
      row({
        iconbutton("skip_previous", prev_song, { tooltip = "\228\184\138\228\184\128\233\166\150", color = "onSurface" }),
        spacer(20),
        play_pause_btn,
        spacer(20),
        iconbutton("skip_next", next_song, { tooltip = "\228\184\139\228\184\128\233\166\150", color = "onSurface" }),
      }, { main = "center" }),
      spacer(4),
      lyrics_section,
    }, { gap = 0 })
  end

  local top_bar = row({
    iconbutton("folder_open", function()
      pick_dir_dialog(function(path)
        music_dir = path
        host.set("player.music_dir", path)
        r_music_dir.set(path)
        rescan_and_rebuild()
      end)
    end, { tooltip = "\232\174\190\231\189\174\233\159\179\228\185\144\231\155\174\229\189\149" }),
    expanded(column({
      text("\233\159\179\228\185\144\230\146\173\230\148\190\229\153\168", { size = 18, weight = "bold" }),
      text("", { bind = KEYS.song_count, size = 11, color = "onSurface" }),
    }, { gap = 0 })),
    function()
      if view_st.get() == "player" then
        return iconbutton("queue_music", function() view_st.set("playlist"); stop_spin() end, { tooltip = "\230\146\173\230\148\190\229\136\151\232\161\168" })
      else
        return iconbutton("album", function() view_st.set("player"); sync_spin() end, { tooltip = "\230\173\163\229\156\168\230\146\173\230\148\190" })
      end
    end,
  }, { gap = 8 })

  if view_st.get() == "player" then
    return column({ top_bar, divider(), build_player_view() }, { gap = 0 })
  else
    return column({
      top_bar, divider(),
      function()
        if music_dir == "" then
          return button("\232\174\190\231\189\174\233\159\179\228\185\144\231\155\174\229\189\149", function()
            pick_dir_dialog(function(path)
              music_dir = path; host.set("player.music_dir", path)
              r_music_dir.set(path); rescan_and_rebuild()
            end)
          end, { variant = "outlined", icon = "folder_open" })
        else
          return row({
            button("选择目录", function()
              pick_dir_dialog(function(path)
                music_dir = path; host.set("player.music_dir", path)
                r_music_dir.set(path); rescan_and_rebuild()
              end)
            end, { variant = "outlined", icon = "folder_open" }),
            spacer(8),
            button("\233\135\141\230\150\176\230\137\171\230\143\143", rescan_and_rebuild, { variant = "tonal", icon = "refresh" }),
          })
        end
      end,
      spacer(8),
      padding(
        row({
          icon("folder_open", { size = 18, color = "onSurface" }),
          spacer(6),
          expanded(text("", { bind = KEYS.music_dir, size = 15, color = "onSurface", maxLines = 2, ellipsis = true })),
        }, { cross = "center" }),
        { h = 12, v = 4 }
      ),
      spacer(4),
      build_playlist_view(),
    }, { gap = 0 })
  end
end

function player.set_visible(v)
  _spin_visible = v and true or false
  if _spin_visible then
    if P.playing then start_spin() end
  else
    stop_spin()
  end
end

function player.dispose()
  _seek_seq = _seek_seq + 1
  stop_spin()
  if current_index > 0 then P:stop() end
  P:disableMediaSession()
end

return player
