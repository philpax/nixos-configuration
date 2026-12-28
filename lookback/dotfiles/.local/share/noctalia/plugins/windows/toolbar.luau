--!nonstrict
local windows = require("./lib/windows.luau")

local shown, workspace = {}, ""

local function button(glyph: string, text: string, onClick: () -> (), variant: string?)
  return ui.button({
    key = text,
    glyph = glyph,
    text = text,
    fontSize = 13,
    glyphSize = 18,
    flexGrow = 1,
    variant = variant or "default",
    onClick = onClick,
  })
end

local function hide()
  noctalia.state.set("hide", noctalia.nowMs())
end

-- A button that runs actions on the selected window
local function act(glyph: string, text: string, id: string, ...: any)
  local actions = { { action = "window-focus", window = id }, ... }
  return button(glyph, text, function() windows.run(actions) end)
end

local function request(how: string, first: string, second: string?)
  noctalia.state.set("request", { how = how, first = first, second = second, at = noctalia.nowMs() })
end

-- Splitting needs a second window, which the launcher opens.
local function split(glyph: string, text: string, how: string, id: string)
  return button(glyph, text, function()
    windows.run({ { action = "window-focus", window = id } }, function()
      request(how, id)
      hide()
      noctalia.runAsync({ "noctalia", "msg", "panel-open", "launcher" })
    end)
  end)
end

local function pair(glyph: string, text: string, how: string, first: string, second: string)
  return button(glyph, text, function()
    request(how, first, second)
    noctalia.state.set("selected", {})
  end, "primary")
end

local function row(buttons)
  return ui.row({ gap = 6, height = 50 }, buttons)
end

-- Every tiled window of the workspace, in place, including those that are scrolled off the screen
local function map(selected)
  local columns = {}
  for _, window in windows.tiled(shown, workspace) do
    columns[window.column] = columns[window.column] or {}
    local index = table.find(selected, window.id)
    table.insert(columns[window.column], ui.column({
      key = window.id,
      flexGrow = 1,
      align = "center",
      justify = "center",
      radius = 4,
      fill = if index then "primary/0.5" else "surface_container",
      border = if index then "primary" elseif windows.onScreen(window) then "#ffffff90" else "#ffffff30",
      borderWidth = 2,
      onClick = function() windows.tap(window.id) end,
    }, {
      ui.label({
        text = (if index then `{index}: ` else "") .. (window.app_id:match("([^.]+)$") or "?"),
        fontSize = 14,
        maxLines = 1,
        color = "#ffffff",
      }),
      ui.label({ text = window.title, fontSize = 12, maxLines = 1, color = "#ffffffa0" }),
    }))
  end
  local order = {}
  for column in columns do
    table.insert(order, column)
  end
  table.sort(order)
  local cells = {}
  for _, column in order do
    table.insert(cells, ui.column({ key = `column-{column}`, gap = 4, flexGrow = 1 }, columns[column]))
  end
  return ui.row({ height = 90, gap = 6 }, cells)
end

local function buttons(selected)
  local first, second = selected[1], selected[2]
  if first == nil then
    return {
      ui.label({ text = "Tap a window to change it, or two to swap them.", fontSize = 15, textAlign = "center", color = "#ffffff" }),
      -- Done stays in the last row, so that it is never where another button just was.
      ui.spacer({ flexGrow = 1 }),
      row({ button("check", "Done", hide) }),
    }
  elseif second then
    return {
      row({ pair("arrows-exchange", "Swap", "swap", first, second) }),
      row({
        pair("layout-rows", "Stack", "stack", first, second),
        pair("layout-columns", "Side by side", "beside", first, second),
      }),
      ui.spacer({ flexGrow = 1 }),
      row({ button("check", "Done", hide) }),
    }
  end

  local window = windows.find(shown, first)
  if window == nil then
    return {}
  end
  local floating = window.floating
  return {
    row({
      act("arrow-left", "Left", first, { action = if floating then "window-move-left" else "column-move-left" }),
      act("arrow-right", "Right", first, { action = if floating then "window-move-right" else "column-move-right" }),
      act("arrow-up", "Up", first, { action = "window-move-up" }),
      act("arrow-down", "Down", first, { action = "window-move-down" }),
    }),
    row({
      act("minus", "Width", first, { action = "window-modify-primary-extent", delta = -0.1 }),
      act("plus", "Width ", first, { action = "window-modify-primary-extent", delta = 0.1 }),
      act("minus", "Height", first, { action = "window-modify-secondary-extent", delta = -0.1 }),
      act("plus", "Height ", first, { action = "window-modify-secondary-extent", delta = 0.1 }),
    }),
    row({
      split("layout-rows", "Split down", "stack", first),
      split("layout-columns", "Split right", "beside", first),
      act("arrow-bar-to-right", "Pop out", first, { action = "window-consume-or-expel-right" }),
    }),
    row({
      act("app-window", if floating then "Tile" else "Float", first, { action = "window-toggle-floating" }),
      act("folders", "Tabs", first, { action = "column-toggle-tabbed" }),
      button("x", "Close", function() windows.run({ { action = "window-close", window = first } }) end, "destructive"),
      button("check", "Done", hide),
    }),
  }
end

local function render()
  local selected = windows.selected()
  local children = buttons(selected)
  table.insert(children, 1, map(selected))
  layer.render(ui.column({ gap = 6, padding = 8, flexGrow = 1, fill = "#0c0e14f0", justify = "start" }, children))
end

noctalia.state.watch("selected", render)
windows.watch(function(list, active)
  shown, workspace = list, active
  -- A window that was closed, or left the workspace, cannot stay selected.
  local kept = {}
  for _, id in windows.selected() do
    if windows.find(list, id) then
      table.insert(kept, id)
    end
  end
  if #kept ~= #windows.selected() then
    noctalia.state.set("selected", kept)
  end
  render()
end)
