--!nonstrict
local theme = require("./lib/theme.luau")
local pills = require("./lib/pills.luau")

local kind = noctalia.getConfig("kind")
local pill = pills[kind]
if pill == nil then
  error(`no pill called {kind}`)
end

-- state: { text, color?, tooltip? }, or nil to hide the pill.
local function show(state)
  barWidget.setVisible(state ~= nil)
  if state == nil then
    return
  end
  -- The sample holds the width, so neighbours stay put as the value changes.
  local width = math.max(theme.textWidth(pill.sample or ""), theme.textWidth(state.text))
  barWidget.render(ui.row({
    height = theme.height,
    width = width + 2 * theme.padding,
    align = "center",
    justify = "center",
    fill = state.color or theme.slice(pill.hue),
    radius = 0,
  }, { theme.label(state.text) }))
  barWidget.setTooltip(state.tooltip)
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
