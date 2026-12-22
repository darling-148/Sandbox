-- tetris.lua: 俄罗斯方块 (触摸按钮 + 键盘方向键)
local host = require("love_host")   -- 启用挂起/恢复所需包装, 并提供中文回退字体

local COLS, ROWS = 10, 20

-- 每种方块: color + 各旋转形态 (4x4 网格内的 {x,y} 偏移)
local SHAPES = {
  { color = { 0.25, 0.85, 0.90 }, rots = {          -- I
    { {0,1}, {1,1}, {2,1}, {3,1} },
    { {2,0}, {2,1}, {2,2}, {2,3} },
  } },
  { color = { 0.98, 0.84, 0.25 }, rots = {          -- O
    { {1,0}, {2,0}, {1,1}, {2,1} },
  } },
  { color = { 0.78, 0.42, 0.96 }, rots = {          -- T
    { {0,0}, {1,0}, {2,0}, {1,1} },
    { {1,0}, {1,1}, {1,2}, {0,1} },
    { {0,1}, {1,1}, {2,1}, {1,0} },
    { {1,0}, {1,1}, {1,2}, {2,1} },
  } },
  { color = { 0.35, 0.85, 0.45 }, rots = {          -- S
    { {1,0}, {2,0}, {0,1}, {1,1} },
    { {1,0}, {1,1}, {2,1}, {2,2} },
  } },
  { color = { 0.95, 0.35, 0.40 }, rots = {          -- Z
    { {0,0}, {1,0}, {1,1}, {2,1} },
    { {2,0}, {1,1}, {2,1}, {1,2} },
  } },
  { color = { 0.35, 0.60, 0.98 }, rots = {          -- J
    { {0,0}, {0,1}, {1,1}, {2,1} },
    { {1,0}, {2,0}, {1,1}, {1,2} },
    { {0,1}, {1,1}, {2,1}, {2,2} },
    { {1,0}, {1,1}, {0,2}, {1,2} },
  } },
  { color = { 0.98, 0.62, 0.30 }, rots = {          -- L
    { {2,0}, {0,1}, {1,1}, {2,1} },
    { {1,0}, {1,1}, {1,2}, {2,2} },
    { {0,1}, {1,1}, {2,1}, {0,2} },
    { {0,0}, {1,0}, {1,1}, {1,2} },
  } },
}

local LINE_SCORE = { 0, 100, 300, 500, 800 }

local board, cur, bag
local score, lines, level
local gameover, paused
local gravity, held, repeatTimer
local font, smallFont, labelFont, tinyFont
local buttons = {}

local function newBoard()
  local b = {}
  for y = 1, ROWS do b[y] = {} end
  return b
end

local function fits(px, py, rot)
  for _, c in ipairs(cur.shape.rots[rot]) do
    local x, y = px + c[1], py + c[2]
    if x < 0 or x >= COLS or y >= ROWS then return false end
    if y >= 0 and board[y + 1][x + 1] then return false end
  end
  return true
end

local function refillBag()
  bag = {}
  for i = 1, #SHAPES do bag[i] = i end
  for i = #bag, 2, -1 do
    local j = love.math.random(i)
    bag[i], bag[j] = bag[j], bag[i]
  end
end

local function spawn()
  if #bag == 0 then refillBag() end
  local idx = table.remove(bag)
  cur = { shape = SHAPES[idx], rot = 1, x = 3, y = 0 }
  if not fits(cur.x, cur.y, 1) then
    gameover = true
    held = nil
    host.emit("over", { score = score })
  end
end

local function reset()
  board = newBoard()
  score, lines, level = 0, 0, 1
  gameover, paused = false, false
  gravity, held, repeatTimer = 0, nil, 0
  bag = {}
  spawn()
  host.emit("score", { value = 0 })
  host.emit("paused", { value = false })
end

local function clearLines()
  local cleared = 0
  local y = 1
  while y <= ROWS do
    local full = true
    for x = 1, COLS do
      if not board[y][x] then full = false; break end
    end
    if full then
      table.remove(board, y)
      table.insert(board, 1, {})
      cleared = cleared + 1
    else
      y = y + 1
    end
  end
  if cleared > 0 then
    lines = lines + cleared
    score = score + (LINE_SCORE[cleared] or 0) * level
    level = math.floor(lines / 10) + 1
    host.emit("score", { value = score })
  end
end

local function lock()
  for _, c in ipairs(cur.shape.rots[cur.rot]) do
    local x, y = cur.x + c[1], cur.y + c[2]
    if y >= 0 then board[y + 1][x + 1] = cur.shape.color end
  end
  clearLines()
  spawn()
end

local function stepDown()
  if fits(cur.x, cur.y + 1, cur.rot) then
    cur.y = cur.y + 1
  else
    lock()
  end
end

local function move(dx)
  if fits(cur.x + dx, cur.y, cur.rot) then cur.x = cur.x + dx end
end

local function rotate()
  local n = #cur.shape.rots
  local nr = cur.rot % n + 1
  -- 简单踢墙: 左右各试 1~2 格, 再试上移 1 格
  for _, k in ipairs({ {0,0}, {-1,0}, {1,0}, {-2,0}, {2,0}, {0,-1} }) do
    if fits(cur.x + k[1], cur.y + k[2], nr) then
      cur.x, cur.y, cur.rot = cur.x + k[1], cur.y + k[2], nr
      return
    end
  end
end

local function hardDrop()
  local dropped = 0
  while fits(cur.x, cur.y + 1, cur.rot) do
    cur.y = cur.y + 1
    dropped = dropped + 1
  end
  score = score + dropped * 2
  host.emit("score", { value = score })
  lock()
end

local function doAction(action)
  if action == "pause" then
    if not gameover then
      paused = not paused
      held = nil
      host.emit("paused", { value = paused })
    end
    return
  end
  if gameover or paused then return end
  if action == "left" then move(-1)
  elseif action == "right" then move(1)
  elseif action == "rotate" then rotate()
  elseif action == "down" then stepDown(); gravity = 0
  elseif action == "drop" then hardDrop()
  end
end

local function hitButton(x, y)
  for _, b in ipairs(buttons) do
    if b.kind == "circle" then
      local dx, dy = x - b.cx, y - b.cy
      if dx * dx + dy * dy <= b.r * b.r then return b end
    elseif x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then
      return b
    end
  end
end

-- 触摸会同时触发 touchpressed 与模拟的 mousepressed; 用时间窗去重,
-- 避免一次点击执行两次 (直落会落下两个方块、暂停会被立刻切回来)
local lastPressAt = -1

local function press(x, y)
  local now = love.timer.getTime()
  -- 去重必须放在暂停判断之前: 暂停后第二次重复事件若进入 paused 分支会立刻恢复
  if now - lastPressAt < 0.06 then return end
  lastPressAt = now
  if gameover then reset(); return end
  -- 暂停时点画面任意处恢复 (手机上不必去找按钮)
  if paused then doAction("pause"); return end
  local b = hitButton(x, y)
  if b then
    doAction(b.action)
    if b.repeatable and not paused then
      held = b.action
      repeatTimer = 0.22
    end
  end
end

local function release()
  held = nil
end

function love.load()
  font, smallFont, labelFont, tinyFont = nil, nil, nil, nil
  reset()
  -- 初始状态暂停: 进入游戏先显示棋盘与「已暂停」遮罩, 点画面或中心暂停键才开始
  paused = true
  held = nil
  host.emit("paused", { value = true })
  host.on("reset", function() reset() end)
  host.on("pause", function() doAction("pause") end)
end

function love.update(dt)
  if gameover or paused then return end

  gravity = gravity + dt
  local interval = math.max(0.08, 0.8 - (level - 1) * 0.06)
  if gravity >= interval then
    gravity = gravity - interval
    stepDown()
  end

  if held then
    repeatTimer = repeatTimer - dt
    if repeatTimer <= 0 then
      doAction(held)
      repeatTimer = 0.055
    end
  end
end

-- 字体: 直接用注入的 CJK 字体做正文字体 (数字/中文都覆盖), 每号只创建一次,
-- 省掉旧版「默认字体 + CJK 回退字体」两套对象的解析/光栅化开销 —— 首帧明显更快。
-- 字体缺失时退回 LÖVE 内置字体, 至少保证能运行。
local function makeFont(size)
  local ok, f = pcall(love.graphics.newFont, "cjk_font.ttf", size)
  if ok and f then return f end
  return love.graphics.newFont(size)
end

local function ensureFonts()
  if font then return end
  local _, h = love.graphics.getDimensions()
  local base = math.max(12, math.floor(h * 0.035))
  -- 只保留 3 种字号 (正文 / 小号 / 微型): 原先 4 种字号各建一套字体会拖慢启动。
  font = makeFont(base)
  smallFont = makeFont(math.max(10, math.floor(base * 0.78)))
  tinyFont = makeFont(math.max(10, math.floor(h * 0.017)))
  -- 动作键标签与暂停键共用小号字体, 不再单独创建 labelFont。
  labelFont = smallFont
end

local function drawCell(px, py, s, col, alpha)
  love.graphics.setColor(col[1], col[2], col[3], alpha or 1)
  love.graphics.rectangle("fill", px + 1, py + 1, s - 2, s - 2, math.max(2, s * 0.12))
  love.graphics.setColor(1, 1, 1, (alpha or 1) * 0.18)
  love.graphics.rectangle("fill", px + 1, py + 1, s - 2, math.max(2, (s - 2) * 0.24),
    math.max(2, s * 0.12))
end

-- 十字键方向三角
local function drawArrow(cx, cy, s, dir)
  local pts
  if dir == "left" then
    pts = { cx - s, cy, cx + s * 0.7, cy - s, cx + s * 0.7, cy + s }
  elseif dir == "right" then
    pts = { cx + s, cy, cx - s * 0.7, cy - s, cx - s * 0.7, cy + s }
  elseif dir == "up" then
    pts = { cx, cy - s, cx - s, cy + s * 0.7, cx + s, cy + s * 0.7 }
  else
    pts = { cx, cy + s, cx - s, cy - s * 0.7, cx + s, cy - s * 0.7 }
  end
  love.graphics.polygon("fill", pts)
end

-- 经典圆形动作键 (带阴影/高光, 中文标签)
local function drawArcadeButton(cx, cy, r, col, label, active)
  love.graphics.setColor(0, 0, 0, 0.38)
  love.graphics.circle("fill", cx, cy + math.max(2, r * 0.09), r)
  if active then
    love.graphics.setColor(math.min(1, col[1] + 0.18), math.min(1, col[2] + 0.18),
      math.min(1, col[3] + 0.18))
  else
    love.graphics.setColor(col)
  end
  love.graphics.circle("fill", cx, cy, r)
  love.graphics.setColor(1, 1, 1, 0.16)
  love.graphics.circle("fill", cx - r * 0.18, cy - r * 0.22, r * 0.60)
  love.graphics.setColor(1, 1, 1, 0.95)
  love.graphics.setFont(labelFont)
  love.graphics.print(label, cx - labelFont:getWidth(label) / 2,
    cy - labelFont:getHeight() / 2)
end

function love.draw()
  ensureFonts()
  local w, h = love.graphics.getDimensions()
  love.graphics.clear(0.06, 0.07, 0.11)

  local margin = 8
  local hudH = math.max(44, h * 0.115)
  local padH = math.max(140, h * 0.27)
  local availW = w - margin * 2
  local availH = h - hudH - padH - margin
  local cell = math.floor(math.min(availW / COLS, availH / ROWS))
  if cell < 4 then cell = 4 end
  local fw, fh = cell * COLS, cell * ROWS
  local fx = math.floor((w - fw) / 2)
  local fy = math.floor(hudH + 2)

  -- 计分面板 (融合在游戏画布内)
  local panelX, panelY = margin, 4
  local panelW, panelH = w - margin * 2, hudH - 10
  love.graphics.setColor(0.10, 0.13, 0.19)
  love.graphics.rectangle("fill", panelX, panelY, panelW, panelH, 10)
  love.graphics.setColor(1, 1, 1, 0.06)
  love.graphics.rectangle("line", panelX, panelY, panelW, panelH, 10)
  local cols = { { "分数", score }, { "等级", level }, { "行数", lines } }
  local colW = panelW / 3
  for i = 1, 3 do
    local cx = panelX + (i - 1) * colW + colW / 2
    love.graphics.setFont(smallFont)
    love.graphics.setColor(0.62, 0.70, 0.85)
    love.graphics.print(cols[i][1], cx - smallFont:getWidth(cols[i][1]) / 2, panelY + 4)
    love.graphics.setFont(font)
    love.graphics.setColor(0.92, 0.96, 1)
    local val = tostring(cols[i][2])
    love.graphics.print(val, cx - font:getWidth(val) / 2,
      panelY + panelH - font:getHeight() - 4)
    if i < 3 then
      love.graphics.setColor(1, 1, 1, 0.06)
      love.graphics.line(panelX + colW * i, panelY + 8, panelX + colW * i, panelY + panelH - 8)
    end
  end

  -- 棋盘
  love.graphics.setColor(0.10, 0.12, 0.18)
  love.graphics.rectangle("fill", fx, fy, fw, fh, 4)
  love.graphics.setColor(1, 1, 1, 0.05)
  for x = 1, COLS do
    love.graphics.line(fx + x * cell, fy, fx + x * cell, fy + fh)
  end
  for y = 1, ROWS do
    love.graphics.line(fx, fy + y * cell, fx + fw, fy + y * cell)
  end

  -- 已落下的方块
  for y = 1, ROWS do
    for x = 1, COLS do
      local col = board[y][x]
      if col then drawCell(fx + (x - 1) * cell, fy + (y - 1) * cell, cell, col) end
    end
  end

  -- 当前方块 + 落点虚影
  if cur and not gameover then
    local gy = cur.y
    while fits(cur.x, gy + 1, cur.rot) do gy = gy + 1 end
    for _, c in ipairs(cur.shape.rots[cur.rot]) do
      local x, y = cur.x + c[1], gy + c[2]
      if y >= 0 then
        drawCell(fx + x * cell, fy + y * cell, cell, cur.shape.color, 0.22)
      end
    end
    for _, c in ipairs(cur.shape.rots[cur.rot]) do
      local x, y = cur.x + c[1], cur.y + c[2]
      if y >= 0 then
        drawCell(fx + x * cell, fy + y * cell, cell, cur.shape.color)
      end
    end
  end

  -- 底部: 经典游戏手柄 (左侧十字键 + 右侧圆形动作键)
  buttons = {}
  local gap = math.max(6, w * 0.015)
  local ctrlTop = fy + fh + 6
  local ctrlH = h - ctrlTop - 8
  if ctrlH < 76 then
    ctrlTop = h - padH + 4
    ctrlH = padH - 10
  end
  local midY = ctrlTop + ctrlH / 2
  local padSize = math.max(96, math.min(ctrlH - 4, w * 0.48, 200))
  local key = padSize / 3
  -- 控制区整体往右上靠一点 (上移量不越过棋盘底边)
  local lift = math.min(ctrlH * 0.06, math.max(0, (ctrlH - padSize) / 2 - 2))
  midY = midY - lift
  local dx0 = margin + w * 0.035
  local dy0 = midY - padSize / 2

  -- 十字键底盘 (横 + 竖两条圆角矩形叠成十字)
  love.graphics.setColor(0.12, 0.14, 0.20)
  love.graphics.rectangle("fill", dx0 - 2, dy0 + key - 2, padSize + 4, key + 4, 10)
  love.graphics.rectangle("fill", dx0 + key - 2, dy0 - 2, key + 4, padSize + 4, 10)

  local arms = {
    { action = "left",   x = dx0,        y = dy0 + key,     dir = "left",  canRepeat = true },
    { action = "right",  x = dx0 + key * 2, y = dy0 + key,  dir = "right", canRepeat = true },
    { action = "down",   x = dx0 + key,  y = dy0 + key * 2, dir = "down",  canRepeat = true },
    { action = "rotate", x = dx0 + key,  y = dy0,           dir = "up",    canRepeat = false },
  }
  for _, a in ipairs(arms) do
    if held == a.action then
      love.graphics.setColor(0.30, 0.55, 0.95, 0.9)
      love.graphics.rectangle("fill", a.x + 3, a.y + 3, key - 6, key - 6, 7)
    end
    buttons[#buttons + 1] = {
      kind = "rect", x = a.x, y = a.y, w = key, h = key,
      action = a.action, repeatable = a.canRepeat,
    }
    love.graphics.setColor(0.80, 0.86, 0.98)
    drawArrow(a.x + key / 2, a.y + key / 2, key * 0.23, a.dir)
  end

  -- 右侧动作键: 暂停/继续 (直落上方) + 红色「直落」 + 蓝色「旋转」
  local rightX = dx0 + padSize + gap * 2
  local rightW = w - margin - rightX
  local acx = rightX + rightW / 2
  local ctrlBottom = h - 8
  local ctrlTopY = ctrlTop + 4
  local availCtrlH = math.max(1, ctrlBottom - ctrlTopY)
  local gapY = math.max(3, availCtrlH * 0.03)
  local rP = math.max(18, math.min(availCtrlH * 0.17, rightW * 0.15, 30))
  local rA = math.max(24, math.min(availCtrlH * 0.27, rightW * 0.22))
  local rB = rA * 0.84
  -- 若纵向放不下, 等比缩小三个按键
  local needH = 2 * (rP + rA) + gapY
  if needH > availCtrlH then
    local s = (availCtrlH - gapY) / (2 * (rP + rA))
    rP, rA, rB = rP * s, rA * s, rB * s
  end
  local ax = acx + rightW * 0.20
  local bx = acx - rightW * 0.20
  local py = ctrlTopY + rP
  local ay = py + rP + gapY + rA
  local by = math.min(ctrlBottom - rB, ctrlTopY + availCtrlH * 0.68)

  -- 暂停/继续键 (位于直落上方)
  love.graphics.setColor(0, 0, 0, 0.38)
  love.graphics.circle("fill", ax, py + math.max(1, rP * 0.08), rP)
  love.graphics.setColor(0.34, 0.38, 0.56)
  love.graphics.circle("fill", ax, py, rP)
  love.graphics.setColor(1, 1, 1, 0.16)
  love.graphics.circle("fill", ax - rP * 0.18, py - rP * 0.22, rP * 0.60)
  love.graphics.setColor(1, 1, 1, 0.95)
  love.graphics.setFont(tinyFont)
  local pl = paused and "继续" or "暂停"
  love.graphics.print(pl, ax - tinyFont:getWidth(pl) / 2,
    py - tinyFont:getHeight() / 2)
  buttons[#buttons + 1] = { kind = "circle", cx = ax, cy = py, r = rP, action = "pause" }

  drawArcadeButton(ax, ay, rA, { 0.80, 0.28, 0.24 }, "直落", held == "drop")
  buttons[#buttons + 1] = { kind = "circle", cx = ax, cy = ay, r = rA, action = "drop" }

  drawArcadeButton(bx, by, rB, { 0.20, 0.45, 0.80 }, "旋转", held == "rotate")
  buttons[#buttons + 1] = { kind = "circle", cx = bx, cy = by, r = rB, action = "rotate" }

  -- 遮罩
  if gameover or paused then
    love.graphics.setColor(0, 0, 0, 0.62)
    love.graphics.rectangle("fill", fx, fy, fw, fh, 4)
    love.graphics.setFont(font)
    love.graphics.setColor(1, 1, 1)
    local title = gameover and "游戏结束" or "已暂停"
    local sub = gameover and "点按屏幕重新开始" or "点按画面或暂停键继续"
    local tw = font:getWidth(title)
    love.graphics.print(title, fx + (fw - tw) / 2, fy + fh * 0.38)
    local sw = smallFont:getWidth(sub)
    love.graphics.print(sub, fx + (fw - sw) / 2, fy + fh * 0.38 + font:getHeight() + 8)
  end
end

function love.touchpressed(id, x, y) press(x, y) end
function love.touchreleased(id, x, y) release() end
function love.mousepressed(x, y, b) press(x, y) end
function love.mousereleased(x, y, b) release() end

function love.keypressed(key)
  if key == "left" then doAction("left")
  elseif key == "right" then doAction("right")
  elseif key == "up" or key == "x" then doAction("rotate")
  elseif key == "down" then doAction("down")
  elseif key == "space" then doAction("drop")
  elseif key == "p" then doAction("pause")
  elseif key == "r" then reset()
  end
end
