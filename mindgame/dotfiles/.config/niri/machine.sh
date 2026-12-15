# Sourced by wayland-autostart.sh.

ultrawide="Microstep MSI MAG342CQR DB6H261C01393"

# Work around a post-update DRM plane bug on the MSI ultrawide: at boot it
# comes up at 144Hz (DSC) with a stale 2560-wide plane source, which makes
# gpu-screen-recorder's region capture squash recordings by 2560/3440 (0.744x) —
# windows end up shrunk and offset within the frame. Forcing a clean modeset
# (bounce 60Hz -> 144Hz) reconfigures the plane to its true 3440 width. The 60Hz
# step is what guarantees a real modeset; a same-mode reapply may be a no-op. If a
# single reapply turns out to suffice, the 60Hz line can be dropped.
connector=$(connector_of "$ultrawide")
if [ -n "$connector" ]; then
    niri msg output "$connector" mode 3440x1440@60.000  >/dev/null 2>&1
    niri msg output "$connector" mode 3440x1440@144.000 >/dev/null 2>&1
fi

set_wallpaper "$ultrawide" ~/wallpapers/21x9/wallhaven-vq72xm.png
set_wallpaper "Dell Inc. DELL U2723QE F31Q0P3" ~/wallpapers/9x16/wallhaven-7j91ee.png

# Sleep is broken on this machine, so suspend_after stays empty.
