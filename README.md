# Bazuca Owl

Keeps your Mac awake from the menu bar — a lightweight alternative to Caffeine/Amphetamine.

## Features

- Click the owl in the menu bar to keep the Mac awake (open eyes) or let it sleep again (closed eyes).
- Right-click for options: how long to stay active, and whether to turn off when the screen is locked.
- Optional "Keep apps active": while awake, chat apps don't show you as "Away" and the screen saver doesn't start.
- Opening Bazuca Owl again (Finder, Spotlight) toggles it, like a click on the owl.
- Settings in `~/.config/owl/config`; log in `~/Library/Logs/owl.log`.

## Requirements

macOS 12 or later, Apple silicon or Intel (one universal app).

## Install

1. Download `Bazuca-Owl.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Bazuca Owl.app** to **Applications** and open it.
3. macOS will say it can't verify the developer: Bazuca Soft apps are free and not notarized by Apple. Open
**System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to "Bazuca Owl" (only the first time).
4. Only for "Keep apps active": allow it in **System Settings › Privacy & Security › Accessibility**.

To start it automatically at login, run once in Terminal:

```sh
"/Applications/Bazuca Owl.app/Contents/MacOS/Bazuca Owl" install
```

(`uninstall` removes it again.)

Because the app isn't signed with a paid Apple certificate, macOS asks for the permissions again after each update.

## Build from source

Requires Xcode (the command line tools alone lack `actool`, used for the icon).

```sh
make            # builds and installs /Applications/Bazuca Owl.app
```

Optional `local.mk` (ignored by git) for your own settings, for example `SIGN = Apple Development` to sign with
your certificate so the permissions survive rebuilds.

## License

MIT — see [LICENSE](LICENSE). © 2026 Francisco Pedroso (Bazuca Soft).
