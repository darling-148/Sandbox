-- 录音器音频引擎: 负责麦克风采集、WAV 保存、录音回放。
-- 不设置 t.identity, 保持与宿主注入 love_host.lua 的 save 目录一致。
function love.conf(t)
  t.window.title = "Recorder Engine"
  t.window.width = 16
  t.window.height = 16
  t.window.vsync = 1

  -- 纯后台录音引擎: 不创建窗口、不初始化图形, 避免产生 LOVE 字体/渲染日志
  t.modules.window = false
  t.modules.graphics = false
  t.modules.audio = true
  t.modules.sound = true
  t.modules.data = true
  t.modules.filesystem = true
  t.modules.timer = true
  t.modules.event = true

  t.modules.mouse = false
  t.modules.keyboard = false
  t.modules.joystick = false
  t.modules.touch = false
  t.modules.font = false
  t.modules.image = false
  t.modules.video = false
  t.modules.system = false
  t.modules.physics = false
  t.modules.thread = false

  t.audio.mic = true
end
