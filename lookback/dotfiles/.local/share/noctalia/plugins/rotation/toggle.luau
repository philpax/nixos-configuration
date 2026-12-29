--!nonstrict
-- rotate-screen is in lookback/programs/rotate-screen.nix.
shortcut.setLabel("Landscape")
shortcut.setIcon("device-mobile-rotated", "device-mobile")

local function refresh()
  noctalia.runAsync({ "rotate-screen", "status" }, function(result)
    shortcut.setActive(string.find(result.stdout, "landscape") ~= nil)
  end)
end

function update()
  refresh()
end

function onClick()
  noctalia.runAsync({ "rotate-screen" }, refresh)
end

noctalia.setUpdateInterval(5000)
refresh()
