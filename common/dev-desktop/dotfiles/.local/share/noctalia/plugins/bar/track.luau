--!nonstrict
-- The track that just started, laid out like Blackbird's now-playing bar: the cover, the track, and
-- the album. A player can say which colours to use, as Blackbird does, and otherwise they come from
-- the theme. It opens and closes like Noctalia's on-screen display. tracks.luau shows it, says when
-- to close, and hides it afterwards.
local theme = require("./lib/theme.luau")

local DURATION = 200 -- milliseconds
local MAX_CELLS = 130

-- Layers follow the interface scale, but the font's and the cover's pixels should not.
local scale = noctalia.getSetting("accessibility.ui_scale") or 1
local function px(pixels: number): number
  return pixels / scale
end

local PADDING = 6
-- Four cells wide and two lines high in the terminal.
local COVER = 24
local LINE = 13
local HEIGHT = 2 * LINE + 2 * PADDING

local track = noctalia.state.get("track") or { title = "", colors = {} }
local leaving = false
local progress = 0 -- of the current direction, from 0 to 1

-- The card grows by a set amount each frame, so its full width has to be known. Hangul, the CJK
-- scripts, and emoji come from other fonts and take about two cells. Symbols and punctuation between
-- them, such as hearts and curly quotes, are Cozette's and take one.
local function cells(text: string): number
  local count = 0
  for _, code in utf8.codes(text) do
    local wide = (code >= 0x1100 and code < 0x1200) or code >= 0x2e80
    count += if wide then 2.2 else 1
  end
  return count
end

local COLORS = {
  title = "primary",
  artist = "tertiary",
  album = "secondary",
  albumArtist = "tertiary",
  playCount = "on_surface_variant",
  heart = "error",
  dim = "on_surface_variant",
}

-- The two lines, as spans of text in the colour of their role. Spans are a space apart, and one that
-- may `shrink` does if its line is too long.
local function describe()
  local first, second = {}, {}
  if track.starred then
    table.insert(first, { role = "heart", text = "♥" })
  end
  if track.artist and track.artist ~= track.albumArtist then
    table.insert(first, { role = "artist", text = track.artist })
  end
  table.insert(first, { role = "title", text = track.title, shrink = true })
  if track.plays then
    table.insert(first, { role = "playCount", text = tostring(track.plays) })
  end

  if track.albumStarred then
    table.insert(second, { role = "heart", text = "♥" })
  end
  if track.album then
    table.insert(second, { role = "album", text = track.album, shrink = true })
  end
  if track.album and track.albumArtist then
    table.insert(second, { role = "dim", text = "by" })
  end
  if track.albumArtist then
    table.insert(second, { role = "albumArtist", text = track.albumArtist })
  end
  return { first, second }
end

-- The line's labels, and its width in pixels. A line that is too long shortens its title.
local function line(spans)
  local total = math.max(#spans - 1, 0)
  for _, span in spans do
    total += cells(span.text)
  end
  local excess = math.ceil(math.max(total - MAX_CELLS, 0))
  local labels = {}
  for index, span in spans do
    local count = cells(span.text)
    if span.shrink and excess > 0 then
      count = math.max(count - excess, 10)
    end
    local space = if index > 1 then theme.charWidth else 0
    local width = math.ceil(count * theme.charWidth)
    table.insert(labels, ui.box({ key = "space-" .. index, width = px(space), height = 1 }))
    table.insert(labels, ui.row({ key = "text-" .. index, width = px(width), align = "center" }, {
      ui.label({
        text = span.text,
        color = track.colors[span.role] or COLORS[span.role],
        fontFamily = theme.font,
        fontWeight = "normal",
        fontSize = 14,
        maxLines = 1,
        maxWidth = px(width + 1),
      }),
    }))
  end
  return ui.row({ height = px(LINE), align = "center", gap = 0 }, labels),
    math.ceil(math.min(total, MAX_CELLS) * theme.charWidth)
end

-- Noctalia's curves: ease-out cubic to open, ease-in quadratic to close.
local function reveal(): number
  return if leaving then 1 - progress ^ 2 else 1 - (1 - progress) ^ 3
end

local function render()
  local shown = reveal()
  local lines, longest = {}, 0
  for _, spans in describe() do
    local row, width = line(spans)
    table.insert(lines, row)
    longest = math.max(longest, width)
  end
  local art = {}
  if track.art then
    art = { ui.image({ path = track.art, width = px(COVER), height = px(COVER), fit = "cover" }) }
  end

  local full = longest + 2 * PADDING + (if track.art then COVER + PADDING else 0)
  local width = math.max(math.floor(full * shown + 0.5), 1)
  -- The card opens from the right edge of the screen, over contents that stay where they are.
  layer.render(ui.row({ width = px(full), height = px(HEIGHT), justify = "end" }, {
    ui.row({
      width = px(width),
      height = px(HEIGHT),
      clip = true,
      -- The terminal's background. Umbriel blurs what is behind it.
      fill = "#000000cc",
      border = "outline_variant",
      borderWidth = 1,
      visible = shown > 0,
    }, {
      ui.row({
        width = px(full),
        height = px(HEIGHT),
        padding = px(PADDING),
        gap = px(PADDING),
        align = "center",
        translateX = px(width - full),
        opacity = math.clamp((shown - 0.15) / 0.85, 0, 1),
      }, {
        ui.row({ visible = track.art ~= nil }, art),
        ui.column({ gap = 0 }, lines),
      }),
    }),
  }))
end

function onFrameTick(delta)
  -- The first frame can come long after the last one, and must not skip the animation.
  progress = math.min(progress + math.min(tonumber(delta) or 0, 32) / DURATION, 1)
  render()
  layer.setNeedsFrameTick(progress < 1)
end

noctalia.state.watch("track", function(value)
  track = value or { title = "", colors = {} }
  render()
end)

noctalia.state.watch("leaving", function(value)
  if value ~= leaving then
    leaving = value
    progress = 0
    layer.setNeedsFrameTick(true)
  end
end)

render()
layer.setNeedsFrameTick(true)
