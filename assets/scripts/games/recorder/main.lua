-- 录音器引擎（运行在独立 love 进程中）
-- 与 UI 通过 love_host 双向通信:
--   UI -> 游戏: start / pause / resume / stop / discard / save /
--               play_current / play_file / play_pause / play_resume / play_stop / ping
--   游戏 -> UI: rec_ready / rec_started / rec_state / rec_paused / rec_resumed /
--               rec_stopped / rec_discarded / rec_error /
--               rec_saved / rec_save_fallback / play_state / play_end
-- 录音引擎运行期间不向 Lua 日志输出任何 print 信息
print = function() end

local host = require("love_host")
local ffi = require("ffi")

local RATE = 44100
local BITS = 16
local CHANS = 1

local rec = nil           -- 当前录音: {device, rate, bits, chans, running, paused, position, chunks}
local currentNorm = nil   -- 归一化后的当前录音 SoundData (用于回放和保存)
local currentDur = 0

local playSource = nil
local playInfo = nil      -- {kind="current"|"file", path=..., duration=...}
local playPaused = false
local playEverPlayed = false

local recTimer = 0
local playTimer = 0

local function emit(typ, data)
  host.emit(typ, data or {})
end

-- ============================================================
-- 录音设备
-- ============================================================
local function get_mic()
  if love.audio.getRecordingDevices == nil then
    return nil, "getRecordingDevices not available"
  end
  local ok, devices = pcall(love.audio.getRecordingDevices)
  if not ok or type(devices) ~= "table" or next(devices) == nil then
    return nil, "no recording device"
  end
  return devices[1]
end

local function drain_once(r)
  if not r or not r.device or not r.running then return end
  local ok, result = pcall(r.device.getData, r.device)
  if not ok or result == nil then return end
  local ok2, spc = pcall(result.getSampleCount, result)
  if not (ok2 and type(spc) == "number" and spc > 0) then return end
  r.chunks[#r.chunks + 1] = result
  r.position = r.position + spc / r.rate
end

local function sd_ffi_ptr(sd)
  local ok, ptr = pcall(function()
    return sd:getFFIPointer()
  end)
  if ok and ptr ~= nil then return ptr end
  return nil
end

-- 把合并后的录音做峰值归一化(麦克风原始信号通常很小; 最大放大 16 倍)
local function normalize_sd(sd)
  local n = sd:getSampleCount()
  if n <= 0 then return nil end
  local ptrRaw = sd_ffi_ptr(sd)
  local out = love.sound.newSoundData(n, sd:getSampleRate(), sd:getBitDepth(), sd:getChannelCount())
  if ptrRaw then
    local inPtr = ffi.cast("int16_t*", ptrRaw)
    local outPtr = ffi.cast("int16_t*", sd_ffi_ptr(out))
    local peak = 0
    for i = 0, n - 1 do
      local v = inPtr[i]
      if v < 0 then v = -v end
      if v > peak then peak = v end
    end
    local gain = 1.0
    if peak > 0 then
      gain = 30000.0 / peak
      if gain > 16.0 then gain = 16.0 end
      if gain < 1.0 then gain = 1.0 end
    end
    if gain == 1.0 then
      ffi.copy(outPtr, inPtr, n * 2)
    else
      for i = 0, n - 1 do
        local v = inPtr[i] * gain
        if v > 32767 then v = 32767 elseif v < -32768 then v = -32768 end
        outPtr[i] = math.floor(v)
      end
    end
  else
    -- 兜底: 没有 FFI 指针时用 getSample/setSample
    local peak = 0
    for i = 0, n - 1 do
      local v = sd:getSample(i)
      if v < 0 then v = -v end
      if v > peak then peak = v end
    end
    local gain = 1.0
    if peak > 0 then
      gain = math.min(16.0, 0.95 / peak)
      if gain < 1.0 then gain = 1.0 end
    end
    for i = 0, n - 1 do out:setSample(i, sd:getSample(i) * gain) end
  end
  return out
end

local function finalize_recording(r)
  local total = 0
  for _, sd in ipairs(r.chunks) do
    local ok, cnt = pcall(sd.getSampleCount, sd)
    if ok and type(cnt) == "number" then total = total + cnt end
  end
  if total <= 0 then
    currentNorm = nil
    currentDur = 0
    emit("rec_stopped", { duration = 0, samples = 0 })
    return
  end
  local merged = love.sound.newSoundData(total, r.rate, r.bits, r.chans)
  local pos = 0
  for _, sd in ipairs(r.chunks) do
    local ok, cnt = pcall(sd.getSampleCount, sd)
    if ok and type(cnt) == "number" and cnt > 0 then
      merged:copyFrom(sd, 0, cnt, pos)
      pos = pos + cnt
    end
  end
  currentNorm = normalize_sd(merged)
  currentDur = total / r.rate
  emit("rec_stopped", { duration = currentDur, samples = total })
end

-- ============================================================
-- WAV 编码 / 保存
-- ============================================================
local function u16le(n)
  n = math.floor(n) % 65536
  return string.char(n % 256, math.floor(n / 256) % 256)
end

local function u32le(n)
  n = math.floor(n)
  local b1 = n % 256
  n = math.floor(n / 256)
  local b2 = n % 256
  n = math.floor(n / 256)
  local b3 = n % 256
  n = math.floor(n / 256)
  local b4 = n % 256
  return string.char(b1, b2, b3, b4)
end

local function encode_wav(sd)
  local chans = sd:getChannelCount()
  local rate = sd:getSampleRate()
  local bits = sd:getBitDepth()
  local dataSize = sd:getSize()
  local raw
  local rawPtr = sd_ffi_ptr(sd)
  if rawPtr then
    raw = ffi.string(rawPtr, dataSize)
  else
    local parts = {}
    for i = 0, sd:getSampleCount() - 1 do
      local v = math.floor(sd:getSample(i) * 32767)
      if v < 0 then v = v + 65536 end
      parts[#parts + 1] = u16le(v)
    end
    raw = table.concat(parts)
  end
  local blockAlign = chans * bits / 8
  local byteRate = rate * blockAlign
  local header = "RIFF" .. u32le(36 + dataSize) .. "WAVE" ..
    "fmt " .. u32le(16) .. u16le(1) .. u16le(chans) .. u32le(rate) ..
    u32le(byteRate) .. u16le(blockAlign) .. u16le(bits) ..
    "data" .. u32le(dataSize)
  return header .. raw, dataSize + 44
end

-- ============================================================
-- 回放
-- ============================================================
-- 下载目录统一挂载: 保存和播放都指向手机 Download 目录
local DOWNLOAD_DIR = "/storage/emulated/0/Download"
local MOUNT_POINT = "download"
local downloadMounted = false

local function ensure_download_mount()
  if downloadMounted then return true end
  local ok, result = pcall(love.filesystem.mount, DOWNLOAD_DIR, MOUNT_POINT)
  if ok and result ~= false then
    downloadMounted = true
    return true
  end
  return false, result
end

local function relative_in_download(path)
  if not path or path == "" then return nil end
  local name = tostring(path):match("([^/]+)$")
  if not name then return nil end
  return MOUNT_POINT .. "/" .. name
end

local function current_play_state()
  if not playInfo then return nil end
  local pos, dur, playing = 0, playInfo.duration or 0, false
  if playSource then
    pcall(function()
      pos = playSource:tell("seconds") or 0
      local d = playSource:getDuration("seconds") or 0
      if d > 0 then dur = d end
      playing = playSource:isPlaying()
    end)
  end
  return {
    kind = playInfo.kind,
    path = playInfo.path,
    playing = playing and not playPaused,
    paused = playPaused,
    position = pos,
    duration = dur,
  }
end

local function emit_play_state()
  local st = current_play_state()
  if st then emit("play_state", st) end
end

local function stop_playback(notify)
  local info = playInfo
  if playSource then
    pcall(function()
      playSource:stop()
      playSource:release()
    end)
  end
  playSource = nil
  playInfo = nil
  playPaused = false
  playEverPlayed = false
  playTimer = 0
  if notify and info then
    emit("play_end", { kind = info.kind, path = info.path, reason = "stopped" })
  end
end

local function start_play_source(src, info)
  playSource = src
  playInfo = info
  playPaused = false
  playEverPlayed = false
  playTimer = 0
  pcall(function()
    src:setVolume(1.0)
    src:setLooping(false)
    src:play()
  end)
  emit_play_state()
end

-- ============================================================
-- 指令处理 (来自 UI)
-- ============================================================
host.on("ping", function()
  emit("rec_ready", {})
end)

host.on("start", function()
  if rec then
    emit("rec_error", { msg = "正在录音中" })
    return
  end
  stop_playback(false)
  currentNorm = nil
  currentDur = 0

  local device, err = get_mic()
  if not device then
    emit("rec_error", { msg = "麦克风不可用: " .. tostring(err) })
    return
  end
  local ok, startErr = pcall(device.start, device, 4096, RATE, BITS, CHANS)
  if not ok then
    emit("rec_error", { msg = "录音启动失败: " .. tostring(startErr) })
    return
  end
  rec = {
    device = device, rate = RATE, bits = BITS, chans = CHANS,
    running = true, paused = false, position = 0, chunks = {},
  }
  recTimer = 0
  emit("rec_started", { rate = RATE, bits = BITS, chans = CHANS })
end)

host.on("pause", function()
  local r = rec
  if not r or not r.running then return end
  drain_once(r)
  r.running = false
  r.paused = true
  if r.device then pcall(r.device.stop, r.device) end
  emit("rec_paused", { position = r.position })
end)

host.on("resume", function()
  local r = rec
  if not r or not r.paused then return end
  local device, err = get_mic()
  if not device then
    emit("rec_error", { msg = "麦克风不可用: " .. tostring(err) })
    return
  end
  local ok, startErr = pcall(device.start, device, 4096, r.rate, r.bits, r.chans)
  if not ok then
    emit("rec_error", { msg = "恢复录音失败: " .. tostring(startErr) })
    return
  end
  r.device = device
  r.running = true
  r.paused = false
  recTimer = 0
  emit("rec_resumed", {})
end)

host.on("stop", function()
  local r = rec
  if not r then return end
  drain_once(r)
  if r.device then pcall(r.device.stop, r.device) end
  rec = nil
  finalize_recording(r)
end)

host.on("discard", function()
  local r = rec
  if r then
    if r.device then pcall(r.device.stop, r.device) end
    rec = nil
  end
  stop_playback(true)
  currentNorm = nil
  currentDur = 0
  recTimer = 0
  emit("rec_discarded", {})
end)

host.on("play_current", function()
  if not currentNorm then
    emit("rec_error", { msg = "没有可播放的录音" })
    return
  end
  stop_playback(true)
  local ok, src = pcall(love.audio.newSource, currentNorm)
  if not ok then
    emit("rec_error", { msg = "播放失败: " .. tostring(src) })
    return
  end
  start_play_source(src, { kind = "current", path = nil, duration = currentDur })
end)

host.on("play_file", function(data)
  local path = type(data) == "table" and data.path or nil
  if not path or path == "" then
    emit("rec_error", { msg = "缺少文件路径" })
    return
  end
  stop_playback(true)
  ensure_download_mount()
  local rel = relative_in_download(path)
  if not rel then
    emit("rec_error", { msg = "文件名无效: " .. tostring(path) })
    return
  end
  -- 直接读文件字节后交给 LOVE 解码, 避免 PhysFS 挂载/中文文件名兼容问题
  local f = io.open(path, "rb")
  local bytes
  if f then
    bytes = f:read("*a")
    f:close()
  end
  local ok, src, lastErr
  if bytes and #bytes > 44 then
    local fdok, fd = pcall(love.filesystem.newFileData, bytes, "recording.wav")
    if fdok then
      ok, src = pcall(love.audio.newSource, fd, "stream")
      if not ok then
        lastErr = src
        local ok2, src2 = pcall(love.audio.newSource, fd, "static")
        if ok2 then ok, src = true, src2 else lastErr = src2 end
      end
    else
      lastErr = fd
    end
  else
    lastErr = "文件为空或无法读取"
  end
  if not ok then
    -- 兜底: 挂载下载目录后按相对路径加载
    local ok3, src3 = pcall(love.audio.newSource, rel, "stream")
    if ok3 then ok, src = true, src3 elseif not lastErr then lastErr = src3 end
  end
  if not ok then
    emit("rec_error", { msg = "播放失败: " .. tostring(lastErr or src) })
    return
  end
  local dur = 0
  pcall(function() dur = src:getDuration("seconds") or 0 end)
  start_play_source(src, { kind = "file", path = path, duration = dur })
end)

host.on("play_pause", function()
  if not playSource or playPaused then return end
  pcall(playSource.pause, playSource)
  playPaused = true
  emit_play_state()
end)

host.on("play_resume", function()
  if not playSource or not playPaused then return end
  pcall(playSource.play, playSource)
  playPaused = false
  playEverPlayed = true
  emit_play_state()
end)

host.on("play_stop", function()
  stop_playback(true)
end)

host.on("save", function(data)
  if not currentNorm then
    emit("rec_error", { msg = "没有可保存的录音" })
    return
  end
  data = type(data) == "table" and data or {}
  -- 保存目录固定为手机下载目录 (与回放挂载目录一致)
  local dir = DOWNLOAD_DIR
  local name = tostring(data.name or ("录音_" .. os.time() .. ".wav"))
  local path = dir .. "/" .. name

  local wav, total = encode_wav(currentNorm)
  local f, err = io.open(path, "wb")
  if f then
    local ok, werr = pcall(function()
      f:write(wav)
      f:close()
    end)
    if ok then
      emit("rec_saved", { path = path, name = name, duration = currentDur, size = total or #wav })
      return
    end
    pcall(function() f:close() end)
    err = werr
  end

  -- 直接写共享存储失败时: 把 WAV 以 base64 发回 UI, 由宿主 API 申请权限并写入
  local okEnc, b64 = pcall(function()
    return love.data.encode("string", "base64", wav)
  end)
  if okEnc and type(b64) == "string" then
    emit("rec_save_fallback", {
      path = path, name = name, duration = currentDur,
      size = total or #wav, b64 = b64,
    })
  else
    emit("rec_error", { msg = "保存失败: " .. tostring(err or "未知错误") })
  end
end)

-- ============================================================
-- 主循环
-- ============================================================
function love.load()
  emit("rec_ready", {})
end

function love.update(dt)
  dt = dt or 0.016

  -- 录音: 持续从设备抽取 PCM 块
  local r = rec
  if r and r.running then
    drain_once(r)
    recTimer = recTimer + dt
    if recTimer >= 0.1 then
      recTimer = 0
      emit("rec_state", { position = r.position })
    end
  end

  -- 回放状态 / 自然结束检测
  if playSource then
    local playing = false
    pcall(function() playing = playSource:isPlaying() end)
    if playing then playEverPlayed = true end
    if playEverPlayed and not playing and not playPaused then
      local info = playInfo
      local pos, dur = 0, (info and info.duration) or 0
      if playSource then
        pcall(function()
          pos = playSource:tell("seconds") or 0
          local d = playSource:getDuration("seconds") or 0
          if d > 0 then dur = d end
        end)
      end
      stop_playback(false)
      emit("play_end", {
        kind = info and info.kind or nil,
        path = info and info.path or nil,
        reason = "ended",
        position = pos,
        duration = dur,
      })
    else
      playTimer = playTimer + dt
      if playTimer >= 0.1 then
        playTimer = 0
        emit_play_state()
      end
    end
  end

  love.timer.sleep(0.01)
end
