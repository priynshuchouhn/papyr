# dmgbuild settings for the Papyr installer window.
#
#   dmgbuild -s tool/ci/dmg_settings.py -D app=<Papyr.app> -D background=<background.tiff> "Papyr" <out.dmg>
#
# dmgbuild writes the window layout (.DS_Store) itself, so no Finder or
# AppleScript is needed: it works on CI machines with no one logged in.
# Icon positions must match APP_AT/APPS_AT in tool/generate_dmg_background.py.
# This file is executed by dmgbuild, which provides `defines`.
import os.path

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
compression_level = 9

files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")  # the mounted disk's icon

background = defines["background"]  # noqa: F821
window_rect = ((200, 140), (660, 448))  # 420 of background + the title bar
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {
    app_name: (170, 190),
    "Applications": (490, 190),
}
hide_extension = [app_name]
