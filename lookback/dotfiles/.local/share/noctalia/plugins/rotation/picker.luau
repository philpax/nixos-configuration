--!nonstrict
-- The transforms of Umbriel, with the place of the top of the phone in each
local ROTATIONS = {
  { transform = "normal", top = "up", text = "Upright" },
  { transform = "90", top = "left", text = "Left" },
  { transform = "270", top = "right", text = "Right" },
  { transform = "180", top = "down", text = "Upside down" },
}

-- The outline of the phone as it is held, with a mark at its top
local function phone(top: string, color: string)
  local upright = top == "up" or top == "down"
  local mark = ui.column({ width = if upright then 12 else 3, height = if upright then 3 else 12, radius = 1, fill = color }, {})
  return (if upright then ui.column else ui.row)({
    width = if upright then 28 else 52,
    height = if upright then 52 else 28,
    padding = 5,
    radius = 6,
    border = color,
    borderWidth = 2,
    align = "center",
    justify = if top == "up" or top == "left" then "start" else "end",
  }, { mark })
end

local function render(current: string)
  local buttons = {}
  for _, rotation in ROTATIONS do
    local active = rotation.transform == current
    local color = if active then "on_primary" else "on_surface"
    table.insert(buttons, ui.column({
      key = rotation.transform,
      flexGrow = 1,
      height = 100,
      padding = 8,
      radius = 12,
      align = "center",
      justify = "center",
      fill = if active then "primary" else "surface_variant",
      onClick = function()
        panel.close()
        noctalia.runAsync({ "rotate-screen", rotation.transform })
      end,
    }, {
      ui.column({ height = 60, align = "center", justify = "center" }, { phone(rotation.top, color) }),
      ui.label({ text = rotation.text, fontSize = 13, maxLines = 1, color = color }),
    }))
  end
  panel.render(ui.row({ gap = 8 }, buttons))
end

function onOpen()
  noctalia.runAsync({ "rotate-screen", "status" }, function(result)
    render(string.match(result.stdout, "%w+") or "")
  end)
end
