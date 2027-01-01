--!nonstrict
-- Umbriel can only swap or stack neighbours, so bringing two windows together takes several actions. Each step
-- looks at where the windows are now and picks the next action, until there is none left to do.
local windows = require("./lib/windows.luau")

local IDLE = 3600000
local STEP = 100 -- milliseconds for Umbriel to report the result of an action
local MAX_STEPS = 60
local LAUNCH_TIMEOUT = 60000

local function focus(id: string)
  return { action = "window-focus", window = id }
end

local function columnSize(list, window): number
  local size = 0
  for _, other in list do
    if other.workspace == window.workspace and other.column == window.column then
      size += 1
    end
  end
  return size
end

-- Each goal is a function from the current windows to the next actions, or nil when it is reached.
local goals = {}

function goals.swap(list, first: string, second: string)
  local function place(tiled, id: string): number?
    for index, window in tiled do
      if window.id == id then
        return index
      end
    end
    return nil
  end
  local window = windows.find(list, first)
  local start = windows.tiled(list, if window then window.workspace else "")
  local firstTarget, secondTarget = place(start, second), place(start, first)
  if firstTarget == nil or secondTarget == nil then
    return nil
  end
  -- The one in front goes first. That shifts those between them, and the other one shifts them back.
  if firstTarget < secondTarget then
    first, second = second, first
    firstTarget, secondTarget = secondTarget, firstTarget
  end
  return function(now)
    local tiled = windows.tiled(now, window.workspace)
    for _, move in { { first, firstTarget }, { second, secondTarget } } do
      local at = place(tiled, move[1])
      if at == nil then
        return nil
      elseif at ~= move[2] then
        return { focus(move[1]), { action = if at < move[2] then "window-swap-next" else "window-swap-previous" } }
      end
    end
    return nil
  end
end

-- Puts the second window in a column of its own, to the right of the first one's.
local function towards(now, first, second)
  if columnSize(now, second) > 1 then
    return { focus(second.id), { action = "window-consume-or-expel-right" } }
  elseif second.column < first.column then
    return { focus(second.id), { action = "column-move-right" } }
  elseif second.column > first.column + 1 then
    return { focus(second.id), { action = "column-move-left" } }
  end
  return nil
end

function goals.stack(_, firstId: string, secondId: string)
  return function(now)
    local first, second = windows.find(now, firstId), windows.find(now, secondId)
    if first == nil or second == nil or first.column < 0 or second.column < 0 then
      return nil
    elseif first.column ~= second.column then
      return towards(now, first, second) or { focus(secondId), { action = "window-consume-left" } }
    elseif second.row > first.row + 1 then
      return { focus(secondId), { action = "window-move-up" } }
    elseif second.row < first.row then
      return { focus(secondId), { action = "window-move-down" } }
    end
    return nil
  end
end

function goals.beside(_, firstId: string, secondId: string)
  local sized = false
  return function(now)
    local first, second = windows.find(now, firstId), windows.find(now, secondId)
    if first == nil or second == nil or first.column < 0 or second.column < 0 then
      return nil
    end
    local actions = towards(now, first, second)
    if actions == nil and not sized then
      sized = true
      return {
        focus(firstId), { action = "window-set-primary-extent", fraction = 0.5 },
        focus(secondId), { action = "window-set-primary-extent", fraction = 0.5 },
      }
    end
    return actions
  end
end

-- Waits for the window that the launcher opens, and then goes on to `how` with it.
local function splitWithNew(list, id: string, how: string)
  local known = {}
  for _, window in list do
    known[window.id] = true
  end
  local origin = windows.find(list, id)
  local rest = nil
  return function(now)
    if rest == nil then
      for _, window in now do
        if not known[window.id] and origin and window.workspace == origin.workspace and window.column >= 0 then
          rest = goals[how](now, id, window.id)
          break
        end
      end
    end
    if rest == nil then
      return "wait"
    end
    return rest(now)
  end
end

local subscription = nil
local current = nil -- the windows as Umbriel last reported them
local request = nil -- until the first report
local goal, steps, readyAt, giveUpAt = nil, 0, nil, 0

local function stop()
  goal, request, current, readyAt = nil, nil, nil, nil
  if subscription then
    noctalia.compositor.unsubscribe(subscription)
    subscription = nil
  end
  noctalia.setUpdateInterval(IDLE)
end

function update()
  if goal == nil or readyAt == nil or noctalia.nowMs() < readyAt then
    return
  end
  local actions = goal(current)
  if actions == "wait" then
    if noctalia.nowMs() > giveUpAt then
      stop()
    end
    return
  end
  steps += 1
  if actions == nil or steps > MAX_STEPS then
    stop()
    return
  end
  readyAt = nil
  windows.run(actions, function()
    readyAt = noctalia.nowMs() + STEP
  end)
end

-- request: { how = "swap" | "stack" | "beside", first = id, second = id, or nil for a new window }
noctalia.state.watch("request", function(value)
  if value == nil then
    return
  end
  stop()
  request, steps, giveUpAt = value, 0, noctalia.nowMs() + LAUNCH_TIMEOUT
  subscription = noctalia.compositor.subscribe({ events = { "windows" } }, function(event, data)
    if event ~= "windows" then
      return
    end
    current = data
    if request then
      local how, first, second = request.how, request.first, request.second
      request = nil
      goal = if second then goals[how](data, first, second) else splitWithNew(data, first, how)
      readyAt = noctalia.nowMs()
    end
  end)
  noctalia.setUpdateInterval(STEP)
end)

local function show(visible: boolean)
  noctalia.state.set("selected", {})
  noctalia.state.set("visible", visible)
  for _, layer in { "outlines", "toolbar" } do
    if visible then noctalia.layer.show(layer) else noctalia.layer.hide(layer) end
  end
end

-- `noctalia msg plugin philpax/windows:service all toggle`
function onIpc(event: string)
  if event == "toggle" then
    show(not noctalia.state.get("visible"))
  elseif event == "hide" then
    show(false)
  end
end

noctalia.state.watch("hide", function() show(false) end)
noctalia.setUpdateInterval(IDLE)
