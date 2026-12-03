# dmgbuild settings for the Friday Drop installer.
# Used by scripts/build.sh:  dmgbuild -s packaging/dmg-settings.py -D app=... -D background=... "Friday Drop" out.dmg
import os.path

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

background = defines["background"]  # noqa: F821
window_rect = ((200, 140), (655, 423))  # 395 content + title bar
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True

icon_size = 112
text_size = 13
icon_locations = {
    app_name: (161, 204),
    "Applications": (491, 204),
}
