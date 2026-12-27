--!nonstrict
local theme = require("./lib/theme.luau")

-- Layers follow the interface scale, which the bar does not.
local scale = noctalia.getSetting("accessibility.ui_scale") or 1
layer.render(ui.box({ height = theme.height / scale, fill = theme.background }))
