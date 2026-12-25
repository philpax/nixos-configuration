--!nonstrict
local theme = require("./lib/theme.luau")

-- Layers follow the interface scale, which the bar does not.
local scale = noctalia.getSetting("accessibility.ui_scale") or 1
local height = (theme.height + theme.border) / scale

-- The line is translucent, and drawn over the background.
layer.render(ui.column({ align = "stretch" }, {
  ui.column({ height = height, fill = theme.background, justify = "end" }, {
    ui.box({ fill = theme.line, height = theme.border / scale }),
  }),
}))
