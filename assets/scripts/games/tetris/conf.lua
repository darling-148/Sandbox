-- 俄罗斯方块专用配置: 关掉本游戏用不到的 love 模块 (音频/物理/线程/摄像头等),
-- 减少进程启动时的模块初始化量, 冷启动更快、常驻内存更小。
-- 注意: 不设置 t.identity, 保持与宿主注入 love_host.lua / cjk_font.ttf 的 save 目录一致。
function love.conf(t)
  t.window.title = "俄罗斯方块"
  t.window.vsync = 1
  t.window.msaa = 0

  -- 强制使用 OpenGL ES 后端。部分 Android 设备的 Vulkan 驱动在画布挂起/恢复
  -- (surface 重建)时会持续报 "Failed to submit Vulkan draw command buffer"，
  -- 导致首帧后无法继续渲染/卡死。排除 vulkan 后回退到稳定的 GLES。
  t.graphics.renderers = { "opengl" }

  t.modules.window = true
  t.modules.graphics = true
  t.modules.font = true
  t.modules.event = true
  t.modules.timer = true
  t.modules.math = true
  t.modules.filesystem = true
  t.modules.mouse = true
  t.modules.keyboard = true
  t.modules.touch = true
  t.modules.system = true

  t.modules.audio = false
  t.modules.sound = false
  t.modules.physics = false
  t.modules.thread = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.data = false
end
