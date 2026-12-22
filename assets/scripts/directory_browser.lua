-- 通用目录浏览器 (General Directory Browser)
-- 用法: loadlua(SCRIPTS .. "/directory_browser.lua")
-- 可浏览任意目录: 手机共享存储 / 脚本目录 / 应用目录 / 容器目录, 并逐级进入任意子目录。
-- 只读: 浏览、查看文件内容、复制路径; 不做删除/改名等破坏性操作。

local S = nil -- 状态句柄 (首次 build 时创建; 页面重建时复用)

local function norm(p)
  local s = tostring(p or ""):gsub("/+$", "")
  if s == "" then s = "/" end
  return s
end

local function default_path()
  local saved = host.get("dirbrowser.last_path")
  if type(saved) == "string" and saved ~= "" then return norm(saved) end
  return norm(host.storage_path() or host.home_path() or "/")
end

local function ensure_state()
  if S then return end
  S = {
    path = state("dirbrowser.path", default_path()),
    hidden = state("dirbrowser.show_hidden", host.get("dirbrowser.show_hidden") == true),
    filter = state("dirbrowser.filter", host.get("dirbrowser.filter") or ""),
    rev = state("dirbrowser.rev", 0),
  }
end

local function navigate(p)
  p = norm(p)
  host.set("dirbrowser.last_path", p)
  S.path.set(p)
end

local function refresh()
  S.rev.set(S.rev.get() + 1)
end

local function parent_of(p)
  p = norm(p)
  if p == "/" then return nil end
  local parent = p:match("^(.*)/[^/]+$")
  if not parent or parent == "" then return "/" end
  return parent
end

-- 面包屑: 先匹配已知根 (手机存储 / 脚本 / 应用 / 容器), 再逐级展开
local function breadcrumb_parts(path)
  local p = norm(path)
  local roots = {
    { norm(host.storage_path() or ""), "手机存储" },
    { norm(SCRIPTS or ""), "脚本" },
    { norm(host.home_path() or ""), "应用" },
    { norm(host.ubuntu_path() or ""), "容器" },
  }
  local base_name, base_path = "/", "/"
  for _, r in ipairs(roots) do
    local rp = r[1]
    if rp ~= "" and rp ~= "/" and (p == rp or p:sub(1, #rp + 1) == rp .. "/") then
      base_name, base_path = r[2], rp
      break
    end
  end

  local parts = { { name = base_name, path = base_path } }
  local rest
  if base_path == "/" then
    rest = p:sub(2)
  elseif p == base_path then
    rest = ""
  else
    rest = p:sub(#base_path + 2)
  end

  local acc = base_path == "/" and "" or base_path
  for seg in tostring(rest):gmatch("[^/]+") do
    acc = acc .. "/" .. seg
    parts[#parts + 1] = { name = seg, path = acc }
  end
  return parts
end

-- 读取目录 (失败返回 nil)
local function read_entries(path, hidden, needle)
  local ok, entries = pcall(host.list_dir, path)
  if not ok or type(entries) ~= "table" then return nil end
  local out = {}
  local low = needle ~= "" and needle:lower() or nil
  for _, e in ipairs(entries) do
    local name = tostring(e and e.name or "")
    if name ~= "" and name ~= "." and name ~= ".." then
      if hidden or name:sub(1, 1) ~= "." then
        if not low or name:lower():find(low, 1, true) then
          out[#out + 1] = {
            name = name,
            path = norm(e.path or (path .. "/" .. name)),
            isDir = e.isDir == true,
          }
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if a.isDir ~= b.isDir then return a.isDir end
    return a.name:lower() < b.name:lower()
  end)
  return out
end

local KIND = {
  lua = "Lua 脚本", md = "Markdown 文档", txt = "文本文件", json = "JSON 数据",
  xml = "XML 文档", csv = "表格数据", log = "日志文件", ini = "配置文件",
  conf = "配置文件", sh = "Shell 脚本", py = "Python 脚本", js = "JavaScript",
  html = "网页", css = "样式表", png = "图片", jpg = "图片", jpeg = "图片",
  gif = "图片", webp = "图片", svg = "图片", mp3 = "音频", wav = "音频",
  ogg = "音频", flac = "音频", mp4 = "视频", mkv = "视频", mov = "视频",
  zip = "压缩包", tar = "压缩包", gz = "压缩包", ["7z"] = "压缩包", rar = "压缩包",
  apk = "安卓安装包", db = "数据库", sqlite = "数据库", ttf = "字体", otf = "字体",
}

local function entry_kind(e)
  if e.isDir then return "文件夹" end
  local ext = tostring(e.name):match("%.([%w_]+)$")
  if not ext then return "文件" end
  return KIND[ext:lower()] or (ext:upper() .. " 文件")
end

local function entry_icon(e)
  if e.isDir then return "folder" end
  local ext = tostring(e.name):match("%.([%w_]+)$")
  ext = ext and ext:lower() or ""
  if ext == "lua" or ext == "py" or ext == "sh" or ext == "js" or ext == "html" or ext == "css" then
    return "code"
  end
  if ext == "png" or ext == "jpg" or ext == "jpeg" or ext == "gif" or ext == "webp" or ext == "svg" then
    return "image"
  end
  if ext == "mp3" or ext == "wav" or ext == "ogg" or ext == "flac" then return "audiotrack" end
  if ext == "mp4" or ext == "mkv" or ext == "mov" then return "movie" end
  if ext == "zip" or ext == "tar" or ext == "gz" or ext == "7z" or ext == "rar" or ext == "apk" then
    return "folder_zip"
  end
  if ext == "db" or ext == "sqlite" then return "storage" end
  return "description"
end

-- 文件内容预览 (文本 / Markdown)
local function open_viewer(e)
  local body = host.read_file(e.path)
  if not body then
    host.toast("无法读取: 可能是二进制文件或权限不足")
    return
  end
  local truncated = false
  if #body > 100000 then
    body = body:sub(1, 100000)
    truncated = true
  end
  local is_md = e.name:lower():match("%.md$") ~= nil
  host.dialog({
    title = e.name,
    build = function()
      return column({
        box({
          height = 220,
          child = scroll({
            is_md and markdown(body, { selectable = true }) or text(body, { size = 12 }),
          }),
        }),
        truncated and text("文件过大, 仅显示前 100 KB", { size = 11, color = "grey" }) or nil,
      }, { gap = 8 })
    end,
    actions = {
      { label = "复制路径", variant = "text", onTap = function()
        host.clipboard.copy(e.path)
        host.toast("已复制路径")
      end },
      { label = "关闭", variant = "filled" },
    },
  })
end

local function entry_actions(e)
  local items = {}
  if not e.isDir then
    items[#items + 1] = { label = "查看内容", icon = "visibility", onTap = function() open_viewer(e) end }
  else
    items[#items + 1] = { label = "进入文件夹", icon = "folder_open", onTap = function() navigate(e.path) end }
  end
  items[#items + 1] = { label = "复制路径", icon = "content_copy", onTap = function()
    host.clipboard.copy(e.path)
    host.toast("已复制路径")
  end }
  items[#items + 1] = { label = "复制文件名", icon = "drive_file_rename_outline", onTap = function()
    host.clipboard.copy(e.name)
    host.toast("已复制文件名")
  end }
  host.sheet({ title = e.name, items = items })
end

local function entry_row(e)
  local row_children = {
    icon(entry_icon(e), { color = e.isDir and "primary" or "#B5B5B5" }),
    spacer(12),
    expanded(column({
      text(e.name, { size = 15, maxLines = 1, ellipsis = true }),
      text(entry_kind(e), { size = 12, color = "grey" }),
    }, { cross = "start" })),
    e.isDir and icon("chevron_right", { size = 18, color = "grey" })
      or iconbutton("visibility", function() open_viewer(e) end, { tooltip = "查看内容" }),
    iconbutton("more_vert", function() entry_actions(e) end, { tooltip = "更多" }),
  }
  return gesture(
    row(row_children, { cross = "center", padding = { h = 12, v = 10 } }),
    {
      onTap = function()
        if e.isDir then navigate(e.path) else open_viewer(e) end
      end,
      onLongPress = function() entry_actions(e) end,
    }
  )
end

local function location_buttons(path)
  local function loc(label, ic, p)
    return button(label, function() navigate(p) end, {
      variant = norm(path) == norm(p) and "filled" or "tonal",
      icon = ic,
    })
  end
  local items = {
    loc("手机", "phone_android", host.storage_path()),
    loc("脚本", "code", SCRIPTS),
    loc("应用", "home", host.home_path()),
    loc("容器", "folder_special", host.ubuntu_path()),
  }
  return wrap(items, { spacing = 8, runSpacing = 8 })
end

return {
  title = "目录浏览",

  build = function()
    ensure_state()
    local path = norm(S.path.get())
    local hidden = S.hidden.get()
    local filter = S.filter.get() or ""

    local entries = read_entries(path, hidden, filter)

    -- 面包屑
    local crumbs = {}
    for _, c in ipairs(breadcrumb_parts(path)) do
      crumbs[#crumbs + 1] = button(c.name, function() navigate(c.path) end, {
        variant = "text",
        color = norm(c.path) == path and "primary" or nil,
      })
    end

    -- 列表内容
    local body
    if entries == nil then
      body = center(padding(column({
        icon("error_outline", { size = 40, color = "grey" }),
        spacer(8),
        text("无法访问该目录", { size = 16, weight = "bold" }),
        spacer(4),
        text("可能不存在, 或没有读取权限", { size = 12, color = "grey" }),
        spacer(12),
        button("返回上级", function()
          local p = parent_of(path)
          if p then navigate(p) else host.toast("已到顶层") end
        end, { variant = "tonal" }),
      }, { cross = "center" }), 24))
    elseif #entries == 0 then
      body = center(padding(column({
        icon("folder_open", { size = 40, color = "grey" }),
        spacer(8),
        text(filter ~= "" and "没有匹配的项目" or "目录为空", { size = 14, color = "grey" }),
      }, { cross = "center" }), 24))
    else
      local items = {}
      for _, e in ipairs(entries) do
        local item = entry_row(e)
        item.key = e.path
        items[#items + 1] = item
      end
      body = list(items, { scroll = true, padding = { h = 4, v = 4 } })
    end

    local up = parent_of(path)

    return column({
      -- 标题栏
      padding(row({
        icon("folder_open", { color = "primary" }),
        spacer(8),
        expanded(text(path, { size = 14, maxLines = 1, ellipsis = true })),
        iconbutton("arrow_upward", function()
          if up then navigate(up) else host.toast("已到顶层") end
        end, { tooltip = "上级目录" }),
        iconbutton("refresh", refresh, { tooltip = "刷新" }),
      }, { cross = "center" }), { top = 8, bottom = 4 }),

      -- 快捷位置
      padding(location_buttons(path), { left = 12, right = 12, bottom = 4 }),

      -- 面包屑
      padding(crumbs, { left = 8, right = 8 }),

      -- 过滤 / 隐藏文件
      padding(row({
        expanded(filter ~= "" and chip("筛选: " .. filter, { color = "primary" }) or spacer(0)),
        iconbutton("search", function()
          host.input({
            title = "按名称筛选",
            hint = "留空显示全部",
            default = filter,
          }, function(text)
            if text == nil then return end
            host.set("dirbrowser.filter", text)
            S.filter.set(text)
          end)
        end, { tooltip = "筛选" }),
        filter ~= "" and iconbutton("close", function()
          host.set("dirbrowser.filter", "")
          S.filter.set("")
        end, { tooltip = "清除筛选" }) or nil,
        iconbutton(hidden and "visibility" or "visibility_off", function()
          local v = not hidden
          host.set("dirbrowser.show_hidden", v)
          S.hidden.set(v)
        end, { tooltip = hidden and "隐藏隐藏文件" or "显示隐藏文件" }),
      }, { cross = "center", gap = 4 }), { left = 8, right = 8 }),

      divider(),

      -- 目录列表 (撑满剩余空间)
      expanded(body),

      divider(),

      -- 状态栏
      padding(row({
        expanded(text(
          entries and ("共 " .. #entries .. " 项") or "读取失败",
          { size = 12, color = "grey" }
        )),
        text(hidden and "含隐藏文件" or "不显示隐藏文件", { size = 11, color = "grey" }),
      }, { cross = "center" }), { h = 12, top = 6, bottom = 6 }),
    }, { fill = true })
  end,

  dispose = function()
    S = nil
  end,
}
