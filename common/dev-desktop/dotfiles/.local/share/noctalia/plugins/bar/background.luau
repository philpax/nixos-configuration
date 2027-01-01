--!nonstrict
local theme = require("./lib/theme.luau")

-- A machine can put its workspaces in a second row, which is a bar of its own.
local rows = 0
for _, name in noctalia.getSetting("bar.order") or { "default" } do
  if (noctalia.getSetting(`bar.{name}.position`) or "top") == "top" then
    rows += 1
  end
end

-- Layers follow the interface scale, which the bar does not.
local scale = noctalia.getSetting("accessibility.ui_scale") or 1
layer.render(ui.box({ height = rows * theme.height / scale, fill = theme.background }))
