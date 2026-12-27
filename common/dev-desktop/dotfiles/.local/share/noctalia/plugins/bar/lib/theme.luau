-- Shared look.
local theme = {
  height = 24,
  font = "CozetteUI",
  fontSize = 13,
  -- It is monospaced, so a sample string's width is its length times this.
  charWidth = 6,
  padding = 8,
  fg = "#ffffff",
  background = "#2b303b80",
  dimmed = "#ffffffa0",
  -- The same two, on a warning's light background
  ink = "#0c0e14",
  inkDimmed = "#0c0e14b0",
}

local function byte(linear: number): number
  local value = if linear <= 0.0031308 then 12.92 * linear else 1.055 * linear ^ (1 / 2.4) - 0.055
  return math.floor(math.clamp(value, 0, 1) * 255 + 0.5)
end

-- OKLCH, unlike HSV, keeps every hue equally bright.
local function oklch(lightness: number, chroma: number, hue: number, alpha: number): string
  local a, b = chroma * math.cos(math.rad(hue)), chroma * math.sin(math.rad(hue))
  local l = (lightness + 0.3963377774 * a + 0.2158037573 * b) ^ 3
  local m = (lightness - 0.1055613458 * a - 0.0638541728 * b) ^ 3
  local s = (lightness - 0.0894841775 * a - 1.2914855480 * b) ^ 3
  return string.format(
    "#%02x%02x%02x%02x",
    byte(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
    byte(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
    byte(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
    math.floor(alpha * 255 + 0.5)
  )
end

-- The colour that `top` gives when drawn over `bottom`, both "#rrggbbaa"
local function over(top: string, bottom: string): string
  local function channel(color: string, index: number): number
    return tonumber(color:sub(2 * index, 2 * index + 1), 16) / 255
  end
  local topAlpha, bottomAlpha = channel(top, 4), channel(bottom, 4) * (1 - channel(top, 4))
  local alpha = topAlpha + bottomAlpha
  local result = "#"
  for index = 1, 3 do
    local mixed = (channel(top, index) * topAlpha + channel(bottom, index) * bottomAlpha) / alpha
    result ..= string.format("%02x", math.floor(mixed * 255 + 0.5))
  end
  return result .. string.format("%02x", math.floor(alpha * 255 + 0.5))
end

-- `base` is behind the whole pill, and `fill` is drawn over it as far as the pill's level. A warning
-- keeps the hue but takes the light pair, under dark text. `filled` is what the two look like together,
-- and `line` divides the pills of a group.
local function tone(lightness: number, chroma: number, hue: number, base: string?)
  local function pair(base: string, fill: string)
    return { base = base, fill = fill, filled = over(fill, base) }
  end
  local normal = pair(base or oklch(lightness, chroma, hue, 0.35), oklch(lightness, chroma, hue, 0.7))
  normal.line = oklch(0.68, chroma, hue, 0.6)
  normal.light = pair(oklch(0.64, chroma, hue, 0.9), oklch(0.8, chroma, hue, 1))
  return normal
end

-- Groups meet without a line, so an empty pill has to show its hue: its base is the more saturated.
local function group(hue: number)
  return tone(0.52, 0.08, hue, oklch(0.5, 0.13, hue, 0.42))
end

-- A pill has its group's tone until its state calls for one of the last two. The groups stay clear
-- of red and green, so that those always mean something.
theme.tones = {
  network = group(250),
  device = group(272),
  ai = group(294),
  system = group(316),
  power = group(338),
  neutral = tone(0.52, 0.02, 294), -- the tray's colour in common.toml is this one's base
  good = tone(0.58, 0.14, 148),
  critical = tone(0.56, 0.18, 25),
}

-- Colours for names: the accents of Catppuccin Mocha, which were designed as a set. Consecutive ones are
-- kept apart in hue, as that is where a name goes when its own colour is taken.
local PALETTE = {
  "#f5e0dc", -- rosewater
  "#eba0ac", -- maroon
  "#89dceb", -- sky
  "#f2cdcd", -- flamingo
  "#fab387", -- peach
  "#74c7ec", -- sapphire
  "#f5c2e7", -- pink
  "#f9e2af", -- yellow
  "#89b4fa", -- blue
  "#cba6f7", -- mauve
  "#a6e3a1", -- green
  "#b4befe", -- lavender
  "#f38ba8", -- red
  "#94e2d5", -- teal
}

-- The tone for each of a list of names. A name's hash picks its colour, or the next free one if another name
-- has that. Names take their turn alphabetically, so their order in the list makes no difference.
function theme.nameTones(names: { string })
  local sorted = table.clone(names)
  table.sort(sorted)
  local tones, taken = {}, {}
  for count, name in sorted do
    local hash = 5381
    for _, code in { string.byte(name, 1, -1) } do
      hash = (hash * 31 + code) % 2 ^ 32
    end
    local slot = hash % 997 % #PALETTE + 1
    while count <= #PALETTE and taken[slot] do
      slot = slot % #PALETTE + 1
    end
    taken[slot] = true
    -- They are pastels, meant for text, so they are thinned over the dark bar to go behind it.
    tones[name] = { base = PALETTE[slot] .. "5c", filled = PALETTE[slot] .. "a8" }
  end
  return tones
end

-- Pills are parallelograms, whose sloping ends are drawn separately from the body between them. A slope is
-- drawn as steps, from the top: the pill on its right gains a pixel at each, and the one on its left loses
-- one.
local STEPS = 12
local STEP_HEIGHT = theme.height / STEPS
local LINE = 1
theme.clear = "#00000000"
theme.slope = STEPS + 1 -- how much longer a pill is than its body
theme.bodyPadding = 3 -- the slopes add to it

-- The ends of a pill:
--   filled, base   its colours where its level reaches, and past that
--   start          how many pixels are filled, up to the length of the slope
--   finish         how many are filled past the body
-- This is a pill of one colour.
function theme.plain(color: string)
  return { filled = color, base = color, start = 0, finish = 0 }
end

-- One step of a slope or body, from { width, colour } pairs
local function strip(spans)
  local boxes = {}
  for _, span in spans do
    if span[1] > 0 then
      table.insert(boxes, ui.box({ width = span[1], height = STEP_HEIGHT, fill = span[2] }))
    end
  end
  return ui.row({ height = STEP_HEIGHT, gap = 0 }, boxes)
end

-- The steps where two pills meet, with an optional line between them. `theme.joinWidth` is their width.
function theme.join(left, right, line: string?)
  local strips = {}
  for step = 1, STEPS do
    local leftWidth = theme.slope - step
    local leftFilled = math.clamp(left.finish - step, 0, leftWidth)
    local rightFilled = math.min(right.start, step)
    table.insert(strips, strip({
      { leftFilled, left.filled },
      { leftWidth - leftFilled, left.base },
      { if line then LINE else 0, line or theme.clear },
      { rightFilled, right.filled },
      { step - rightFilled, right.base },
    }))
  end
  return strips
end

function theme.joinWidth(line: string?): number
  return theme.slope + (if line then LINE else 0)
end

-- A body whose level ends in a slope
function theme.body(width: number, filled: number, tone)
  local strips = {}
  for step = 1, STEPS do
    local stepFilled = math.clamp(filled - step, 0, width)
    table.insert(strips, strip({ { stepFilled, tone.filled }, { width - stepFilled, tone.base } }))
  end
  return ui.column({ width = width, height = theme.height, gap = 0 }, strips)
end

-- Noctalia centres text two pixels too low for this font.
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
