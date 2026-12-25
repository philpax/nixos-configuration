--!nonstrict
-- Reads a player's metadata over D-Bus, as Noctalia passes on only part of it.
local mpris = {}

-- Calls back with the track, or nil if the player has gone or has none. Everything but the title may
-- be missing. Blackbird adds the colours it draws each part of the track in, and whether the album
-- is starred, which MPRIS has no field for.
function mpris.read(player: string, callback)
  noctalia.runAsync({
    "busctl", "--user", "--json=short", "get-property", player,
    "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Metadata",
  }, function(result)
    local reply = if result.exitCode == 0 then noctalia.json.decode(result.stdout) else nil
    local fields = reply and reply.data or {}
    local function field(name: string)
      local entry = fields[name]
      return entry and entry.data
    end
    local function names(name: string): string?
      local list = field(name)
      local joined = if type(list) == "table" then table.concat(list, ", ") else list
      return if joined ~= "" then joined else nil
    end

    local title = names("xesam:title")
    if title == nil then
      callback(nil)
      return
    end
    local art = field("mpris:artUrl") or ""
    local rating = field("xesam:userRating")
    callback({
      title = title,
      artist = names("xesam:artist"),
      album = names("xesam:album"),
      albumArtist = names("xesam:albumArtist") or names("xesam:artist"),
      art = if art:sub(1, 7) == "file://" then noctalia.string.urlDecode(art:sub(8)) else nil,
      plays = field("xesam:useCount"),
      starred = rating ~= nil and rating >= 1,
      albumStarred = field("blackbird:albumStarred"),
      colors = field("blackbird:colors") or {},
    })
  end)
end

return mpris
