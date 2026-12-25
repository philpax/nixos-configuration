--!nonstrict
-- This output's workspaces: click to focus, drag to reorder. Names and order are kept by the
-- umbriel-workspaces script.
local theme = require("./lib/theme.luau")

local TOOL = noctalia.expandPath("~/.local/bin/umbriel-workspaces")
local GAP = 12

local shown = {}

local function focus(workspace)
  noctalia.umbriel.action({
    action = "workspace-switch",
    workspace = workspace.index,
    output = workspace.output,
  })
end

local function cell(workspace)
  local position = tostring(workspace.index)
  local name = if workspace.named then workspace.name else position
  local labels = { theme.label(name, if workspace.focused then theme.fg else "#aaaaaa") }
  local width = theme.textWidth(name) + GAP
  -- The position, as a subscript, unless the name already says it.
  if name ~= position then
    table.insert(labels, ui.row({ translateY = 3 }, { theme.label(position, "#ffffff80", 9) }))
    width += theme.textWidth(position) + 2
  end

  return ui.dragSource({
    key = "workspace-" .. workspace.id,
    dragType = "workspace",
    payload = workspace.id,
    liftFromLayout = true,
    grabCursor = false,
    width = width,
    height = theme.height,
    onClick = function() focus(workspace) end,
  }, {
    ui.column({ width = width, height = theme.height }, {
      ui.row({ width = width, height = theme.height, gap = 2, align = "center", justify = "center" }, labels),
      -- Laid out below the row, and drawn over its last pixel.
      ui.box({
        width = width,
        height = 1,
        translateY = -1,
        fill = if workspace.active then theme.fg else "#00000000",
      }),
    }),
  })
end

-- The space between two workspaces, which opens up while one is dragged over it.
local function gap(slot: number, width: number)
  return ui.dropZone({
    key = "gap-" .. slot,
    accepts = { "workspace" },
    value = tostring(slot),
    onDrop = "onDrop",
    direction = "row",
    width = width,
    height = theme.height,
    expandOnDrag = true,
    hitSlop = 40,
  })
end

local function render()
  local cells = { gap(1, 1) }
  for slot, workspace in shown do
    table.insert(cells, cell(workspace))
    table.insert(cells, gap(slot + 1, if slot < #shown then GAP else 1))
  end
  barWidget.render(ui.row({ height = theme.height, align = "center" }, cells))
end

-- `slot` counts the gaps, so a workspace that moves right lands one position before it.
function onDrop(id: string, slot: string)
  local target = tonumber(slot) or 1
  for from, workspace in shown do
    if workspace.id == id then
      if from < target then
        target -= 1
      end
      if from == target then
        return
      end
      table.insert(shown, target, table.remove(shown, from))
      render()
      noctalia.runAsync({ TOOL, "place", id, tostring(target) })
      return
    end
  end
end

noctalia.compositor.subscribe({ events = { "workspaces" } }, function(event, data)
  if event ~= "workspaces" then
    return
  end
  local output = barWidget.outputName()
  shown = {}
  for _, workspace in data do
    if output == nil or workspace.output == output then
      table.insert(shown, workspace)
    end
  end
  table.sort(shown, function(a, b) return a.index < b.index end)
  render()
end)
