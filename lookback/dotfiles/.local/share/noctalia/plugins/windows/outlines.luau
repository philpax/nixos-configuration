--!nonstrict
local windows = require("./lib/windows.luau")

-- The layer starts below the bars at the top, and Umbriel's coordinates start at the edge of the screen.
local top = 0
for _, name in noctalia.getSetting("bar.order") or { "default" } do
  if (noctalia.getSetting(`bar.{name}.position`) or "top") == "top" then
    top += noctalia.getSetting(`bar.{name}.thickness`) or 0
  end
end

local shown = {}

local function render()
  local selected = windows.selected()
  local outlines, used = {}, 0
  for _, window in shown do
    if windows.onScreen(window) then
      local index = table.find(selected, window.id)
      -- A column lays its children out one below the other, so each is moved from there to its window.
      table.insert(outlines, ui.column({
        key = window.id,
        width = window.w,
        height = window.h,
        translateX = window.x,
        translateY = window.y - top - used,
        align = "center",
        justify = "center",
        fill = if index then "primary/0.35" else "#00000050",
        border = if index then "primary" else "#ffffff90",
        borderWidth = if index then 4 else 2,
        onClick = function() windows.tap(window.id) end,
      }, {
        ui.label({ text = if index then tostring(index) else "", fontSize = 72, fontWeight = "bold", color = "#ffffff" }),
      }))
      used += window.h
    end
  end
  layer.render(ui.column({ gap = 0, align = "start", flexGrow = 1 }, outlines))
end

noctalia.state.watch("selected", render)
windows.watch(function(list)
  -- Floating windows are above the tiled ones, so their outlines are drawn last.
  table.sort(list, function(a, b) return not a.floating and b.floating end)
  shown = list
  render()
end)
