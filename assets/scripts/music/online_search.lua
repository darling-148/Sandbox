local api = require("music.api_music")
local lrc = require("music.lrc")
local P   = require("sandbox.audio_player")("online")

local online = {}

local search_results = {}
local current_song = nil
-- 当前歌曲在 search_results 中的索引 (1 起; 0 = 未定位)。
-- 切歌必须用索引直接定位, 不能依赖 id 相等比较: id 一端 number 一端 string 时
-- 比较失败会退化成"下一首永远从第 1 首开始"。
local current_index = 0
local lyrics = nil
local current_duration = 0

-- 前向声明: 媒体按键回调需引用 play_online_song / next_online / prev_online (定义在下方),
-- 声明为 local 上值供闭包捕获。
local play_online_song
local next_online, prev_online

-- 每次切歌自增, 用于丢弃过期的异步取链接回包 (避免快速切歌时旧歌覆盖新歌)。
local request_seq = 0

-- ============================================================
-- Tools
-- ============================================================
local function fmt_time(sec)
  return lrc.format_time(sec)
end

-- ============================================================
-- Reactive keys
-- ============================================================
local KEYS = {
  title   = "online.title",  artists = "online.artists",
  album   = "online.album",  position = "online.position",
  position_val = "online.position_val",
  duration = "online.duration", duration_val = "online.duration_val",
  lyric_text = "online.lyric_text",
  lyric_status = "online.lyric_status",
  lyric_prev = "online.lyric_prev", lyric_next = "online.lyric_next",
  playing = "online.playing", art_url = "online.art_url",
  search_info = "online.search_info",
}

local function R(key, default)
  return reactive(key, default)
end

-- ============================================================
-- Progress/lyrics + page rebuild
-- ============================================================
local _rebuild = nil
local _ended = false

-- 与本地播放器相同的优化: 节流 + 去重, 避免音频状态帧触发大量 reactive 重绘。
local _last_state_ms = 0
local _last_pos_text, _last_pos_sec, _last_playing, _last_lyric_idx
-- 与本地播放器相同的进度条拖动/跳转保护, 避免旧 state 回包把滑块弹回。
local _seek_target = nil
local _seek_guard_until = 0
local _seek_seq = 0
local _ignore_pos_until_ms = 0

local function on_state_change()
  if _rebuild then _rebuild.set(_rebuild.get() + 1) end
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
  end
end)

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
  push_playing(true); _ended=false; P:updateMediaSession({ state = "playing" }); on_state_change()
end)
P:on("paused",  function() push_playing(false); P:updateMediaSession({ state = "paused" });  on_state_change() end)
P:on("resumed", function() push_playing(true);  P:updateMediaSession({ state = "playing" }); on_state_change() end)
P:on("stopped", function()
  _ended=true; push_playing(false)
  _seek_seq = _seek_seq + 1; _seek_target = nil; _seek_guard_until = 0
  _ignore_pos_until_ms = (host.now_ms and host.now_ms() or 0) + 600
  reset_position_ui()
  P:updateMediaSession({ state = "stopped" }); on_state_change()
end)
P:on("ended",   function()
  _ended=true; push_playing(false)
  _seek_seq = _seek_seq + 1; _seek_target = nil; _seek_guard_until = 0
  _ignore_pos_until_ms = (host.now_ms and host.now_ms() or 0) + 600
  reset_position_ui()
  P:updateMediaSession({ state = "stopped" }); on_state_change()
end)
P:on("error",   function(msg) on_state_change() end)

-- System media buttons. 命名以便播放开始时重新抢占系统会话 (与本地播放器共享唯一会话)。
local function media_button(action, position)
  if action == "play" then
    if current_song then
      if P.playing then -- already playing, nothing to do
      elseif _ended then _ended = false; play_online_song(current_song)
      else P:resume() end
    end
  elseif action == "pause" then P:pause()
  elseif action == "skip_next" then next_online()
  elseif action == "skip_prev" then prev_online()
  elseif action == "seek" then if position then P:seek(tonumber(position) or 0) end end
end
-- 注意: 不在此处注册媒体按键回调。模块加载时注册会从本地播放器手里抢走系统控件,
-- 导致本地音乐播放时通知栏的上一首/下一首失效。改为每次真正开始播放时再抢占。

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

function play_online_song(song, idx)
  if not song then return end
  _ended = false
  request_seq = request_seq + 1
  local myseq = request_seq
  P:stop()

  _seek_seq = _seek_seq + 1; _seek_target = nil; _seek_guard_until = 0
  _ignore_pos_until_ms = (host.now_ms and host.now_ms() or 0) + 600
  reset_position_ui()
  current_song = song
  if type(idx) == "number" and idx >= 1 then current_index = idx end
  -- 立即抢占系统媒体按键: 不等 get_url 异步回包。否则这期间按键仍指向本地播放器,
  -- 表现为"在线播放时通知栏上一首/下一首无效"。
  P:onMediaButton(media_button)
  lyrics = nil
  _last_lyric_idx = nil

  R(KEYS.title).set(song.name)
  R(KEYS.artists).set(song.artists)
  R(KEYS.album).set(song.album)
  R(KEYS.art_url).set(song.pic_url or "")
  R(KEYS.duration).set(fmt_time(song.duration_ms / 1000))
  R(KEYS.lyric_text).set("")
  R(KEYS.lyric_prev).set("")
  R(KEYS.lyric_next).set("")
  R(KEYS.lyric_status).set("")
  current_duration = song.duration_ms / 1000

  api.get_url(song.id, function(url, err)
    -- 快速切歌时, 只让最后一次请求生效, 否则先发后至的旧回包会把新歌顶掉。
    if myseq ~= request_seq then return end
    if url then
      api.get_lyric(song.id, function(lrc_text)
        if myseq ~= request_seq then return end
        if lrc_text and lrc_text ~= "" then
          local ok, parsed = pcall(lrc.parse, lrc_text)
          if ok and parsed and #parsed > 0 then
            lyrics = parsed
            _last_lyric_idx = nil
            apply_lyric_position(P.position or 0)
          end
        else
          R(KEYS.lyric_status).set("暂无歌词")
        end
      end)
      P:play(url)
      P:enableMediaSession({
        title    = song.name,
        artist   = song.artists,
        album    = song.album,
        duration = math.floor(current_duration),
        artwork  = song.pic_url,   -- 在线封面 URL
      })
      -- 在线播放器开始播放 → 抢占系统媒体按键回调 (从本地播放器手里接管)。
      P:onMediaButton(media_button)
    else
      host.toast("Failed to get playback URL")
    end
  end)
end

-- 在搜索结果中按当前歌曲定位, 找不到则返回 0。
local function current_result_index()
  local n = #search_results
  -- 首选播放时记下的索引, 直接定位, 彻底绕开 id 类型不一致的匹配问题。
  if current_index >= 1 and current_index <= n then return current_index end
  if not current_song then return 0 end
  for i, s in ipairs(search_results) do
    if s.id == current_song.id then return i end
  end
  return 0
end

-- 在搜索结果里前后切歌 (循环)。搜索结果为空时提示先搜索。
local function play_relative(delta)
  local n = #search_results
  if n == 0 then
    host.toast("Please search first")
    return
  end
  local idx = current_result_index()
  if idx == 0 then
    -- 当前歌曲不在本次搜索结果里: 下一首从第一首开始, 上一首从最后一首开始。
    idx = (delta >= 0) and 1 or n
  else
    idx = idx + delta
    if idx > n then idx = 1 elseif idx < 1 then idx = n end
  end
  play_online_song(search_results[idx], idx)
end

function next_online() play_relative(1) end
function prev_online() play_relative(-1) end

local function toggle_play_pause()
  if not current_song then host.toast("Please search first"); return end
  if P.playing then P:pause()
  elseif _ended then _ended = false; play_online_song(current_song)
  else P:resume() end
end

local function do_search(keyword)
  if not keyword or keyword == "" then host.toast("Enter a keyword"); return end
  search_results = {}
  current_index = 0
  R(KEYS.search_info).set("Searching...")
  local rv = state("online.results_version", 0)
  api.search(keyword, function(results, err)
    if results then
      search_results = results
      R(KEYS.search_info).set(#results > 0 and ("Found " .. #results) or "No results")
      rv.set(rv.get() + 1)
    else
      R(KEYS.search_info).set("Failed: " .. (err or "unknown"))
      rv.set(rv.get() + 1)
    end
  end)
end

-- ============================================================
-- Build UI
-- ============================================================

function online.build(ctx)
  R(KEYS.title, "")
  R(KEYS.artists, "")
  R(KEYS.album, "")
  R(KEYS.position, "00:00")
  R(KEYS.position_val, 0)
  R(KEYS.duration, "00:00")
  R(KEYS.duration_val, 0)
  R(KEYS.lyric_text, "")
  R(KEYS.lyric_status, "")
  R(KEYS.lyric_prev, "")
  R(KEYS.lyric_next, "")
  R(KEYS.playing, false)
  R(KEYS.art_url, "")
  R(KEYS.search_info, "")
  _rebuild = state("online.rebuild", 0)
  _rebuild.get()

  local keyword_st = state("online.keyword", "")
  state("online.results_version", 0)

  local r_playing = R(KEYS.playing)
  local r_art_url = R(KEYS.art_url)

  local seek_max = (P.duration > 0 and P.duration) or (current_duration > 0 and current_duration) or 1

  local function build_results()
    local items = {}
    for i, song in ipairs(search_results) do
      local is_cur = current_song and current_index == i
      table.insert(items, tile(song.name, {
        subtitle = song.artists .. (song.album ~= "" and (" \194\183 " .. song.album) or ""),
        icon     = is_cur and "play_circle" or "music_note",
        trailing = is_cur and icon("volume_up", { color = "primary", size = 18 }) or nil,
        onTap = function() play_online_song(song, i) end,
      }))
    end
    if #items == 0 then
      if R(KEYS.search_info).get() == "Searching..." then
        items = { row({ spinner(), spacer(8), text("Searching...", { color = "onSurface" }) }, { main = "center" }) }
      else
        items = { text("Enter a keyword to search", { color = "onSurface", align = "center", size = 13 }) }
      end
    end
    return column(items, { gap = 0 })
  end

  local function build_now_playing()
    if not current_song then
      return column({
        divider(), spacer(16),
        center(text("Select a song to play", { color = "onSurface", size = 14 })),
        spacer(16),
      })
    end

    local art_comp
    local art = r_art_url.get()
    if art ~= "" then art_comp = image(art, { width = 160, height = 160 })
    else art_comp = icon("album", { size = 80, color = "onSurface" }) end

    local play_btn
    if r_playing.get() then
      play_btn = inkwell(
        icon("pause_circle", { size = 56, color = "primary" }),
        { onTap = toggle_play_pause })
    else
      play_btn = inkwell(
        icon("play_circle", { size = 56, color = "primary" }),
        { onTap = toggle_play_pause })
    end

    return column({
      divider(), spacer(8),
      text("Now Playing", { size = 13, color = "primary", weight = "bold" }),
      spacer(8),
      row({
        center(art_comp), spacer(12),
        expanded(column({
          text("", { bind = KEYS.title, size = 16, weight = "bold", maxLines = 2, ellipsis = true }),
          spacer(2),
          text("", { bind = KEYS.artists, size = 13, color = "onSurface", maxLines = 1 }),
          text("", { bind = KEYS.album, size = 12, color = "onSurface", maxLines = 1 }),
        }, { gap = 0 })),
      }),
      spacer(8),
      text("\226\148\128\226\148\128 Lyrics \226\148\128\226\148\128", { size = 11, color = "onSurface", align = "center" }),
      text("", { bind = KEYS.lyric_status, size = 10, color = "onSurface", align = "center", maxLines = 1, ellipsis = true }),
      spacer(4),
      text("", { bind = KEYS.lyric_prev, size = 12, color = "onSurface", align = "center", maxLines = 1, ellipsis = true }),
      spacer(2),
      text("", { bind = KEYS.lyric_text, size = 14, color = "primary", weight = "bold", align = "center", maxLines = 1, ellipsis = true }),
      spacer(2),
      text("", { bind = KEYS.lyric_next, size = 12, color = "onSurface", align = "center", maxLines = 1, ellipsis = true }),
      spacer(8),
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
        iconbutton("skip_previous", prev_online, { tooltip = "\228\184\138\228\184\128\233\166\150", color = "onSurface" }),
        spacer(20),
        play_btn,
        spacer(20),
        iconbutton("skip_next", next_online, { tooltip = "\228\184\139\228\184\128\233\166\150", color = "onSurface" }),
      }, { main = "center" }),
      spacer(8),
    }, { gap = 0 })
  end

  return column({
    row({
      expanded(textfield({
        hint = "Search songs...",
        value = keyword_st.get(),
        onChanged = function(v) keyword_st.set(v) end,
      })),
      spacer(8),
      iconbutton("search", function() do_search(keyword_st.get()) end, { tooltip = "Search" }),
    }, { gap = 0 }),
    spacer(8),
    text("", { bind = KEYS.search_info, size = 11, color = "onSurface" }),
    spacer(4),
    build_now_playing(),
    build_results(),
  }, { gap = 0 })
end

function online.dispose()
  _seek_seq = _seek_seq + 1
  P:stop()
  P:disableMediaSession()
  current_index = 0
end

return online
