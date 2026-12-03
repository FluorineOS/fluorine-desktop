#!/usr/bin/env python3
"""Static contracts for the FluorineOS desktop design system.

These checks do not need a compositor or a package build. They catch the
configuration drift that produced the visual audit: a bar module with a
different height, a hard-coded font size, a launcher that borrows an unrelated
icon, or a window that opens at one size from the menu and another from its own
desktop entry.

Set FLUORINE_ARTWORK to a fluorine-artwork checkout to also verify that every
icon referenced by the bar exists in the shipped theme. Without it, the icon
checks compare against the names the theme is contracted to provide.

Run from the repository root:

    python3 tests/design-system-test.py
"""

from __future__ import annotations

import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ARTWORK = os.environ.get("FLUORINE_ARTWORK")

APPROVED_COLORS = {
    "#000000",
    "#0a0d10",
    "#1c2229",
    "#b4f03a",
    "#2a3812",
    "#e2e8f0",
    "#8b949e",
    "#3fb950",
    "#d29922",
    "#f85149",
}
APPROVED_APP_FONT_SIZES = {"11px", "12px", "13px", "15px"}

TEXT_SUFFIXES = {
    ".css", ".desktop", ".ini", ".json", ".jsonc", ".lua", ".md",
    ".py", ".sh", ".svg", ".txt", ".xml",
}

failures: list[str] = []
checks = 0


def check(condition: bool, message: str) -> None:
    global checks
    checks += 1
    if not condition:
        failures.append(message)


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def hex_colours(text: str) -> set[str]:
    return {value.lower() for value in re.findall(r"#[0-9A-Fa-f]{6}", text)}


def check_colours(label: str, text: str) -> None:
    stray = sorted(hex_colours(text) - APPROVED_COLORS)
    check(not stray, f"{label}: unapproved colour(s) {stray}")


def check_waybar() -> None:
    config = json.loads(read("skel/.config/waybar/config.jsonc"))
    check(config.get("height") == 38, "waybar: bar height is not 38")

    right = config.get("modules-right", [])
    check("custom/notification" in right, "waybar: notification indicator is missing")
    check(right and right[-1] == "custom/power", "waybar: power is not the last module")
    check("tray" in right, "waybar: system tray is missing")
    if "tray" in right and "custom/power" in right:
        check(right.index("tray") < right.index("custom/power"),
              "waybar: tray must sit beside the power control")

    notification = config.get("custom/notification", {})
    check(notification.get("exec") == "swaync-client -swb",
          "waybar: notification indicator does not use swaync-client -swb")
    check(notification.get("return-type") == "json",
          "waybar: notification indicator does not consume JSON")
    check(notification.get("on-click") == "swaync-client -t -sw",
          "waybar: notification click does not open the panel")
    check(notification.get("on-click-right") == "swaync-client -d -sw",
          "waybar: notification right-click does not toggle DND")

    style = read("skel/.config/waybar/style.css")
    check_colours("waybar", style)
    check("font-size: 11pt;" in style, "waybar: base type is not 11pt")
    check("border-radius: 0;" in style, "waybar: corners are not square")

    referenced = set(re.findall(r'url\("/usr/share/icons/Fluorine/([^"]+)"\)', style))
    check(referenced, "waybar: no Fluorine icons are referenced")
    if ARTWORK:
        artwork_theme = Path(ARTWORK) / "icons" / "Fluorine"
        for icon in sorted(referenced):
            check((artwork_theme / icon).is_file(),
                  f"waybar: referenced icon is missing from the theme: {icon}")


def check_launcher() -> None:
    ini = read("skel/.config/fuzzel/fuzzel.ini")
    check('prompt="Apps > "' in ini, "fuzzel: prompt does not name the launcher")
    check("icon-theme=Fluorine" in ini, "fuzzel: icon theme is not Fluorine")
    check("lines=10" in ini, "fuzzel: result list is not 10 rows")
    check("width=40" in ini, "fuzzel: width is not 40 columns")
    check("radius=0" in ini, "fuzzel: corners are not square")
    check("inner-pad=8" in ini, "fuzzel: row padding is not 8px")
    check_colours("fuzzel", ini)


def check_notifications() -> None:
    config = json.loads(read("skel/.config/swaync/config.json"))
    check(config.get("control-center-width") == 360,
          "swaync: control centre width is not 360")
    check(config.get("control-center-margin-top") == 6 and
          config.get("control-center-margin-right") == 6,
          "swaync: control centre does not use the 6px shell inset")
    check(config.get("notification-icon-size") == 32,
          "swaync: notification icon size is not 32")
    widgets = config.get("widgets", [])
    check(widgets == ["title", "dnd", "notifications"],
          f"swaync: widget order is unexpected: {widgets}")

    style = read("skel/.config/swaync/style.css")
    check_colours("swaync", style)
    check("font-size: 11pt;" in style, "swaync: base type is not 11pt")
    check("border-radius: 0;" in style, "swaync: corners are not square")
    check(".notification.low .summary" in style,
          "swaync: low urgency styles the wrong label")
    check(re.search(r"\.control-center:backdrop[^{]*\{[^}]*opacity:\s*1;", style),
          "swaync: the open panel still inherits backdrop dimming")
    check(re.search(r"\.widget-dnd > switch > slider \{[^}]*background: @flr_text;", style),
          "swaync: the DND switch thumb is not visible when off")
    check(re.search(r"\.control-center \.notification-content \.body[^{]*\{[^}]*color: @flr_text;[^}]*opacity: 1;", style),
          "swaync: notification body text does not outrank the default selector")
    check("!important" not in style,
          "swaync: GTK CSS rejects !important and would drop later rules")


def check_token_layer() -> None:
    """Every surface stylesheet must use the shared tokens, not its own hex."""
    for label, path in (
        ("waybar", "skel/.config/waybar/style.css"),
        ("swaync", "skel/.config/swaync/style.css"),
    ):
        style = read(path)
        check('@import url("../fluorine/tokens.css");' in style,
              f"{label}: shared tokens are not imported")
        raw = sorted(set(re.findall(r"#[0-9a-fA-F]{6}", style)))
        check(not raw, f"{label}: colours bypass the token layer: {raw}")

    for name in ("flr-store", "flr-settings", "flr-sync"):
        text = read(f"bin/{name}")
        match = re.search(r'CSS = """(.*?)"""', text, re.S)
        if not match:
            continue
        css = match.group(1)
        check("@flr_" in css, f"{name}: application CSS does not use the tokens")
        raw = sorted(set(re.findall(r"#[0-9a-fA-F]{6}", css)))
        check(not raw, f"{name}: application colours bypass the token layer: {raw}")
        check("def install_tokens()" in text,
              f"{name}: the token provider is not installed")
        check("install_tokens()\n\n        provider = Gtk.CssProvider()" in text,
              f"{name}: the token provider is not loaded before the app CSS")
        check("FALLBACK_TOKENS" in text and "@define-color flr_accent" in text,
              f"{name}: the no-artwork fallback is missing")

    # If the companion checkout is available, prove the formats that cannot
    # import CSS still use the same eleven values as the manifest.
    if ARTWORK:
        manifest = json.loads((Path(ARTWORK) / "theme" / "tokens.json").read_text())
        allowed = {value.lower().lstrip("#") for value in manifest["color"].values()}
        surfaces = {
            "fuzzel": read("skel/.config/fuzzel/fuzzel.ini"),
            "hyprland": read("skel/.config/hypr/hyprland.lua"),
            "hyprlock": read("skel/.config/hypr/hyprlock.conf"),
            "kitty": read("skel/.config/kitty/kitty.conf"),
        }
        for label, text in surfaces.items():
            found = {value.lower().lstrip("#") for value in re.findall(r"#[0-9a-fA-F]{6}", text)}
            found |= {value.lower() for value in re.findall(r"rgba\(([0-9a-fA-F]{6})", text)}
            stray = sorted(found - allowed)
            check(not stray, f"{label}: colour(s) outside tokens.json: {stray}")


def check_motion() -> None:
    config = json.loads(read("skel/.config/swaync/config.json"))
    check(config.get("transition-time") == 150,
          "swaync: the motion default is not 150ms")
    check("caught up" in config.get("text-empty", ""),
          "swaync: the empty state does not explain the state")

    waybar = read("skel/.config/waybar/style.css")
    check("transition: background-color 120ms linear, color 120ms linear;" in waybar,
          "waybar: hover timing is not 120ms")

    flr_config = read("bin/flr-config")
    check("set_ini_key" in flr_config and "gtk-enable-animations" in flr_config,
          "flr-config: GTK motion is not applied")
    check("set_swaync_transition" in flr_config and
          'data["transition-time"] = value' in flr_config,
          "flr-config: notification motion is not applied")
    check("apply_motion" in flr_config and "    apply_motion\n" in flr_config,
          "flr-config: the motion pass is not in apply_all")


def check_apps() -> None:
    css_blocks = {}
    for name in ("flr-store", "flr-settings", "flr-sync"):
        text = read(f"bin/{name}")
        match = re.search(r'CSS = """(.*?)"""', text, re.S)
        check(match is not None, f"{name}: CSS block is missing")
        if not match:
            continue
        css = match.group(1)
        css_blocks[name] = css
        check_colours(name, css)
        check("font-size: 15px;" in css, f"{name}: base type is not 15px")
        sizes = set(re.findall(r"font-size:\s*([0-9]+px)", css))
        check(sizes <= APPROVED_APP_FONT_SIZES,
              f"{name}: off-scale font size(s) {sorted(sizes - APPROVED_APP_FONT_SIZES)}")
        radii = {value for value in re.findall(r"border-radius:\s*([^;]+);", css)}
        check(radii <= {"0"}, f"{name}: non-square corner radius {sorted(radii)}")

        check("flr-store" not in css or ".nav-list" in css,
              "flr-store: navigation styles are missing")
        check(not re.search(r"font-size:\s*10px", css),
              f"{name}: micro type below the design scale")


def check_window_sizes() -> None:
    expected = {
        "fluorine-settings": (880, 720),
        "fluorine-store": (980, 680),
        "fluorine-sync": (920, 620),
    }
    hypr = read("skel/.config/hypr/hyprland.lua")
    for name, size in expected.items():
        block = re.search(
            rf'name\s+= "{name}".*?size\s+= \{{ (\d+), (\d+) \}}',
            hypr,
            re.S,
        )
        check(block is not None, f"hyprland: window rule missing for {name}")
        if block:
            check((int(block.group(1)), int(block.group(2))) == size,
                  f"hyprland: {name} rule is {block.group(1)}x{block.group(2)}, expected {size[0]}x{size[1]}")

    for name, size in expected.items():
        text = read(f"bin/{name.replace('fluorine-', 'flr-')}")
        match = re.search(r"set_default_size\((\d+), (\d+)\)", text)
        check(match is not None, f"{name}: default window size is missing")
        if match:
            check((int(match.group(1)), int(match.group(2))) == size,
                  f"{name}: default size does not match the compositor rule")


def check_desktop_entries() -> None:
    expected_icons = {
        "flr-store.desktop": "flr-store",
        "flr-sync.desktop": "flr-sync",
        "fluorine-settings.desktop": "flr-settings",
    }
    for entry, icon in expected_icons.items():
        text = read(f"applications/{entry}")
        check(f"Icon={icon}" in text, f"{entry}: Icon is not {icon}")
        check("StartupNotify=true" in text, f"{entry}: StartupNotify is missing")
        if ARTWORK:
            check((Path(ARTWORK) / "icons" / "Fluorine" / "scalable" / "apps" /
                   f"{icon}.svg").is_file(),
                  f"{entry}: icon {icon} is missing from the theme")

    settings = read("applications/fluorine-settings.desktop")
    check("\nName=Settings\n" in settings,
          "settings entry: Name must be Settings so the OS settings outrank Qt/KDE settings")
    check("GenericName=FluorineOS control centre" in settings,
          "settings entry: GenericName must identify the FluorineOS control centre")


def check_shipped_line_endings() -> None:
    """Every installed text file must be LF-only.

    A CR in a shebang turns `#!/usr/bin/env python3` into a request for
    `python3\r`, so the application dies before it can draw a window. Windows
    editors and tools that bypass Git's eol filter can reintroduce it.
    """
    for directory in ("bin", "applications", "skel"):
        for path in sorted((ROOT / directory).rglob("*")):
            if not path.is_file():
                continue
            if path.suffix and path.suffix not in TEXT_SUFFIXES:
                continue
            data = path.read_bytes()
            check(b"\r" not in data,
                  f"{path.relative_to(ROOT)}: CR byte in shipped text file")


def main() -> int:
    check_waybar()
    check_launcher()
    check_notifications()
    check_token_layer()
    check_motion()
    check_apps()
    check_window_sizes()
    check_desktop_entries()
    check_shipped_line_endings()

    if failures:
        for failure in failures:
            print(f"FAIL {failure}")
        print(f"\n{checks - len(failures)} passed, {len(failures)} failed")
        return 1

    print(f"{checks} desktop design-system contracts passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
