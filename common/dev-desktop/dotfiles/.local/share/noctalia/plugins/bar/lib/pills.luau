--!nonstrict
-- The status pills. Each has:
--   hue            its slice of the colour wheel, in bar order
--   sample         the widest text to expect
--   interval       milliseconds between polls
--   poll(show)     read the value and call show(state), or show(nil) to hide the pill
--   start, click, step   optional: set up, handle a click, handle a scroll
local theme = require("./theme.luau")

local SCRIPTS = noctalia.expandPath("~/.config/noctalia/scripts")

local function run(command, callback: (string) -> ())
  noctalia.runAsync(command, function(result)
    callback(if result.exitCode == 0 then noctalia.string.trim(result.stdout) else "")
  end)
end

-- Step in fives, first snapping to the grid: 63% goes to 65% or 60%.
local function stepped(value: number, steps: number): number
  local from = if steps > 0 then math.floor(value / 5) * 5 else math.ceil(value / 5) * 5
  return math.clamp(from + steps * 5, 0, 100)
end

local pills = {}

-- Idle inhibitor -----------------------------------------------------------------------------

-- Caffeine stops Noctalia's own idle timers. The logind lock also covers the lid and manual sleep,
-- and outlives a reload as an untracked process, so start from a clean slate.
local INHIBIT = "noctalia bar idle inhibitor"
local RELEASE = `pkill -f -- '^[^ ]*systemd-inhibit .*--why={INHIBIT}'`
local inhibited = false

local function showIdle(show)
  show({
    text = if inhibited then "idl on" else "idl",
    color = if inhibited then theme.idleActive else nil,
    tooltip = if inhibited then "Staying awake" else "Idle lock and suspend are on",
  })
end

pills.idle = {
  hue = 0,
  interval = 3600000,
  start = function()
    noctalia.runAsync(`{RELEASE}; noctalia msg caffeine-disable`)
  end,
  poll = showIdle,
  click = function(show)
    inhibited = not inhibited
    if inhibited then
      noctalia.runAsync({ "noctalia", "msg", "caffeine-enable" })
      noctalia.runAsync({
        "systemd-inhibit", "--what=idle:sleep:handle-lid-switch", `--why={INHIBIT}`, "sleep", "infinity",
      })
    else
      noctalia.runAsync(`{RELEASE}; noctalia msg caffeine-disable`)
    end
    showIdle(show)
  end,
}

-- Tailscale ----------------------------------------------------------------------------------

pills.tailscale = {
  hue = 1,
  interval = 5000,
  poll = function(show)
    run({ "fish", SCRIPTS .. "/tailscale-exit.fish" }, function(output)
      local status = noctalia.json.decode(output)
      if status == nil then
        show({ text = "ts" })
        return
      end
      show({
        text = status.text,
        color = if status.class == "on" then theme.good else nil,
        tooltip = status.tooltip,
      })
    end)
  end,
  click = function(show)
    run({ "fish", SCRIPTS .. "/tailscale-exit.fish", "toggle" }, function()
      pills.tailscale.poll(show)
    end)
  end,
}

-- Volume -------------------------------------------------------------------------------------

local volume = 0

pills.volume = {
  hue = 2,
  sample = "vol 100%",
  interval = 10000,
  start = function(show)
    -- PipeWire reports every change, so a poll follows each one rather than running constantly.
    -- One change prints several lines, which the shell loop collapses.
    noctalia.runStream(
      [[stdbuf -oL pw-mon -N | grep --line-buffered -E 'Props:mute|default.audio.sink' |
        while read -r _; do while read -r -t 0.1 _; do :; done; echo; done]],
      function() pills.volume.poll(show) end
    )
  end,
  poll = function(show)
    run({ "wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@" }, function(output)
      local level = tonumber(output:match("Volume: ([%d.]+)"))
      if level == nil then
        show({ text = "vol ?" })
        return
      end
      volume = math.floor(level * 100 + 0.5)
      if output:find("MUTED", 1, true) then
        show({ text = "vol mute", color = theme.muted })
      else
        show({ text = `vol {volume}%` })
      end
    end)
  end,
  click = function()
    noctalia.runAsync({ "pavucontrol" })
  end,
  step = function(steps, show)
    volume = stepped(volume, steps)
    show({ text = `vol {volume}%` })
    noctalia.runAsync({ "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", `{volume}%` })
  end,
}

-- Network ------------------------------------------------------------------------------------

-- "<state> <address or -> <received bytes/s> <sent bytes/s>". The address and counters follow the
-- physical link, so tailscale0 and the docker bridge do not stand in for it.
local NETWORK = [[
s=$(nmcli -t -f STATE general 2>/dev/null | head -1)
[ -n "$s" ] || s=$(ip route get 1.1.1.1 >/dev/null 2>&1 && echo connected || echo disconnected)
d=$(ip -4 route show default | awk '$5 ~ /^(en|eth|wl)/ {print $5; exit}')
a=$(ip -4 -o addr show dev "$d" scope global 2>/dev/null | awk '{split($4,x,"/"); print x[1]; exit}')
r() { awk '{gsub(/:/," ")} $1 ~ /^(en|eth|wl)/ {rx+=$2; tx+=$10} END {print rx+0, tx+0}' /proc/net/dev; }
set -- $(r); p=$1 q=$2; sleep 1; set -- $(r)
echo "$s ${a:--} $(($1-p)) $(($2-q))"
]]

-- One decimal below 10, so a rate stays four characters at every scale.
local function rate(bytes: number): string
  local units = { "B", "K", "M", "G" }
  local unit = 1
  while bytes >= 1000 and unit < #units do
    bytes /= 1000
    unit += 1
  end
  return string.format(if unit > 1 and bytes < 10 then "%.1f" else "%.0f", bytes) .. units[unit]
end

pills.network = {
  hue = 3,
  sample = "net 255.255.255.255 ↓999K ↑999K",
  interval = 5000,
  poll = function(show)
    run(NETWORK, function(output)
      -- NetworkManager's states can contain spaces, as in "connected (local only)".
      local state, address, received, sent = output:match("^(.-) (%S+) (%d+) (%d+)$")
      if state == "disconnected" then
        show({ text = "net ✗", color = theme.critical })
      elseif state == "connecting" then
        show({ text = "net…" })
      elseif state == nil then
        show({ text = "net" })
      else
        local prefix = if address == "-" then "" else address .. " "
        show({ text = `net {prefix}↓{rate(tonumber(received))} ↑{rate(tonumber(sent))}` })
      end
    end)
  end,
}

-- Power profile ------------------------------------------------------------------------------

local PROFILES = {
  performance = theme.critical,
  balanced = theme.hue(222),
  ["power-saver"] = theme.good,
}

-- Noctalia runs power-profiles-daemon on every machine. Without firmware power modes behind it, the
-- profiles only adjust the CPU's own preference, which is not worth a pill.
local FIRMWARE_MODES = "/sys/firmware/acpi/platform_profile"

pills.power = {
  hue = 0,
  interval = 10000,
  poll = function(show)
    if not noctalia.fileExists(FIRMWARE_MODES) then
      show(nil)
      return
    end
    run({ "powerprofilesctl", "get" }, function(profile)
      show(if profile ~= "" then {
        text = "pwr",
        color = PROFILES[profile] or "#00000000",
        tooltip = profile,
      } else nil)
    end)
  end,
}

-- AI usage -----------------------------------------------------------------------------------

-- The scripts print "<percent>|<reset time>|<status>", or nothing for an unused provider.
local function usage(hue: number, prefix: string, command: { string })
  return {
    hue = hue,
    sample = prefix .. " 100% (Wed 00:00)",
    interval = 300000,
    poll = function(show)
      run(command, function(output)
        local percent, reset, status = output:match("^([^|]*)|([^|]*)|(%S+)$")
        if percent == nil then
          show(nil)
          return
        end
        local body
        if percent == "" then
          body = ({ auth = "sign in", ["rate-limit"] = "rate limited" })[status] or "unavailable"
        elseif status ~= "ok" then
          local stale = ({ auth = "stale: auth", ["rate-limit"] = "stale: limited" })[status] or "stale"
          body = `{percent}% ({stale})`
        else
          body = percent .. "%" .. (if reset ~= "" then ` ({reset})` else "")
        end
        show({ text = `{prefix} {body}` })
      end)
    end,
  }
end

pills["claude-session"] = usage(4, "cc 5h", { SCRIPTS .. "/cc-usage.sh", "five_hour" })
pills["claude-weekly"] = usage(5, "cc wk", { SCRIPTS .. "/cc-usage.sh", "seven_day" })
pills.openai = usage(6, "oai wk", { SCRIPTS .. "/openai-usage.sh" })

-- System metrics -----------------------------------------------------------------------------

local function percentage(hue: number, name: string, interval: number, read: () -> number?)
  return {
    hue = hue,
    sample = name .. " 100%",
    interval = interval,
    poll = function(show)
      local value = read()
      show({ text = name .. " " .. (if value then tostring(math.floor(value)) else "?") .. "%" })
    end,
  }
end

pills.cpu = percentage(7, "cpu", 2000, function()
  local stats = noctalia.systemStats()
  return stats and stats.cpu.usagePercent
end)

pills.memory = percentage(8, "mem", 5000, function()
  local stats = noctalia.systemStats()
  return stats and stats.ram.usagePercent
end)

pills.disk = {
  hue = 9,
  sample = "disk 100%",
  interval = 30000,
  poll = function(show)
    -- Of the whole disk; df's own percentage leaves out the space reserved for root.
    run("df --output=used,size / | awk 'NR == 2 {print int($1 * 100 / $2)}'", function(output)
      show({ text = `disk {if output ~= "" then output else "?"}%` })
    end)
  end,
}

-- nvidia-smi ships with the driver, so it can outlast a GPU that has been taken off the bus. It then
-- fails, or prints something other than numbers.
local function nvidia(hue: number, name: string, query: string, percent: (string) -> number?)
  return {
    hue = hue,
    sample = name .. " 100%",
    interval = 5000,
    poll = function(show)
      run({ "nvidia-smi", "--query-gpu=" .. query, "--format=csv,noheader,nounits" }, function(output)
        local value = percent(output)
        show(if value then { text = `{name} {value}%` } else nil)
      end)
    end,
  }
end

pills.gpu = nvidia(10, "gpu", "utilization.gpu", function(output)
  return tonumber(output:match("^%d+"))
end)

pills.vram = nvidia(11, "vram", "memory.used,memory.total", function(output)
  local used, total = output:match("^(%d+), (%d+)")
  return if used and tonumber(total) > 0 then math.floor(used * 100 / total) else nil
end)

-- Brightness ---------------------------------------------------------------------------------

local BACKLIGHT = noctalia.expandPath("~/.local/bin/panel-backlight")
local brightness = nil

pills.brightness = {
  hue = 13,
  sample = "bri 100%",
  interval = 5000,
  poll = function(show)
    run({ BACKLIGHT, "-m" }, function(output)
      brightness = tonumber(output:match("(%d+)%%"))
      show(if brightness then { text = `bri {brightness}%` } else nil)
    end)
  end,
  step = function(steps, show)
    if brightness == nil then
      return
    end
    brightness = stepped(brightness, steps)
    show({ text = `bri {brightness}%` })
    noctalia.runAsync({ BACKLIGHT, "set", `{brightness}%` })
  end,
}

-- Battery ------------------------------------------------------------------------------------

local UNITS = { hours = 60, minutes = 1, seconds = 1 / 60, days = 1440 }

-- UPower prints "time to empty: 3.2 hours", and omits it until it has an estimate.
local function remaining(output: string, field: string): string
  local amount, unit = output:match(field .. ":%s+([%d.,]+) (%a+)")
  if amount == nil then
    return ""
  end
  if unit:sub(-1) ~= "s" then
    unit ..= "s"
  end
  local minutes = math.floor((tonumber((amount:gsub(",", "."))) or 0) * (UNITS[unit] or 0))
  return if minutes > 0 then string.format(" (%d:%02d)", minutes // 60, minutes % 60) else ""
end

pills.battery = {
  hue = 14,
  sample = "chg 100% (12:34)",
  interval = 10000,
  poll = function(show)
    run({ "upower", "-i", "/org/freedesktop/UPower/devices/DisplayDevice" }, function(output)
      local percent = tonumber(output:match("percentage:%s+(%d+)"))
      local state = output:match("state:%s+(%S+)")
      -- A desktop has no battery here, or a UPS, which has its own heading.
      if percent == nil or not output:find("\n  battery\n", 1, true) then
        show(nil)
      elseif state == "charging" then
        show({ text = `chg {percent}%{remaining(output, "time to full")}`, color = theme.good })
      elseif state == "fully-charged" then
        show({ text = `plg {percent}%`, color = theme.good })
      else
        show({
          text = `bat {percent}%{remaining(output, "time to empty")}`,
          color = if percent < 15 then theme.critical else nil,
        })
      end
    end)
  end,
}

-- Clock --------------------------------------------------------------------------------------

pills.clock = {
  hue = 16,
  sample = "Wed 2026-12-30 00:00:00",
  interval = 1000,
  poll = function(show)
    show({ text = os.date("%a %Y-%m-%d %H:%M:%S") })
  end,
  click = function()
    noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "control-center", "calendar" })
  end,
}

return pills
