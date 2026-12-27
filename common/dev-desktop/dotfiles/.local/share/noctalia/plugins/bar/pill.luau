--!nonstrict
local theme = require("./lib/theme.luau")
local pills = require("./lib/pills.luau")

local kind = noctalia.getConfig("kind")
local pill = pills[kind]
if pill == nil then
  error(`no pill called {kind}`)
end

-- Edges --------------------------------------------------------------------------------------

-- Pills are parallelograms. Those of a group have a thin line between them, and groups meet directly.
-- Each pill draws the join after it, which is the sloping ends on both sides and any line. For that, a
-- pill publishes what its ends look like, or false while it is hidden. Widgets are found by name, which
-- has to match their `kind`.
--
-- A slope is drawn as steps, from the top: the pill on its right gains a pixel at each, and the one on
-- its left loses one.
local STEPS = 12
local STEP_HEIGHT = theme.height / STEPS
local SLOPE = STEPS + 1 -- how much longer a pill is than its body, the part between its slopes
local LINE = 1
local PADDING = 3 -- the slopes add to it
local CLEAR = "#00000000"

-- filled, base   the colours of the pill where its level reaches, and past that
-- start          how many pixels are filled, up to the length of the slope
-- finish         how many are filled past the body
local function plain(color: string)
  return { filled = color, base = color, start = 0, finish = 0 }
end
local TRAY = plain(theme.tones.neutral.base)

local order = noctalia.getSetting("bar.default.end") or {}
local position = table.find(order, kind)

-- Each output has a bar of its own, whose pills may not show the same. The name is read once, as it is
-- missing inside callbacks.
local output = barWidget.outputName() or ""
local function edgesKey(name: string): string
  return `ends-{output}-{name}`
end

local function edgesOf(name: string)
  return if name == "tray" then TRAY else noctalia.state.get(edgesKey(name))
end

-- The colour of the line between this pill and another widget, or nil if their groups differ
local function lineTo(name: string): string?
  local group = if name == "tray" then "neutral" else pills[name].group
  return if group == pill.group then theme.tones[group].line else nil
end

-- The nearest visible widget: 1 looks after this one, and -1 before it.
local function neighbour(direction: number)
  local index = if position then position + direction else 0
  while order[index] ~= nil do
    local edges = edgesOf(order[index])
    if edges then
      return { index = index, name = order[index], edges = edges }
    end
    index += direction
  end
  return nil
end

local function publish(edges)
  local key = edgesKey(kind)
  local old = noctalia.state.get(key)
  local same = old == edges
  if old and edges then
    same = old.filled == edges.filled
      and old.base == edges.base
      and old.start == edges.start
      and old.finish == edges.finish
  end
  if not same then
    noctalia.state.set(key, edges)
  end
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

local function slope(key: string, left, right, line: string?)
  local gap = if line then LINE else 0
  local strips = {}
  for step = 1, STEPS do
    local leftWidth = SLOPE - step
    local leftFilled = math.clamp(left.finish - step, 0, leftWidth)
    local rightFilled = math.min(right.start, step)
    table.insert(strips, strip({
      { leftFilled, left.filled },
      { leftWidth - leftFilled, left.base },
      { gap, line or CLEAR },
      { rightFilled, right.filled },
      { step - rightFilled, right.base },
    }))
  end
  return ui.column({ key = key, width = SLOPE + gap, height = theme.height, gap = 0 }, strips)
end

local function background(width: number, filled: number, tone)
  local strips = {}
  for step = 1, STEPS do
    local stepFilled = math.clamp(filled - step, 0, width)
    table.insert(strips, strip({ { stepFilled, tone.filled }, { width - stepFilled, tone.base } }))
  end
  return ui.column({ width = width, height = theme.height, gap = 0 }, strips)
end

-- Content ------------------------------------------------------------------------------------

-- Parts are separated by the width of a character.
local function partsWidth(parts): number
  local width = (#parts - 1) * theme.charWidth
  for _, part in parts do
    width += theme.textWidth(if type(part) == "table" then part.dim else part)
  end
  return width
end

-- What to draw, or nil while the pill is hidden
local current = nil
-- The neighbours it was last drawn with
local before, after = nil, nil

local function measure(state)
  local warning = state.tone == "warning"
  local tone = theme.tones[if warning then pill.group else state.tone or pill.group]
  if warning then
    tone = tone.light
  end
  local fg = if warning then theme.ink else theme.fg
  local dimmed = if warning then theme.inkDimmed else theme.dimmed
  local labels = {}
  for _, part in state.parts do
    table.insert(labels, if type(part) == "table" then theme.label(part.dim, dimmed) else theme.label(part, fg))
  end
  -- The sample holds the width, so neighbours stay put as the value changes.
  local content = math.max(theme.textWidth(pill.sample or ""), partsWidth(state.parts))
  local width = content + 2 * PADDING
  local filled = math.floor((width + SLOPE) * math.clamp(state.level or 0, 0, 1) + 0.5)
  local edges = {
    filled = tone.filled,
    base = tone.base,
    start = math.min(filled, SLOPE),
    finish = math.max(filled - width, 0),
  }
  return { labels = labels, width = width, filled = filled, tone = tone, edges = edges }
end

-- This runs when a neighbour changes, so it must not publish: that would set off the neighbours in turn.
local function render()
  if current == nil then
    return
  end
  local labels, width, filled = current.labels, current.width, current.filled
  local tone, edges = current.tone, current.edges
  before, after = neighbour(-1), neighbour(1)
  local children = {}
  if before == nil then
    table.insert(children, slope("before", plain(CLEAR), edges))
  elseif before.name == "tray" then
    table.insert(children, slope("before", TRAY, edges, lineTo(before.name))) -- the tray cannot draw its own
  end
  table.insert(children, ui.column({ key = "body", width = width, height = theme.height, align = "start", gap = 0 }, {
    background(width, filled, tone),
    -- Laid out below the background, and drawn over it.
    ui.row({
      width = width,
      height = theme.height,
      translateY = -theme.height,
      gap = theme.charWidth,
      align = "center",
      justify = "center",
    }, labels),
  }))
  if after ~= nil then
    table.insert(children, slope("after", edges, after.edges, lineTo(after.name)))
  else
    -- The end of the bar is upright, so it needs the padding that a slope would have added.
    table.insert(children, ui.box({ key = "after", width = theme.padding - PADDING, height = theme.height, fill = tone.base }))
  end
  barWidget.render(ui.row({ height = theme.height, gap = 0 }, children))
end

-- state: { parts, level?, tone?, tooltip? }, or nil to hide the pill.
--   parts   strings, or { dim = string } for text that matters less
--   level   how much of the pill to fill, from 0 to 1
--   tone    a name from theme.tones, in place of the group's, or "warning" to invert the group's
local function show(state)
  barWidget.setVisible(state ~= nil)
  current = if state then measure(state) else nil
  if current == nil then
    publish(false)
    return
  end
  publish(current.edges)
  render()
  barWidget.setTooltip(state.tooltip)
end

for index, name in order do
  if name ~= kind and pills[name] ~= nil then
    noctalia.state.watch(edgesKey(name), function()
      -- A change past the nearest visible pills makes no difference here.
      if index >= (if before then before.index else 1) and index <= (if after then after.index else #order) then
        render()
      end
    end)
  end
end

noctalia.setUpdateInterval(pill.interval or 5000)

function update()
  pill.poll(show)
end

if pill.click ~= nil then
  function onClick()
    pill.click(show)
  end
end

if pill.step ~= nil then
  function onScroll(axis, steps)
    if axis == "vertical" then
      pill.step(-steps, show)
    end
  end
end

if pill.start ~= nil then
  pill.start(show)
end
update()
