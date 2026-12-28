--!nonstrict
local theme = require("./lib/theme.luau")
local pills = require("./lib/pills.luau")

local kind = noctalia.getConfig("kind")
local pill = pills[kind]
if pill == nil then
  error(`no pill called {kind}`)
end

-- Edges --------------------------------------------------------------------------------------

-- The pills of a group have a thin line between them, and groups meet directly. Each pill draws the join
-- after it. For that, a pill publishes what its ends look like, or false while it is hidden. Widgets are
-- found by name, which has to match their `kind`.
local TRAY = theme.plain(theme.tones.neutral.base)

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

local function join(key: string, left, right, line: string?)
  return ui.column(
    { key = key, width = theme.joinWidth(line), height = theme.height, gap = 0 },
    theme.join(left, right, line)
  )
end

-- Content ------------------------------------------------------------------------------------

-- Parts are separated by the width of a character.
local function partsWidth(parts): number
  local width = (#parts - 1) * theme.charWidth
  for _, part in parts do
    if type(part) == "string" then
      width += theme.textWidth(part)
    elseif part.dim then
      width += theme.textWidth(part.dim)
    else
      width += math.max(partsWidth(part.above), partsWidth(part.below))
    end
  end
  return width
end

local function drawParts(parts, fg: string, dimmed: string, drop: number?)
  local drawn = {}
  for _, part in parts do
    if type(part) == "string" then
      table.insert(drawn, theme.label(part, fg, drop))
    elseif part.dim then
      table.insert(drawn, theme.label(part.dim, dimmed, drop))
    else
      -- Two lines only just fit, so they are moved together, away from the edges of the bar.
      local function line(lineParts, lineDrop: number)
        return ui.row(
          { height = theme.height / 2, gap = theme.charWidth, align = "center", justify = "end" },
          drawParts(lineParts, fg, dimmed, lineDrop)
        )
      end
      table.insert(drawn, ui.column({ width = partsWidth({ part }), height = theme.height, gap = 0 }, {
        line(part.above, 1),
        line(part.below, 0),
      }))
    end
  end
  return drawn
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
  local labels = drawParts(state.parts, fg, dimmed)
  -- The sample holds the width, so neighbours stay put as the value changes.
  local content = math.max(theme.textWidth(pill.sample or ""), partsWidth(state.parts))
  local width = content + 2 * theme.bodyPadding
  local filled = math.floor((width + theme.slope) * math.clamp(state.level or 0, 0, 1) + 0.5)
  local edges = {
    filled = tone.filled,
    base = tone.base,
    start = math.min(filled, theme.slope),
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
    table.insert(children, join("before", theme.plain(theme.clear), edges))
  elseif before.name == "tray" then
    table.insert(children, join("before", TRAY, edges, lineTo(before.name))) -- the tray cannot draw its own
  end
  table.insert(children, ui.column({ key = "body", width = width, height = theme.height, align = "start", gap = 0 }, {
    theme.body(width, filled, tone),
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
    table.insert(children, join("after", edges, after.edges, lineTo(after.name)))
  else
    -- The end of the bar is upright, so it needs the padding that a slope would have added.
    table.insert(children, ui.box({ key = "after", width = theme.padding - theme.bodyPadding, height = theme.height, fill = tone.base }))
  end
  barWidget.render(ui.row({ height = theme.height, gap = 0 }, children))
end

-- state: { parts, level?, tone?, tooltip? }, or nil to hide the pill.
--   parts   strings, { dim = string } for text that matters less, or { above = parts, below = parts } for
--           two lines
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

-- Saving power -------------------------------------------------------------------------------

local saver = noctalia.getConfig("saver")

-- The kernel's file for the state of this output, in a folder such as card1-eDP-1
local power = nil
if saver then
  for _, name in noctalia.listDir("/sys/class/drm") or {} do
    if name:match("^card%d+%-(.+)$") == output then
      power = `/sys/class/drm/{name}/dpms`
    end
  end
end

local function screenOff(): boolean
  return power ~= nil and (noctalia.readFile(power) or ""):match("^Off") ~= nil
end

noctalia.setUpdateInterval((pill.interval or 5000) * (if saver then 5 else 1))

function update()
  if not screenOff() then
    pill.poll(show)
  end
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
pill.poll(show) -- also while the screen is off, so that there is something to show when it wakes
