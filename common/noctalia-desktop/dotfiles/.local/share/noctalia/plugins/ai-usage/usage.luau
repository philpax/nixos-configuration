--!nonstrict
-- Polls a shell script that prints "<percent>|<reset>|<status>" and renders
-- the meter with the quickshell bar's text format ("cc 5h 100% (Wed 00:00)").
-- Empty script output hides the widget: that is the scripts' "not configured"
-- signal. State is carried by the text, as the old pills did (fixed color).

local script = noctalia.getConfig("script")
local field = noctalia.getConfig("field") or ""
local prefix = noctalia.getConfig("prefix") or ""
local interval = (tonumber(noctalia.getConfig("interval_s")) or 300) * 1000

local function parse(stdout)
  local pct, when, status = stdout:match("^%s*([^|]*)|([^|]*)|(%S+)%s*$")
  if not pct then return nil end
  return pct, when, status
end

-- Mirrors the quickshell pills' wording for failure and stale readings.
local function body(pct, when, status)
  local stale = ({ ["auth"] = "stale: auth", ["rate-limit"] = "stale: limited" })[status] or "stale"
  if pct ~= "" then
    if status == "ok" then
      if when ~= "" then return pct .. "% (" .. when .. ")" end
      return pct .. "%"
    end
    return pct .. "% (" .. stale .. ")"
  end
  if status == "auth" then return "sign in" end
  if status == "rate-limit" then return "rate limited" end
  return "unavailable"
end

local function render()
  local cmd = script
  if field ~= "" then cmd = cmd .. " " .. field end
  -- The string form of runAsync goes through sh -c, so ~ in the configured
  -- path expands. The scripts self-cache for 300s; failures keep the last
  -- render rather than flashing an error state.
  noctalia.runAsync(cmd, function(res)
    if not res or res.exitCode ~= 0 then return end
    local pct, when, status = parse(res.stdout or "")
    if not pct then
      barWidget.setVisible(false)
      return
    end
    barWidget.setVisible(true)
    barWidget.setText(prefix .. " " .. body(pct, when, status))
    if status == "ok" and when ~= "" then
      barWidget.setTooltip("resets " .. when)
    else
      barWidget.setTooltip("usage: " .. status)
    end
  end, 8000)
end

function update()
  noctalia.setUpdateInterval(interval)
  render()
end

function onConfigChanged()
  script = noctalia.getConfig("script")
  field = noctalia.getConfig("field") or ""
  prefix = noctalia.getConfig("prefix") or ""
  interval = (tonumber(noctalia.getConfig("interval_s")) or 300) * 1000
  noctalia.setUpdateInterval(interval)
  render()
end

noctalia.setUpdateInterval(interval)
render()