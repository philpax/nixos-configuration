-- Shared look, from quickshell's Theme.qml.
local theme = {
  height = 24,
  border = 3,
  font = "CozetteUI",
  fontSize = 13,
  -- It is monospaced, so a sample string's width is its length times this.
  charWidth = 6,
  padding = 8,
  fg = "#ffffff",
  background = "#2b303b80",
  line = "#646e7d80",
  good = "#3aa54b80",
  critical = "#a53a3a80",
  muted = "#696c7280",
  idleActive = "#848aa580",
}

-- Pills share one saturation, value, and alpha, and differ by hue.
function theme.hue(degrees: number): string
  local s, v = 0.6, 0.647
  local c = v * s
  local h = (degrees % 360) / 60
  local x = c * (1 - math.abs(h % 2 - 1))
  local r, g, b = 0, 0, 0
  if h < 1 then r, g = c, x
  elseif h < 2 then r, g = x, c
  elseif h < 3 then g, b = c, x
  elseif h < 4 then g, b = x, c
  elseif h < 5 then r, b = x, c
  else r, b = c, x end
  local function byte(channel: number): number
    return math.floor((channel + v - c) * 255 + 0.5)
  end
  return string.format("#%02x%02x%02x80", byte(r), byte(g), byte(b))
end

-- Each pill takes an even slice of the colour wheel, in bar order.
local PILLS = 17
function theme.slice(index: number): string
  return theme.hue(360 * index / PILLS)
end

-- Noctalia centres text two pixels lower than Qt did.
function theme.label(text: string, color: string?, drop: number?)
  return ui.label({
    text = text,
    fontFamily = theme.font,
    fontSize = theme.fontSize,
    color = color or theme.fg,
    maxLines = 1,
    translateY = (drop or 0) - 2,
  })
end

function theme.textWidth(text: string): number
  return (utf8.len(text) or #text) * theme.charWidth
end

return theme
