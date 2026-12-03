# Friday Drop

Mac app that downloads the music videos of each week's releases at a set time.

- Paste a list (`Artist - Song`, one per line). For albums add `Focus: Song` or `Foco: Song`.
- Pick a time and click **Schedule**. Friday Drop lives in the menu bar and downloads on its own.
- Songs can be added, edited (double-click, or the ••• menu) or removed at any time, even after a release day has run. New or changed songs are downloaded; the rest keep what was already downloaded. **Edit List** lets you change the whole list as text.

## Install

Open `Friday Drop.dmg` and drag the app to Applications.
The first time, macOS may block it: System Settings → Privacy & Security → **Open Anyway**.

## Build

GitHub Actions builds the app and the installer on every push (see the **Actions** tab → latest run → *FridayDrop-dmg*).

To build on your own Mac (needs Xcode Command Line Tools: `xcode-select --install`):

```
./scripts/build.sh
```

The installer appears in `build/Friday Drop.dmg`.
