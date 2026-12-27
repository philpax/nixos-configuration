--!nonstrict
-- Shows the track layer when the active player moves on to another track.

local mpris = require("./lib/mpris.luau")

local SHOWN_FOR = 3000 -- milliseconds

local current = {} -- the last track seen from each player
local candidate = nil
local shown = nil -- the track in the layer
local leaveAt = nil -- when the layer starts to close
local hideAt = nil -- when it has

local function identify(player): string
  return table.concat({ player.title, player.album, table.unpack(player.artists or {}) }, "\n")
end

local function show(track)
  shown = track
  noctalia.state.set("track", track)
  noctalia.state.set("leaving", false)
  noctalia.layer.show("track")
  leaveAt = noctalia.nowMs() + SHOWN_FOR
  hideAt = nil
end

function update()
  local now = noctalia.nowMs()
  if leaveAt ~= nil and now >= leaveAt then
    leaveAt = nil
    hideAt = now + 300 -- a little longer than it takes to close
    noctalia.state.set("leaving", true)
  elseif hideAt ~= nil and now >= hideAt then
    hideAt = nil
    noctalia.layer.hide("track")
  end

  local player = noctalia.mediaPlayer()
  if player == nil or player.title == "" then
    return
  end
  local track = identify(player)
  if current[player.busName] == nil then
    -- Already playing when the shell or the player started.
    current[player.busName] = track
  elseif current[player.busName] == track then
    candidate = nil
    if leaveAt ~= nil and shown.art == nil then
      -- A player may only have the cover some time after the track starts.
      mpris.read(player.busName, function(found)
        if found and found.title == shown.title and found.art then
          shown = found
          noctalia.state.set("track", found)
        end
      end)
    end
  elseif player.status ~= "Playing" then
    candidate = nil
  elseif candidate ~= track then
    -- Players publish passing states while they load, so wait for the next look to agree.
    candidate = track
  else
    current[player.busName] = track
    candidate = nil
    mpris.read(player.busName, function(found)
      if found then
        show(found)
      end
    end)
  end
end

noctalia.setUpdateInterval(400)
