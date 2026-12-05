local WIDTH, HEIGHT = 400, 280
local MAX_PIXELS, MAX_SIDE = 16000000, 8192
local listener

local function bounds(corners)
  local left, top = math.huge, math.huge
  local right, bottom = -math.huge, -math.huge
  for _, point in ipairs(corners) do
    left, top = math.min(left, point.x), math.min(top, point.y)
    right, bottom = math.max(right, point.x), math.max(bottom, point.y)
  end
  left, top = math.floor(left), math.floor(top)
  return left, top, math.ceil(right) - left, math.ceil(bottom) - top
end

local function sameCorners(first, second)
  for i, point in ipairs(first) do
    if point.x ~= second[i].x or point.y ~= second[i].y then return false end
  end
  return true
end

local function validCorners(corners)
  for i, a in ipairs(corners) do
    local b, c = corners[i % 4 + 1], corners[(i + 1) % 4 + 1]
    local cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
    if cross <= 0.000001 then return false end
  end
  local _, _, width, height = bounds(corners)
  return width <= MAX_SIDE and height <= MAX_SIDE and width * height <= MAX_PIXELS
end

-- Map the unit square to the four corners, then solve that projection in reverse.
local function inverseProjection(corners)
  local a, b, c, d = table.unpack(corners)
  local bx, by = b.x - c.x, b.y - c.y
  local dx, dy = d.x - c.x, d.y - c.y
  local tx, ty = a.x - b.x + c.x - d.x, a.y - b.y + c.y - d.y
  local det = bx * dy - by * dx
  local g, h = (tx * dy - ty * dx) / det, (bx * ty - by * tx) / det
  local ux, uy = (b.x - a.x) * (1 + g), (b.y - a.y) * (1 + g)
  local vx, vy = (d.x - a.x) * (1 + h), (d.y - a.y) * (1 + h)
  return function(x, y)
    x, y = x - a.x, y - a.y
    local m, n = ux - g * x, vx - h * x
    local p, q = uy - g * y, vy - h * y
    local divisor = m * q - n * p
    if divisor == 0 then return end
    local u, v = (x * q - y * n) / divisor, (m * y - p * x) / divisor
    if u >= 0 and u < 1 and v >= 0 and v < 1 then return u, v end
  end
end

local function warp(source, corners)
  local left, top, width, height = bounds(corners)
  local spec = source.spec
  spec.width, spec.height = width, height
  local result = Image(spec)
  result:clear()
  local project = inverseProjection(corners)
  for pixel in result:pixels() do
    local u, v = project(left + pixel.x + 0.5, top + pixel.y + 0.5)
    if u then
      pixel(source:getPixel(math.floor(u * source.width), math.floor(v * source.height)))
    end
  end
  return result, Point(left, top)
end

local function previewColors(sprite, source)
  local color = app.pixelColor
  if source.colorMode == ColorMode.INDEXED then
    local palette = sprite.palettes[1]
    local colors = {}
    local transparent = source.spec.transparentColor
    for i = 0, #palette - 1 do
      local entry = palette:getColor(i)
      if i ~= transparent then colors[i] = entry.rgbaPixel end
    end
    return function(pixel) return colors[pixel] or 0 end
  end
  if source.colorMode == ColorMode.GRAY then
    return function(pixel)
      local value = color.grayaV(pixel)
      return color.rgba(value, value, value, color.grayaA(pixel))
    end
  end
  return function(pixel) return pixel end
end

local function showTransform(sprite, cel)
  local source, position = cel.image, cel.position
  local x, y = position.x, position.y
  local original = {
    { x = x, y = y },
    { x = x + source.width, y = y },
    { x = x + source.width, y = y + source.height },
    { x = x, y = y + source.height },
  }
  local corners, project = original, inverseProjection(original)
  local toRgb = previewColors(sprite, source)
  local initialScale = math.min(16, 300 / source.width, 190 / source.height)
  local scale = initialScale
  local originX = WIDTH / 2 - (x + source.width / 2) * scale
  local originY = HEIGHT / 2 - (y + source.height / 2) * scale
  local drag
  local dialog = Dialog{ title = "Free Transform", resizeable = false }

  local function paint(event)
    local gc = event.context
    local dark, light = Color{ r = 66, g = 69, b = 76 }, Color{ r = 85, g = 89, b = 97 }
    for row = 0, HEIGHT - 1, 10 do
      for column = 0, WIDTH - 1, 10 do
        gc.color = ((row + column) % 20 == 0) and dark or light
        gc:fillRect(Rectangle(column, row, 10, 10))
      end
    end

    local left, top, width, height = bounds(corners)
    local startX = math.max(0, math.floor(left * scale + originX))
    local startY = math.max(0, math.floor(top * scale + originY))
    local endX = math.min(WIDTH, math.ceil((left + width) * scale + originX))
    local endY = math.min(HEIGHT, math.ceil((top + height) * scale + originY))
    if endX > startX and endY > startY then
      local preview = Image(endX - startX, endY - startY, ColorMode.RGB)
      for pixel in preview:pixels() do
        local destX = math.floor((startX + pixel.x + 0.5 - originX) / scale) + 0.5
        local destY = math.floor((startY + pixel.y + 0.5 - originY) / scale) + 0.5
        local u, v = project(destX, destY)
        if u then
          pixel(toRgb(source:getPixel(math.floor(u * source.width), math.floor(v * source.height))))
        end
      end
      gc.opacity = math.floor(cel.opacity * cel.layer.opacity / 255)
      gc:drawImage(preview, startX, startY)
      gc.opacity = 255
    end

    gc.color = Color{ r = 144, g = 220, b = 255 }
    gc:strokeRect(Rectangle(math.floor(originX), math.floor(originY),
      math.floor(sprite.width * scale), math.floor(sprite.height * scale)))
    gc.color = Color{ r = 255, g = 242, b = 166 }
    gc:beginPath()
    gc:moveTo(corners[1].x * scale + originX, corners[1].y * scale + originY)
    for i = 2, 4 do
      gc:lineTo(corners[i].x * scale + originX, corners[i].y * scale + originY)
    end
    gc:closePath()
    gc:stroke()
    for _, point in ipairs(corners) do
      gc:fillRect(Rectangle(math.floor(point.x * scale + originX) - 3,
        math.floor(point.y * scale + originY) - 3, 7, 7))
    end
  end

  local function replaceCorners(nextCorners)
    corners, project = nextCorners, inverseProjection(nextCorners)
    dialog:modify{ id = "apply", enabled = not sameCorners(original, corners) }
    dialog:repaint()
  end

  local function startDrag(event)
    if event.button ~= MouseButton.LEFT then return end
    local hit, nearest = nil, 64
    for i, point in ipairs(corners) do
      local dx = point.x * scale + originX - event.x
      local dy = point.y * scale + originY - event.y
      local distance = dx * dx + dy * dy
      if distance <= nearest then hit, nearest = i, distance end
    end
    local mouseX, mouseY = (event.x - originX) / scale, (event.y - originY) / scale
    if hit or project(mouseX, mouseY) then
      drag = { x = mouseX, y = mouseY, corner = hit, start = corners }
      if event.shiftKey then
        local cx, cy = 0, 0
        for _, point in ipairs(corners) do cx, cy = cx + point.x / 4, cy + point.y / 4 end
        drag.center = { x = cx, y = cy }
        drag.angle = math.atan(mouseY - cy, mouseX - cx)
      end
    end
  end

  local function moveDrag(event)
    if not drag then return end
    local mouseX, mouseY = (event.x - originX) / scale, (event.y - originY) / scale
    local dx, dy = mouseX - drag.x, mouseY - drag.y
    local nextCorners = {}
    if drag.center then
      local cx, cy = drag.center.x, drag.center.y
      local angle = math.atan(mouseY - cy, mouseX - cx) - drag.angle
      local cosine, sine = math.cos(angle), math.sin(angle)
      for i, point in ipairs(drag.start) do
        local px, py = point.x - cx, point.y - cy
        nextCorners[i] = { x = cx + px * cosine - py * sine, y = cy + px * sine + py * cosine }
      end
    else
      for i, point in ipairs(drag.start) do
        nextCorners[i] = { x = point.x, y = point.y }
        if not drag.corner or i == drag.corner then
          nextCorners[i].x = point.x + math.floor(dx + 0.5)
          nextCorners[i].y = point.y + math.floor(dy + 0.5)
        end
      end
    end
    if validCorners(nextCorners) and not sameCorners(corners, nextCorners) then
      replaceCorners(nextCorners)
    end
  end

  local function zoom(event)
    if drag or event.deltaY == 0 then return end
    local nextScale = math.max(initialScale / 16,
      math.min(64, scale * (event.deltaY < 0 and 1.25 or 0.8)))
    originX = event.x - (event.x - originX) * nextScale / scale
    originY = event.y - (event.y - originY) * nextScale / scale
    scale = nextScale
    dialog:repaint()
  end

  local accepted = false
  dialog:label{ text = "Drag corners to warp. Drag inside to move." }
  dialog:label{ text = "Shift-drag to rotate. Scroll to zoom." }
  dialog:canvas{
    width = WIDTH,
    height = HEIGHT,
    onpaint = paint,
    onmousedown = startDrag,
    onmousemove = moveDrag,
    onmouseup = function(event)
      if event.button == MouseButton.LEFT then
        moveDrag(event)
        drag = nil
      end
    end,
    onwheel = zoom,
  }
  dialog:button{ text = "Reset", onclick = function()
    scale = initialScale
    originX = WIDTH / 2 - (x + source.width / 2) * scale
    originY = HEIGHT / 2 - (y + source.height / 2) * scale
    replaceCorners(original)
  end }
  dialog:button{ id = "apply", text = "Apply", enabled = false, onclick = function()
    accepted = true
    dialog:close()
  end }
  dialog:button{ id = "cancel", text = "Cancel" }
  dialog:show{ wait = true }

  if accepted then
    local result, newPosition = warp(source, corners)
    app.transaction("Free Transform", function()
      cel.image = result
      cel.position = newPosition
    end)
    app.refresh()
  end
end

local function freeTransform()
  local sprite, layer, cel = app.sprite, app.layer, app.cel
  if not sprite or not layer or not cel or not layer.isEditable or
      not layer.isImage or layer.isBackground or layer.isReference or layer.isTilemap then
    app.alert("Select a cel on an editable, transparent image layer.")
    return
  end
  for _, other in ipairs(layer.cels) do
    if other.frameNumber ~= cel.frameNumber and other.image.id == cel.image.id then
      app.alert("Unlink this cel before using Free Transform.")
      return
    end
  end
  showTransform(sprite, cel)
end

function init(plugin)
  if not app.isUIAvailable then return end
  if app.apiVersion < 35 then
    app.alert("Free Transform requires Aseprite 1.3.15 or later.")
    return
  end

  local group = "aseprite_free_transform_mode"
  plugin:newMenuGroup{ id = group, title = "Transform Mode", group = "edit_transform" }
  for _, mode in ipairs{ "Native", "Free" } do
    plugin:newCommand{
      id = "AsepriteFreeTransformMode" .. mode,
      title = mode,
      group = group,
      onclick = function() plugin.preferences.mode = mode end,
      onchecked = function() return (plugin.preferences.mode or "Native") == mode end,
    }
  end

  plugin:newCommand{
    id = "AsepriteFreeTransform",
    title = "Free Transform...",
    group = "edit_transform",
    onclick = freeTransform,
    onenabled = function() return app.cel ~= nil end,
  }

  listener = app.events:on("beforecommand", function(event)
    if event.name == "MaskContent" and plugin.preferences.mode == "Free" then
      event.stopPropagation()
      freeTransform()
    end
  end)
end

function exit()
  if listener then
    app.events:off(listener)
    listener = nil
  end
end
