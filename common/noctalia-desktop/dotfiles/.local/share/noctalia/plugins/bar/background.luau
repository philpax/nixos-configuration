--!nonstrict
local theme = require("./lib/theme.luau")

layer.render(ui.column({ flexGrow = 1 }, {
  ui.box({ fill = theme.background, height = theme.height }),
  ui.box({ fill = theme.line, height = theme.border }),
}))
