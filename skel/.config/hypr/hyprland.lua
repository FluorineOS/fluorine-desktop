-- FluorineOS Hyprland configuration.
--
-- Native Hyprland 0.55+ Lua API. Deprecated hyprlang directives and removed
-- 0.54 options are not used anywhere in this file.
--
-- Design tokens:
--   background        #000000
--   elevated surface  #0a0d10
--   inactive border   #1c2229
--   primary accent    #b4f03a
--   selection         #2a3812
--   foreground        #e2e8f0
--   muted text        #8b949e
--
-- Hyprland parses colors as rgba(RRGGBBAA), so each CSS-style token above
-- maps directly: #b4f03aff becomes rgba(b4f03aff).

local mainMod = "SUPER"

-----------------------
---- LOOK AND FEEL ----
-----------------------

hl.config({
    general = {
        border_size = 2,
        gaps_in     = 4,
        gaps_out    = 6,
        layout      = "dwindle",

        -- Drag a window edge or a gap to resize it. Pointer resizing sits
        -- beside the SUPER + right-drag binding below, because a trackpad user
        -- reaches the edge long before they reach a modifier chord.
        resize_on_border = true,

        col = {
            active_border   = { colors = { "rgba(b4f03aff)" } },
            inactive_border = "rgba(1c2229ff)",
        },
    },

    decoration = {
        -- Square corners. The compositor is the reference every shell surface
        -- matches, so the whole desktop uses one geometry: no rounding.
        rounding         = 0,
        active_opacity   = 1.0,
        inactive_opacity = 1.0,

        -- No shadows. The design system treats the carbon surface and the
        -- 1.5px hairline as the only depth cue, and on an AMOLED panel a black
        -- shadow is either invisible or a grey halo over the void canvas.
        shadow = {
            enabled = false,
        },

        -- Blur is reserved for the layer rules below, where Waybar, Fuzzel,
        -- and SwayNC panels sit over window content. Window surfaces stay
        -- opaque, so text contrast is untouched.
        blur = {
            enabled           = true,
            size              = 4,
            passes            = 2,
            new_optimizations = true,
        },
    },

    animations = {
        enabled = true,
    },

    misc = {
        -- Pure AMOLED black compositor background.
        background_color        = "rgba(000000ff)",
        disable_hyprland_logo   = true,
        force_default_wallpaper = 0,
    },

    -- Legacy X11 clients keep a 1:1 pixel scale, so they stay crisp on
    -- fractional-scaled outputs instead of being bitmap-scaled by XWayland.
    xwayland = {
        force_zero_scaling = true,
    },
})

-- Display resolution and scaling adaptation
-- Fallback rule for every output that has no explicit rule: preferred mode,
-- automatic placement, unity scale. Hyprland applies the closest matching
-- rule per display, so this covers internal and external panels alike.
-- This rule must come before any explicit hl.monitor() rules.
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = 1,
})

-- HiDPI panel support: uncomment and adjust for your display.
-- These rules take precedence over the fallback above.
-- hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.25 })
-- hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.5 })

-- Laptop mode: optimized for panel use with closer pointer tracking
-- Desktop mode: optimized for larger setups
-- Local overrides in ~/.config/hypr/local.lua can reconfigures these at any time

-- Dwindle keeps the split direction of the window it replaced. Without this,
-- closing a window reshuffles the whole tree, which makes keyboard resizing
-- feel unpredictable.
hl.config({
    dwindle = {
        preserve_split = true,
    },
})

----------------
----  INPUT  ----
----------------

-- Pointer and keyboard behaviour for a workstation that is mostly driven from
-- the keyboard and often used on a laptop panel.
--
-- follow_mouse = 1 means focus follows the pointer within a window but never
-- steals focus across windows, so typing is not interrupted by a stray move.
--
-- Option names follow the 0.55 schema, which uses underscores; the 0.54
-- hyprlang spelling used hyphens, so tap-to-click is not a valid key here.
-- tap_to_click is already the default, but it is stated explicitly so a future
-- default change cannot silently remove it. Natural scrolling and
-- middle-button emulation are the additions that change a laptop panel.
hl.config({
    input = {
        follow_mouse = 1,

-- Laptop mode: optimized for panel use with closer pointer tracking
-- Desktop mode: optimized for larger setups
-- Local overrides in ~/.config/hypr/local.lua can reconfigures these at any time

        sensitivity  = 0,

        touchpad = {
            natural_scroll          = true,
            tap_to_click            = true,
            disable_while_typing    = true,
            middle_button_emulation = true,
        },
    },
})

-- Three-finger horizontal swipe switches workspace, matching the two-finger
-- scroll gesture used on the bar but for a whole hand.
hl.gesture({
    fingers   = 3,
    direction = "horizontal",
    action    = "workspace",
})

---------------------------
---- ENVIRONMENT VARS -----
---------------------------

-- Qt 6 applications use the qt6ct palette that fluorine-artwork installs, so
-- they get the AMOLED Void surfaces and lime accent instead of a light theme.
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")

-- Electron and Chromium clients select their Wayland backend automatically
-- rather than falling back to XWayland.
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- Firefox uses its native Wayland backend when installed from the store.
hl.env("MOZ_ENABLE_WAYLAND", "1")

-- Cursor theme and size, shared by Wayland and XWayland clients.
hl.env("XCURSOR_THEME", "Adwaita")
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")

-- Personal scripts belong in ~/.local/bin. Putting it first on PATH lets a
-- keybind or autostart entry call one by name, the same way the flr-* tools
-- are called, without a wrapper in /usr/local/bin.
local home_dir = os.getenv("HOME") or ""
hl.env("PATH", home_dir .. "/.local/bin:" .. (os.getenv("PATH") or "/usr/local/bin:/usr/bin:/bin"))

local input_method_flag = (os.getenv("XDG_CONFIG_HOME") or (home_dir .. "/.config")) ..
    "/fluorine/enable-fcitx5"
local input_method_enabled = false
local input_method_handle = io.open(input_method_flag, "r")
if input_method_handle then
    input_method_handle:close()
    input_method_enabled = true
    hl.env("GTK_IM_MODULE", "fcitx")
    hl.env("QT_IM_MODULE", "fcitx")
    hl.env("SDL_IM_MODULE", "fcitx")
    hl.env("XMODIFIERS", "@im=fcitx")
end

local restore_clipboard_history = false
local clipman_history = io.open(home_dir .. "/.local/share/clipman.json", "r")
if clipman_history then
    clipman_history:close()
    restore_clipboard_history = true
end

---------------
---- MONITORS --
---------------

-- Fallback rule for every output that has no explicit rule: preferred mode,
-- automatic placement, unity scale. Hyprland applies the closest matching
-- rule per display, so this covers internal and external panels alike.
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = 1,
})

-- HiDPI panels: replace the fallback above with one of these, then adjust any
-- legacy application that draws too small.
-- hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.25 })
-- hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.5 })

--------------------
---- ANIMATIONS ----
--------------------

-- Two calibrated cubic-beziers, both monotonic and bounded by [0, 1] on the
-- value axis, so nothing overshoots, springs, or bounces.
--
--   fluorineOut      cubic-bezier(0.16, 1.0, 0.30, 1.0)  decelerating ease-out
--   fluorineOutFast  cubic-bezier(0.25, 1.0, 0.50, 1.0)  same shape, flatter tail
--
-- Hyprland derives an animation duration from 1 / speed, so the speeds below map
-- to roughly 150-200ms: 6.6 is about 150ms, 5.0 is 200ms.
hl.curve("fluorineOut",     { type = "bezier", points = { {0.16, 1.0}, {0.30, 1.0} } })
hl.curve("fluorineOutFast", { type = "bezier", points = { {0.25, 1.0}, {0.50, 1.0} } })

hl.animation({ leaf = "global",         enabled = true, speed = 6.6, bezier = "fluorineOut" })
hl.animation({ leaf = "border",         enabled = true, speed = 6.6, bezier = "fluorineOut" })
hl.animation({ leaf = "windows",        enabled = true, speed = 6.6, bezier = "fluorineOut" })
hl.animation({ leaf = "windowsIn",      enabled = true, speed = 6.6, bezier = "fluorineOut",     style = "popin 97%" })
hl.animation({ leaf = "windowsOut",     enabled = true, speed = 5.6, bezier = "fluorineOutFast", style = "popin 97%" })
hl.animation({ leaf = "fade",           enabled = true, speed = 6.0, bezier = "fluorineOutFast" })
hl.animation({ leaf = "fadeIn",         enabled = true, speed = 6.6, bezier = "fluorineOutFast" })
hl.animation({ leaf = "fadeOut",        enabled = true, speed = 5.6, bezier = "fluorineOutFast" })
-- Layer fade-in is what Fuzzel, Waybar popups, and SwayNC use.
hl.animation({ leaf = "layers",         enabled = true, speed = 6.0, bezier = "fluorineOutFast" })
hl.animation({ leaf = "layersIn",       enabled = true, speed = 6.6, bezier = "fluorineOutFast", style = "fade" })
hl.animation({ leaf = "layersOut",      enabled = true, speed = 5.6, bezier = "fluorineOutFast", style = "fade" })
hl.animation({ leaf = "fadeLayersIn",   enabled = true, speed = 6.6, bezier = "fluorineOutFast" })
hl.animation({ leaf = "fadeLayersOut",  enabled = true, speed = 5.6, bezier = "fluorineOutFast" })
-- Workspace switches slide rather than scale.
hl.animation({ leaf = "workspaces",     enabled = true, speed = 5.6, bezier = "fluorineOutFast", style = "slide" })
hl.animation({ leaf = "workspacesIn",   enabled = true, speed = 6.0, bezier = "fluorineOutFast", style = "slide" })
hl.animation({ leaf = "workspacesOut",  enabled = true, speed = 5.6, bezier = "fluorineOutFast", style = "slide" })

------------------------
---- LAYER SURFACES ----
------------------------

-- Blur only the shell chrome that floats over window content. SwayNC ships two
-- layer namespaces, so both are matched. ignore_alpha = 0 is the 0.55 spelling
-- of the older ignorezero rule: fully transparent pixels stay unblurred instead
-- of smearing the compositor background into the panel edge. Blur stays subtle
-- (size 4, two passes) so panel text keeps full contrast against #0a0d10.
hl.layer_rule({
    name  = "fluorine-waybar",
    match = { namespace = "^waybar$" },
    blur        = true,
    ignore_alpha = 0,
})

hl.layer_rule({
    name  = "fluorine-fuzzel",
    match = { namespace = "^fuzzel$" },
    blur        = true,
    ignore_alpha = 0,
})

hl.layer_rule({
    name  = "fluorine-swaync",
    match = { namespace = "^swaync-control-center$|^swaync-notification-window$" },
    blur        = true,
    ignore_alpha = 0,
})

---------------------
---- WINDOW RULES ----
---------------------

-- FluorineOS Settings opens as a centred floating panel. Its two-pane layout is
-- sized for a dialog, so tiling it into a workspace would waste the sidebar.
hl.window_rule({
    name   = "fluorine-settings",
    match  = { class = "^(org\\.fluorineos\\.Settings|flr-settings)$" },
    float  = true,
    center = true,
    size   = { 880, 720 },
})

-- galculator draws a fixed-size keypad, so it floats centred at the size its
-- layout expects instead of taking a tiled workspace slot.
hl.window_rule({
    name   = "fluorine-calculator",
    match  = { class = "^(?i)galculator$" },
    float  = true,
    center = true,
    size   = { 360, 480 },
})

-- File Roller is a transient archive window opened from Thunar. Floating it
-- keeps the file manager layout intact while the archive is inspected.
hl.window_rule({
    name   = "fluorine-archive-manager",
    match  = { class = "^(?i)(org\\.gnome\\.FileRoller|file-roller)$" },
    float  = true,
    center = true,
    size   = { 680, 460 },
})

-- flr-ctl opens btop with its own window class, so the system monitor floats
-- at a readable size and tiles are left alone.
hl.window_rule({
    name   = "fluorine-monitor",
    match  = { class = "^(?i)flr-btop$" },
    float  = true,
    center = true,
    size   = { 900, 560 },
})

-- The two GTK applications that are dialogs in practice: the application hub
-- and the sync panel both expect a fixed canvas, and tiling them wastes the
-- workspace around them.
hl.window_rule({
    name   = "fluorine-store",
    match  = { class = "^(org[.]fluorineos[.]Store|flr-store)$" },
    float  = true,
    center = true,
    size   = { 980, 680 },
})

hl.window_rule({
    name   = "fluorine-sync",
    match  = { class = "^(org[.]fluorineos[.]Sync|flr-sync)$" },
    float  = true,
    center = true,
    size   = { 920, 620 },
})

-- Mixers and device managers are transient control panels opened from the
-- system menu, so they float instead of taking a tile.
hl.window_rule({
    name   = "fluorine-mixer",
    match  = { class = "^(?i)(pavucontrol|org[.]pulseaudio[.]pavucontrol)$" },
    float  = true,
    center = true,
    size   = { 760, 560 },
})

hl.window_rule({
    name   = "fluorine-bluetooth-manager",
    match  = { class = "^(?i)blueman-manager$" },
    float  = true,
    center = true,
    size   = { 960, 680 },
})

hl.window_rule({
    name   = "fluorine-display-layout",
    match  = { class = "^(?i)wdisplays$" },
    float  = true,
    center = true,
    size   = { 960, 620 },
})

---------------------
---- AUTOSTART ------
---------------------

-- Hyprland 0.55 replaces the hyprlang exec-once directive with the
-- hyprland.start event.
hl.on("hyprland.start", function()
    -- Reapply the geometry, the system keyboard layout, and the idle timeout
    -- saved in ~/.config/fluorine/config.lua before the rest of the shell
    -- starts. hypridle is started after this so it reads the timeout this
    -- writes, instead of loading the shipped one and being restarted a moment
    -- later.
    hl.exec_cmd("flr-config apply")
    if input_method_enabled then
        hl.exec_cmd("fcitx5 -d")
    end
    if restore_clipboard_history then
        hl.exec_cmd("clipman restore")
    end
    hl.exec_cmd("waybar")
    hl.exec_cmd("swaync")
    hl.exec_cmd("lxpolkit")
    hl.exec_cmd("hypridle")
    -- Create ~/Desktop, ~/Documents, ~/Downloads, ~/Pictures, and ~/Videos on
    -- first login so the Thunar sidebar and file dialogs have real targets.
    -- The command is idempotent and does nothing once the folders exist.
    hl.exec_cmd("xdg-user-dirs-update")
    -- Apply the saved wallpaper, falling back to the shipped 4K wordmark
    -- wallpaper, so the desktop matches the lock screen from the first frame.
    hl.exec_cmd("flr-wall restore")
    -- Reapply the display shader chosen before the last logout, so the look
    -- survives a restart instead of silently resetting to color-accurate.
    hl.exec_cmd("flr-shader restore")
    -- Apply the kanshi profile whenever outputs change, so docking an external
    -- monitor reconfigures the layout without manual hyprctl commands.
    hl.exec_cmd("kanshi")
    -- clipman persists text after its source exits; cliphist keeps the
    -- searchable text and image history used by SUPER+C.
    hl.exec_cmd("wl-paste -t text --watch clipman store")
    hl.exec_cmd("wl-paste --watch cliphist store")
    -- First interactive login shows the keybinding cheat sheet once.
    hl.exec_cmd("flr-onboard")
end)

----------------------
---- KEYBINDINGS -----
----------------------

-- Applications
hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd("kitty"))
hl.bind(mainMod .. " + D",      hl.dsp.exec_cmd("fuzzel"))
hl.bind(mainMod .. " + E",      hl.dsp.exec_cmd("thunar"))
-- Curated application hub: developer tools, browsers, and media software.
hl.bind(mainMod .. " + S",      hl.dsp.exec_cmd("flr-store"))

-- Window management
hl.bind(mainMod .. " + Q", hl.dsp.window.close())
hl.bind(mainMod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mainMod .. " + F", hl.dsp.window.fullscreen({ action = "toggle" }))

-- Session
-- hypridle also locks after 10 minutes of inactivity; both paths use the
-- same lock screen.
hl.bind(mainMod .. " + L", hl.dsp.exec_cmd("hyprlock"))

-- Clipboard history: pick a stored entry, decode it, and put it back on the
-- clipboard so CTRL + V pastes it. SUPER + V is the floating toggle above.
hl.bind(mainMod .. " + C", hl.dsp.exec_cmd(
    "sh -c 'cliphist list | fuzzel --dmenu --lines 12 --width 48 --prompt=\"Clip > \" | cliphist decode | wl-copy'"))

-- Hardware media keys go through flr-osd, which changes the value and then
-- reports the new state in a transient card, so no keypress is silent.
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("flr-osd volume up"))
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("flr-osd volume down"))
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("flr-osd mute"))
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd("flr-osd mic"))

-- Brightness keys. Virtual machines and desktops without a backlight have no
-- brightness device, so both bindings discard the error and change nothing.
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd(
    "sh -c 'flr-osd brightness up 2>/dev/null || true'"))
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(
    "sh -c 'flr-osd brightness down 2>/dev/null || true'"))

-- Keyboard backlight keys. The LED class device is vendor-specific and absent
-- on most desktops, so flr-osd discovers it and the binding no-ops otherwise.
hl.bind("XF86KbdBrightnessUp", hl.dsp.exec_cmd(
    "sh -c 'flr-osd kbd up 2>/dev/null || true'"))
hl.bind("XF86KbdBrightnessDown", hl.dsp.exec_cmd(
    "sh -c 'flr-osd kbd down 2>/dev/null || true'"))

-- FluorineOS utilities
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd("flr-shot"))
hl.bind(mainMod .. " + SHIFT + R",
    hl.dsp.exec_cmd("kitty --title 'FluorineOS Screen Recorder' flr-record"))
-- Cycle the display shader off, night, mono (color-accurate by default).
hl.bind(mainMod .. " + SHIFT + N", hl.dsp.exec_cmd("flr-shader cycle"))
-- Wallpaper picker across the shipped set and ~/Pictures/Wallpapers.
hl.bind(mainMod .. " + W", hl.dsp.exec_cmd("flr-wall"))
hl.bind(mainMod .. " + slash",     hl.dsp.exec_cmd("flr-keys"))
-- Unified system menu: network, Bluetooth, display, audio, power, and session.
hl.bind(mainMod .. " + Escape",    hl.dsp.exec_cmd("flr-ctl"))
-- Graphical control panel. The same actions stay reachable from flr-ctl.
hl.bind(mainMod .. " + comma",     hl.dsp.exec_cmd("flr-settings"))
hl.bind(mainMod .. " + M",         hl.dsp.exec_cmd("flr-mode"))

-- Move focus with the arrow keys.
hl.bind(mainMod .. " + left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + down",  hl.dsp.focus({ direction = "down" }))

-- Move focus with the developer HJKL cluster. SUPER + L is reserved for
-- hyprlock, so the right direction lives on SUPER + semicolon.
hl.bind(mainMod .. " + H",         hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + J",         hl.dsp.focus({ direction = "down" }))
hl.bind(mainMod .. " + K",         hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + semicolon", hl.dsp.focus({ direction = "right" }))

-- Switch workspaces with SUPER + [1-9], and reach a tenth with SUPER + 0.
-- Moving a window to a workspace is the same chord with SHIFT.
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    hl.bind(mainMod .. " + " .. key,         hl.dsp.focus({ workspace = i }))
    hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
end

-- Pointer workspace switching. A wheel or a two-finger scroll over the desktop
-- walks the existing workspaces instead of the configured range, so a
-- workspace that was never created is skipped rather than shown empty.
hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mainMod .. " + mouse_up",   hl.dsp.focus({ workspace = "e-1" }))

-- Move and resize with the pointer. These are the two interactions a new user
-- tries first, and neither existed before: a tiled window could not be moved
-- between tiles or resized without a keyboard chord.
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Keyboard window geometry. ALT + arrow nudges the active window by 40px, and
-- SUPER + SHIFT + arrow swaps it with its neighbour in that direction, which
-- is how a tile is reordered without dragging.
hl.bind(mainMod .. " + ALT + left",  hl.dsp.window.resize({ x = -40, y = 0,   relative = true }))
hl.bind(mainMod .. " + ALT + right", hl.dsp.window.resize({ x = 40,  y = 0,   relative = true }))
hl.bind(mainMod .. " + ALT + up",    hl.dsp.window.resize({ x = 0,   y = -40, relative = true }))
hl.bind(mainMod .. " + ALT + down",  hl.dsp.window.resize({ x = 0,   y = 40,  relative = true }))

hl.bind(mainMod .. " + SHIFT + left",  hl.dsp.window.swap({ direction = "left" }))
hl.bind(mainMod .. " + SHIFT + right", hl.dsp.window.swap({ direction = "right" }))
hl.bind(mainMod .. " + SHIFT + up",    hl.dsp.window.swap({ direction = "up" }))
hl.bind(mainMod .. " + SHIFT + down",  hl.dsp.window.swap({ direction = "down" }))

-- Tiling controls. Pseudo-tiling keeps a window's size while it stays in the
-- layout, and togglesplit flips the dwindle split axis so a column can become
-- a row without reopening the window.
hl.bind(mainMod .. " + P", hl.dsp.window.pseudo({ action = "toggle" }))
hl.bind(mainMod .. " + T", hl.dsp.layout("togglesplit"))

-- Cycle the windows on the current workspace without leaving the keyboard,
-- forward with TAB and backward with SHIFT + TAB.
hl.bind(mainMod .. " + TAB",         hl.dsp.window.cycle_next())
hl.bind(mainMod .. " + SHIFT + TAB", hl.dsp.window.cycle_next({ next = false }))

-- Notification centre. The bar carries no notification icon, so this chord is
-- the keyboard route to history and to Do Not Disturb.
hl.bind(mainMod .. " + N", hl.dsp.exec_cmd("swaync-client --toggle-panel"))

-- Print captures the whole screen; SUPER + SHIFT + S keeps the region
-- selector, so both workflows stay one keypress away.
hl.bind("Print", hl.dsp.exec_cmd("flr-shot --full"))

------------------------------
---- USER OVERRIDES ----------
------------------------------

-- Everything above is the distro default. local.lua is loaded last so a
-- personal keybind, window rule, monitor layout, or autostart command wins
-- without editing a file the package also ships. It is created empty for new
-- users; an existing session without it keeps working because a missing file
-- is not an error.
local user_config_dir = os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")
local user_overrides = user_config_dir .. "/hypr/local.lua"
local override_handle = io.open(user_overrides, "r")
if override_handle then
    override_handle:close()
    local loaded, message = pcall(dofile, user_overrides)
    if not loaded then
        print("fluorine: " .. user_overrides .. ": " .. tostring(message))
    end
end
