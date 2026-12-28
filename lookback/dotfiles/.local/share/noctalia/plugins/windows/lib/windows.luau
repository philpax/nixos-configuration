--!nonstrict
-- What the service and the layers share. The selection is in noctalia.state as "selected", a list of up to two
-- window ids, in the order they were tapped.
local windows = {}

-- Runs the actions in order. Noctalia sends requests in parallel, so each waits for the one before it.
function windows.run(actions, done: (() -> ())?)
  local function step(index: number)
    if actions[index] == nil then
      if done then done() end
      return
    end
    noctalia.umbriel.action(actions[index], function() step(index + 1) end)
  end
  step(1)
end

function windows.selected(): { string }
  return noctalia.state.get("selected") or {}
end

-- A tap selects a window, or takes it out of the selection. A third window replaces the second.
function windows.tap(id: string)
  local selected = table.clone(windows.selected())
  local index = table.find(selected, id)
  if index then
    table.remove(selected, index)
  else
    selected[math.min(#selected + 1, 2)] = id
  end
  noctalia.state.set("selected", selected)
end

function windows.find(list, id: string)
  for _, window in list do
    if window.id == id then
      return window
    end
  end
  return nil
end

-- The tiled windows of a workspace, column by column. Floating windows have no column.
function windows.tiled(list, workspace: string)
  local tiled = {}
  for _, window in list do
    if window.workspace == workspace and window.column >= 0 then
      table.insert(tiled, window)
    end
  end
  table.sort(tiled, function(a, b)
    return if a.column == b.column then a.row < b.row else a.column < b.column
  end)
  return tiled
end

-- Umbriel also calls a window visible when it is scrolled off the screen.
function windows.onScreen(window): boolean
  local output = nil
  for _, candidate in noctalia.outputs() do
    if candidate.name == window.output then
      output = candidate
    end
  end
  return window.visible and window.x + window.w > 0 and (output == nil or window.x < output.width)
end

-- Calls back with the windows of the active workspace whenever they change.
function windows.watch(callback: (any, string) -> ())
  local all, active = {}, nil
  noctalia.compositor.subscribe({ events = { "windows", "workspaces" } }, function(event, data)
    if event == "windows" then
      all = data
    elseif event == "workspaces" then
      active = nil
      for _, workspace in data do
        if workspace.active and (workspace.focused or active == nil) then
          active = workspace.id
        end
      end
    else
      return
    end
    if active == nil then
      return
    end
    local shown = {}
    for _, window in all do
      if window.workspace == active and not window.minimized and window.scratchpad == "" then
        table.insert(shown, window)
      end
    end
    callback(shown, active)
  end)
end

return windows
