--!nonstrict
-- rotate-screen is in lookback/programs/rotate-screen.nix.
shortcut.setLabel("Rotate")
shortcut.setIcon("device-mobile-rotated", "device-mobile")

function update()
  noctalia.runAsync({ "rotate-screen", "status" }, function(result)
    shortcut.setActive(string.find(result.stdout, "normal") == nil)
  end)
end

function onClick()
  noctalia.togglePanel("philpax/rotation:picker")
end

noctalia.setUpdateInterval(5000)
update()
