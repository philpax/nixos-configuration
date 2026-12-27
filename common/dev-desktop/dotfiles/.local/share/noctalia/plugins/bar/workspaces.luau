--!nonstrict
-- This output's workspaces: click to focus, drag to reorder. Names and order are kept by the
-- umbriel-workspaces script.
local theme = require("./lib/theme.luau")

local TOOL = noctalia.expandPath("~/.local/bin/umbriel-workspaces")
-- Read once, as it is missing inside callbacks.
local output = barWidget.outputName()

local shown = {}
local tones = {}
-- While the tool moves a workspace, it passes through every position on the way. Those are not shown: the
-- latest list is kept here until the tool is done.
local placing = false
local latest = nil

local function focus(workspace)
  noctalia.umbriel.action({
    action = "workspace-switch",
    workspace = workspace.index,
    output = workspace.output,
  })
end

local function toneOf(workspace)
  return if workspace.named then tones[workspace.name] else theme.tones.neutral
end

local function colorOf(workspace): string
  local tone = toneOf(workspace)
  return if workspace.active then tone.filled else tone.base
end

local function cell(slot: number, workspace)
  local position = tostring(workspace.index)
  local name = if workspace.named then workspace.name else position
  local labels = { theme.label(name, if workspace.focused then theme.fg else "#ffffffd0") }
  local width = theme.textWidth(name) + 2 * theme.bodyPadding
  -- The position, as a subscript, unless the name already says it.
  if name ~= position then
    table.insert(labels, theme.label(position, theme.dimmed, 4))
    width += theme.textWidth(position) + 2
  end

  local source = ui.dragSource({
    key = "workspace-" .. workspace.id,
    dragType = "workspace",
    payload = workspace.id,
    grabCursor = false,
    width = width,
    height = theme.height,
    onClick = function() focus(workspace) end,
  }, {
    ui.row({ width = width, height = theme.height, gap = 2, align = "center", justify = "center" }, labels),
  })
  -- Dropping a workspace on another takes its position. The drop zone has the background, as Noctalia
  -- outlines it from behind its contents. It cannot go on top, where it would take the clicks.
  return ui.dropZone({
    key = "drop-" .. workspace.id,
    accepts = { "workspace" },
    value = tostring(slot),
    onDrop = "onDrop",
    direction = "row",
    width = width,
    height = theme.height,
    fill = colorOf(workspace),
    radius = 0,
    gap = 0,
    hitSlop = math.ceil(theme.slope / 2),
  }, { source })
end

-- What is drawn between two workspaces, or at either end of the list. The slope belongs mostly to the right
-- one in its top half, and to the left one in its bottom half, so those are what a click there focuses.
local function join(left, right)
  if left == nil then
    -- The bar starts upright, so this makes up for the padding of a slope.
    return ui.box({ width = theme.padding - theme.bodyPadding, height = theme.height, fill = colorOf(right) })
  end
  local line = if right and not left.named and not right.named then theme.tones.neutral.line else nil
  local slope = theme.join(
    theme.plain(colorOf(left)),
    theme.plain(if right then colorOf(right) else theme.clear),
    line
  )
  -- Workspaces lean the other way from the status pills, so the steps go from the bottom.
  local strips = {}
  for step = #slope, 1, -1 do
    table.insert(strips, slope[step])
  end
  local function half(first: number, last: number, workspace)
    return ui.column({
      width = theme.joinWidth(line),
      height = theme.height / 2,
      gap = 0,
      onClick = if workspace then function() focus(workspace) end else nil,
    }, table.move(strips, first, last, 1, {}))
  end
  local middle = #strips / 2
  return ui.column({ width = theme.joinWidth(line), height = theme.height, gap = 0 }, {
    half(1, middle, right),
    half(middle + 1, #strips, left),
  })
end

local function render()
  if #shown == 0 then
    return
  end
  local cells = { join(nil, shown[1]) }
  for slot, workspace in shown do
    table.insert(cells, cell(slot, workspace))
    table.insert(cells, join(workspace, shown[slot + 1]))
  end
  barWidget.render(ui.row({ height = theme.height, gap = 0, align = "center" }, cells))
end

function onDrop(id: string, slot: string)
  local target = tonumber(slot) or 1
  for from, workspace in shown do
    if workspace.id == id then
      if from == target then
        return
      end
      table.insert(shown, target, table.remove(shown, from))
      render()
      placing = true
      noctalia.runAsync({ TOOL, "place", id, tostring(target) }, function()
        placing = false
        if latest ~= nil then
          shown, latest = latest, nil
          render()
        end
      end)
      return
    end
  end
end

noctalia.compositor.subscribe({ events = { "workspaces" } }, function(event, data)
  if event ~= "workspaces" then
    return
  end
  local workspaces, names = {}, {}
  for _, workspace in data do
    if workspace.named then
      table.insert(names, workspace.name)
    end
    if output == nil or workspace.output == output then
      table.insert(workspaces, workspace)
    end
  end
  table.sort(workspaces, function(a, b) return a.index < b.index end)
  tones = theme.nameTones(names)
  if placing then
    latest = workspaces
    return
  end
  shown = workspaces
  render()
end)
