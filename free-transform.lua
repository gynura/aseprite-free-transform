local WIDTH, HEIGHT = 400, 280
local MAX_PIXELS, MAX_SIDE = 16000000, 8192
local OUTPUT_OPTIONS = { "Current cel (1x)", "New sprite (2x)", "New sprite (4x)", "New sprite (8x)" }
local OUTPUT_SCALES = {
  [OUTPUT_OPTIONS[1]] = 1,
  [OUTPUT_OPTIONS[2]] = 2,
  [OUTPUT_OPTIONS[3]] = 4,
  [OUTPUT_OPTIONS[4]] = 8,
}

local function bounds(corners, resolution)
  local left, top = math.huge, math.huge
  local right, bottom = -math.huge, -math.huge
  for _, point in ipairs(corners) do
    left, top = math.min(left, point.x), math.min(top, point.y)
    right, bottom = math.max(right, point.x), math.max(bottom, point.y)
  end
  resolution = resolution or 1
  left, top = math.floor(left * resolution), math.floor(top * resolution)
  return left, top, math.ceil(right * resolution) - left, math.ceil(bottom * resolution) - top
end

local function fitsOutput(width, height)
  return width <= MAX_SIDE and height <= MAX_SIDE and width * height <= MAX_PIXELS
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
  return fitsOutput(width, height)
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

local function pixelSampler(source, project, rotated, smooth, resolution)
  local width, height = source.width, source.height
  local function at(x, y)
    local u, v = project(x, y)
    if u then return source:getPixel(math.floor(u * width), math.floor(v * height)) end
  end
  if resolution > 1 or not rotated then
    -- Sample the original texture at the output grid's pixel centers.
    -- A denser grid resolves the rotated footprint of each source pixel.
    return function(x, y) return at((x + 0.5) / resolution, (y + 0.5) / resolution) end
  end

  local color = app.pixelColor
  local gray = source.colorMode == ColorMode.GRAY
  local alphaOf = gray and color.grayaA or color.rgbaA
  if not smooth then
    local indexed = source.colorMode == ColorMode.INDEXED
    local transparent = source.spec.transparentColor
    local function visible(pixel)
      if pixel == nil then return false end
      if indexed then return pixel ~= transparent end
      return alphaOf(pixel) > 0
    end
    local votes = {}
    return function(x, y)
      local center = at(x + 0.5, y + 0.5)
      local total, best, bestCount = 0, nil, 0
      -- Use coverage to pick one source pixel value without blending colors.
      for row = 0, 3 do
        for column = 0, 3 do
          local pixel = at(x + (column + 0.5) / 4, y + (row + 0.5) / 4)
          if visible(pixel) then
            total = total + 1
            local count = (votes[pixel] or 0) + 1
            votes[pixel] = count
            if count > bestCount or (count == bestCount and pixel == center) then
              best, bestCount = pixel, count
            end
          end
        end
      end
      for pixel in pairs(votes) do votes[pixel] = nil end
      if total >= 6 then return best end
    end
  end

  -- Average premultiplied colors to avoid dark fringes at transparent edges.
  local redOf = gray and color.grayaV or color.rgbaR
  return function(x, y)
    local alpha, red, green, blue = 0, 0, 0, 0
    for row = 0, 3 do
      for column = 0, 3 do
        local pixel = at(x + (column + 0.5) / 4, y + (row + 0.5) / 4)
        if pixel then
          local a = alphaOf(pixel)
          alpha = alpha + a
          red = red + redOf(pixel) * a
          if not gray then
            green = green + color.rgbaG(pixel) * a
            blue = blue + color.rgbaB(pixel) * a
          end
        end
      end
    end
    if alpha == 0 then return end
    local a = math.floor(alpha / 16 + 0.5)
    local r = math.floor(red / alpha + 0.5)
    if gray then return color.graya(r, a) end
    return color.rgba(r, math.floor(green / alpha + 0.5), math.floor(blue / alpha + 0.5), a)
  end
end

local function warp(source, corners, sample, resolution)
  local left, top, width, height = bounds(corners, resolution)
  local spec = source.spec
  spec.width, spec.height = width, height
  local result = Image(spec)
  result:clear()
  for pixel in result:pixels() do
    local value = sample(left + pixel.x, top + pixel.y)
    if value then pixel(value) end
  end
  return result, Point(left, top)
end

local function paletteForCel(sprite, cel)
  local palettes = sprite.palettes
  local palette = palettes[1]
  for i = 2, #palettes do
    local candidate = palettes[i]
    if candidate.frame.frameNumber > cel.frameNumber then break end
    palette = candidate
  end
  return palette
end

local function previewColors(source, palette)
  local color = app.pixelColor
  if source.colorMode == ColorMode.INDEXED then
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
  local palette = source.colorMode == ColorMode.INDEXED and paletteForCel(sprite, cel)
  local toRgb = previewColors(source, palette)
  local initialScale = math.min(16, 300 / source.width, 190 / source.height)
  local scale = initialScale
  local originX = WIDTH / 2 - (x + source.width / 2) * scale
  local originY = HEIGHT / 2 - (y + source.height / 2) * scale
  local drag
  local rotated = false
  local canSmooth = source.colorMode ~= ColorMode.INDEXED
  local smoothRotation = false
  local resolution = 1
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

    local left, top, width, height = bounds(corners, resolution)
    local rasterScale = scale / resolution
    local startX = math.max(0, math.floor(left * rasterScale + originX))
    local startY = math.max(0, math.floor(top * rasterScale + originY))
    local endX = math.min(WIDTH, math.ceil((left + width) * rasterScale + originX))
    local endY = math.min(HEIGHT, math.ceil((top + height) * rasterScale + originY))
    if endX > startX and endY > startY then
      local preview = Image(endX - startX, endY - startY, ColorMode.RGB)
      local sample = pixelSampler(source, project, rotated, smoothRotation, resolution)
      local rows = {}
      for pixel in preview:pixels() do
        local destX = math.floor((startX + pixel.x + 0.5 - originX) / rasterScale)
        local destY = math.floor((startY + pixel.y + 0.5 - originY) / rasterScale)
        local row = rows[destY]
        if not row then
          row = {}
          rows[destY] = row
        end
        local value = row[destX]
        if value == nil then
          local sourcePixel = sample(destX, destY)
          value = sourcePixel and toRgb(sourcePixel) or 0
          row[destX] = value
        end
        pixel(value)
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

  local function updateOutput()
    local _, _, width, height = bounds(corners, resolution)
    local fits = fitsOutput(width, height)
    dialog:modify{
      id = "apply",
      text = resolution == 1 and "Apply" or "Render",
      enabled = fits and (resolution > 1 or not sameCorners(original, corners)),
    }
    dialog:modify{ id = "outputSize", text = fits and (width .. " x " .. height .. " px") or "Output too large" }
    if canSmooth then dialog:modify{ id = "smooth", enabled = resolution == 1 } end
    dialog:repaint()
  end

  local function replaceCorners(nextCorners)
    corners, project = nextCorners, inverseProjection(nextCorners)
    updateOutput()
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
        drag.wasRotated = rotated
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
    local nextRotated = rotated
    if drag.center then
      local cx, cy = drag.center.x, drag.center.y
      local angle = math.atan(mouseY - cy, mouseX - cx) - drag.angle
      local turns = math.floor(angle / (math.pi / 2) + 0.5)
      local snapped = math.abs(angle - turns * math.pi / 2) <= math.rad(3)
      local cosine, sine = math.cos(angle), math.sin(angle)
      if snapped then
        local quarter = turns % 4
        cosine = ({ 1, 0, -1, 0 })[quarter + 1]
        sine = ({ 0, 1, 0, -1 })[quarter + 1]
      end
      nextRotated = drag.wasRotated or not snapped
      -- A quarter turn can put a mixed-parity rectangle on half pixels.
      -- Round the position without changing its dimensions.
      local align = snapped and turns % 2 ~= 0 and not drag.wasRotated
      local a, b, _, d = table.unpack(drag.start)
      align = align and (a.x == b.x or a.y == b.y) and (a.x == d.x or a.y == d.y)
      for i, point in ipairs(drag.start) do
        local px, py = point.x - cx, point.y - cy
        local x = cx + px * cosine - py * sine
        local y = cy + px * sine + py * cosine
        if align then x, y = math.floor(x + 0.5), math.floor(y + 0.5) end
        nextCorners[i] = { x = x, y = y }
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
      rotated = nextRotated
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
  dialog:combobox{
    id = "output",
    label = "Output",
    options = OUTPUT_OPTIONS,
    option = OUTPUT_OPTIONS[1],
    onchange = function()
      resolution = OUTPUT_SCALES[dialog.data.output]
      updateOutput()
    end,
  }
  dialog:label{ id = "outputSize", text = source.width .. " x " .. source.height .. " px" }
  if canSmooth then
    dialog:check{ id = "smooth", text = "Smooth rotation", selected = false, onclick = function()
      smoothRotation = dialog.data.smooth
      dialog:repaint()
    end }
    dialog:newrow()
  end
  dialog:button{ text = "Reset", onclick = function()
    scale = initialScale
    originX = WIDTH / 2 - (x + source.width / 2) * scale
    originY = HEIGHT / 2 - (y + source.height / 2) * scale
    rotated = false
    replaceCorners(original)
  end }
  dialog:button{ id = "apply", text = "Apply", enabled = false, onclick = function()
    accepted = true
    dialog:close()
  end }
  dialog:button{ id = "cancel", text = "Cancel" }
  dialog:show{ wait = true }

  if accepted then
    local sample = pixelSampler(source, project, rotated, smoothRotation, resolution)
    local result, newPosition = warp(source, corners, sample, resolution)
    if resolution == 1 then
      app.transaction("Free Transform", function()
        cel.image = result
        cel.position = newPosition
      end)
    else
      local output = Sprite(result.spec)
      local layer = output.layers[1]
      app.transaction("Render Free Transform", function()
        if palette then output:setPalette(palette) end
        layer.name = cel.layer.name
        layer.opacity = cel.layer.opacity
        output:newCel(layer, 1, result, Point(0, 0)).opacity = cel.opacity
      end)
      app.sprite = output
    end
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

  plugin:newCommand{
    id = "AsepriteFreeTransform",
    title = "Free Transform...",
    group = "edit_transform",
    onclick = freeTransform,
    onenabled = function() return app.cel ~= nil end,
  }
end
