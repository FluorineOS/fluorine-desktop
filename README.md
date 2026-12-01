# FluorineOS Desktop

`Debian 13 Trixie | Hyprland 0.55+ | x86_64`

> Looking for the FluorineOS ISO? Official images are published in the
> [FluorineOS/fluorine repository](https://github.com/FluorineOS/fluorine/releases/latest).

`fluorine-desktop` installs the Hyprland session, AMOLED desktop themes, and `flr-*`
command-line utilities.

## Package Contents

| Path | Description |
| --- | --- |
| `/etc/skel/.config/hypr/hyprland.lua` | Native Hyprland Lua configuration |
| `/etc/skel/.config/hypr/hypridle.conf` | Idle dim, lock, and suspend policy |
| `/etc/skel/.config/hypr/hyprlock.conf` | Lock screen configuration |
| `/etc/skel/.config/waybar/config.jsonc` | Waybar layout |
| `/etc/skel/.config/waybar/style.css` | Waybar stylesheet |
| `/etc/skel/.config/kitty/kitty.conf` | Kitty terminal theme |
| `/etc/skel/.config/fuzzel/fuzzel.ini` | Fuzzel launcher theme |
| `/etc/skel/.config/swaync/style.css` | Notification center theme |
| `/usr/bin/flr-*` | Desktop utilities for screenshots, diagnostics, settings, updates, snapshots, and system actions |
| `/usr/share/applications/flr-*.desktop` | Desktop entries for application utilities |
| `/etc/xdg/mimeapps.list` | Default application handlers |

## Install

Add the signing key and APT repository, enable `trixie-backports`, and install the
package:

```sh
sudo apt-get install fluorine-keyring
echo 'deb http://deb.debian.org/debian trixie-backports main' \
  | sudo tee /etc/apt/sources.list.d/trixie-backports.list

sudo tee /etc/apt/preferences.d/fluorineos-backports.pref >/dev/null <<'EOF'
Package: hyprland* hypridle* hyprlock* libaquamarine* libhypr* xdg-desktop-portal-hyprland wayland-protocols libxkbcommon* libxkbregistry0
Pin: release n=trixie-backports
Pin-Priority: 900
EOF

sudo apt-get update
sudo apt-get install fluorine-desktop
```

## Build

Requires `dpkg-dev` and `debhelper` on Debian 13 `amd64`.

```sh
git clone https://github.com/FluorineOS/fluorine-desktop.git
cd fluorine-desktop
dpkg-buildpackage -us -uc -b
dpkg-deb -c ../fluorine-desktop_0.17.0_all.deb
```

## License

Released under the MIT License. See [LICENSE](LICENSE) for the full text.

Source: [FluorineOS/fluorine-desktop](https://github.com/FluorineOS/fluorine-desktop)
