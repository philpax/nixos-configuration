--!nonstrict
-- The focused window's title.
local theme = require("./lib/theme.luau")

local MAX_WIDTH = 600

local function render(title: string)
  barWidget.setVisible(title ~= "")
  barWidget.render(ui.row({ height = theme.height, paddingH = theme.padding, align = "center" }, {
    ui.label({
      text = title,
      fontFamily = theme.font,
      fontSize = theme.fontSize,
      color = theme.fg,
      maxLines = 1,
      maxWidth = MAX_WIDTH,
      translateY = -2,
    }),
  }))
end

noctalia.compositor.subscribe({ events = { "windows" } }, function(event, data)
  if event ~= "windows" then
    return
  end
  for _, window in data do
    if window.focused then
      render(window.title or "")
      return
    end
  end
  render("")
end)

render("")
