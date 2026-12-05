#!/usr/bin/env bash
set -euo pipefail

# Regression tests for the reliability fixes in the flr-* utilities. Each test
# runs the real command against stub tools in a temporary PATH, so no session,
# package manager, or privileged state is touched.

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

passed=0
failed=0

pass_test() {
    passed=$((passed + 1))
    printf 'PASS %s\n' "$1"
}

fail_test() {
    failed=$((failed + 1))
    printf 'FAIL %s: %s\n' "$1" "$2"
}

stub() {
    local path=$1
    cat >"${path}"
    chmod +x "${path}"
}

new_case() {
    local name=$1
    local dir="${work}/${name}"
    mkdir -p "${dir}/bin" "${dir}/home" "${dir}/state"
    printf '%s' "${dir}"
}

test_ctl_help_without_fuzzel() {
    local dir rc output

    dir=$(new_case ctl-help)
    rc=0
    output=$(PATH="${dir}/bin:/usr/bin:/bin" bash "${repo_root}/bin/flr-ctl" --help 2>&1) || rc=$?

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-ctl help without fuzzel" "exit ${rc}: ${output}"
    elif ! grep -q 'Open the FluorineOS system menu' <<<"${output}"; then
        fail_test "flr-ctl help without fuzzel" "usage text is missing"
    else
        pass_test "flr-ctl help does not require fuzzel"
    fi
}

test_ctl_application_launch() {
    local dir output rc
    dir=$(new_case ctl-app)

    stub "${dir}/bin/fuzzel" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
cat >"${FUZZEL_MENU:?}"
printf '%s\n' "${FUZZEL_SELECTION:?}"
STUB

    stub "${dir}/bin/flr-power" <<'STUB'
#!/usr/bin/env bash
printf 'PWR BAL\n'
STUB

    stub "${dir}/bin/flr-store" <<'STUB'
#!/usr/bin/env bash
printf 'started\n' >"${FLR_STORE_LOG:?}"
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            FUZZEL_MENU="${dir}/menu" \
            FUZZEL_SELECTION="Application Hub  SUPER + S" \
            FLR_STORE_LOG="${dir}/store.log" \
            FLUORINE_LIVE_MARKER="${dir}/not-live" \
            bash "${repo_root}/bin/flr-ctl" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-ctl application launch" "exit ${rc}: ${output}"
    elif ! grep -q '^Application Hub' "${dir}/menu"; then
        fail_test "flr-ctl application launch" "the plain-text launcher row is missing"
    elif ! python3 -c 'import pathlib, sys; raise SystemExit(1 if b"\0" in pathlib.Path(sys.argv[1]).read_bytes() else 0)' "${dir}/menu"; then
        fail_test "flr-ctl application launch" "the launcher rows contain NUL bytes"
    elif ! grep -qx 'started' "${dir}/store.log"; then
        fail_test "flr-ctl application launch" "the selected application was not started"
    else
        pass_test "flr-ctl plain-text selection launches the application"
    fi
}

test_ctl_confirmation() {
    local dir output rc
    dir=$(new_case ctl)

    stub "${dir}/bin/fuzzel" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
count=0
if [ -f "${FUZZEL_COUNT}" ]; then
    count=$(cat "${FUZZEL_COUNT}")
fi
count=$((count + 1))
printf '%s\n' "${count}" >"${FUZZEL_COUNT}"
sed -n "${count}p" "${FUZZEL_RESPONSES}"
STUB

    stub "${dir}/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SYSTEMCTL_LOG}"
STUB

    stub "${dir}/bin/flr-power" <<'STUB'
#!/usr/bin/env bash
printf 'PWR BAL\n'
STUB

    printf 'Reboot\nCancel\n' >"${dir}/responses"
    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            FUZZEL_COUNT="${dir}/count" \
            FUZZEL_RESPONSES="${dir}/responses" \
            SYSTEMCTL_LOG="${dir}/systemctl.log" \
            bash "${repo_root}/bin/flr-ctl" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-ctl cancel" "exit ${rc}: ${output}"
    elif [ -s "${dir}/systemctl.log" ]; then
        fail_test "flr-ctl cancel" "systemctl ran: $(cat "${dir}/systemctl.log")"
    else
        pass_test "flr-ctl cancel leaves the session running"
    fi

    printf 'Shut Down\nPower off the computer\n' >"${dir}/responses"
    rm -f "${dir}/count" "${dir}/systemctl.log"
    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            FUZZEL_COUNT="${dir}/count" \
            FUZZEL_RESPONSES="${dir}/responses" \
            SYSTEMCTL_LOG="${dir}/systemctl.log" \
            bash "${repo_root}/bin/flr-ctl" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-ctl confirm" "exit ${rc}: ${output}"
    elif ! grep -qx 'poweroff' "${dir}/systemctl.log" 2>/dev/null; then
        fail_test "flr-ctl confirm" "poweroff was not dispatched"
    else
        pass_test "flr-ctl confirm dispatches the selected action"
    fi
}

test_power_failure() {
    local dir output rc
    dir=$(new_case power)

    stub "${dir}/bin/powerprofilesctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
    get)
        printf 'balanced\n'
        ;;
    set)
        exit "${POWER_SET_RC:-0}"
        ;;
esac
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            POWER_SET_RC=1 \
            bash "${repo_root}/bin/flr-power" cycle 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-power failure" "cycle succeeded when the profile could not be set"
    elif ! grep -q 'could not set' <<<"${output}"; then
        fail_test "flr-power failure" "missing error message: ${output}"
    else
        pass_test "flr-power reports a failed profile change"
    fi

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            POWER_SET_RC=0 \
            bash "${repo_root}/bin/flr-power" cycle 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ] || [ "${output}" != "PWR PERF" ]; then
        fail_test "flr-power success" "exit ${rc}: ${output}"
    else
        pass_test "flr-power reports the new profile"
    fi
}

test_keys_outside_session() {
    local dir output rc
    dir=$(new_case keys)

    stub "${dir}/bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
exit "${HYPRCTL_RC:-0}"
STUB
    stub "${dir}/bin/jq" <<'STUB'
#!/usr/bin/env bash
cat
STUB
    stub "${dir}/bin/fuzzel" <<'STUB'
#!/usr/bin/env bash
cat
STUB

    if output=$(
        env -u HYPRLAND_INSTANCE_SIGNATURE \
            PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            bash "${repo_root}/bin/flr-keys" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ] || ! grep -q 'not set' <<<"${output}"; then
        fail_test "flr-keys outside Hyprland" "exit ${rc}: ${output}"
    else
        pass_test "flr-keys rejects a missing Hyprland session"
    fi

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            HYPRCTL_RC=1 \
            bash "${repo_root}/bin/flr-keys" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ] || ! grep -q 'could not read' <<<"${output}"; then
        fail_test "flr-keys hyprctl failure" "exit ${rc}: ${output}"
    else
        pass_test "flr-keys reports a failed hyprctl call"
    fi
}

test_onboard_marker() {
    local dir output rc marker
    dir=$(new_case onboard)
    marker="${dir}/state/fluorine/onboarded"

    stub "${dir}/bin/flr-keys" <<'STUB'
#!/usr/bin/env bash
exit "${KEYS_RC:-0}"
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            KEYS_RC=1 \
            bash "${repo_root}/bin/flr-onboard" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-onboard failure" "exit 0 after the cheat sheet failed"
    elif [ -e "${marker}" ]; then
        fail_test "flr-onboard failure" "the onboarded marker was written"
    else
        pass_test "flr-onboard retries after a failed cheat sheet"
    fi

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            KEYS_RC=0 \
            bash "${repo_root}/bin/flr-onboard" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ] || [ ! -e "${marker}" ]; then
        fail_test "flr-onboard success" "exit ${rc}, marker present: $([ -e "${marker}" ] && printf yes || printf no)"
    else
        pass_test "flr-onboard marks the session after success"
    fi
}

test_update_offline() {
    local dir output rc
    dir=$(new_case update-offline)

    stub "${dir}/bin/apt-get" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${APT_LOG:?}"
exit 0
STUB
    stub "${dir}/bin/sudo" <<'STUB'
#!/usr/bin/env bash
exec "$@"
STUB
    stub "${dir}/bin/ip" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            APT_LOG="${dir}/apt.log" \
            bash "${repo_root}/bin/flr-update" --check 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-update offline guard" "the command succeeded without a route"
    elif ! grep -q 'no default network route' <<<"${output}"; then
        fail_test "flr-update offline guard" "no offline message: ${output}"
    elif [ -e "${dir}/apt.log" ]; then
        fail_test "flr-update offline guard" "apt-get ran while offline"
    else
        pass_test "flr-update stops before apt when no route exists"
    fi
}

test_update_snapshot_gate() {
    local dir output rc
    dir=$(new_case update)

    stub "${dir}/bin/apt-get" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
    -s)
        printf 'Inst foo [1] (2 trixie [amd64])\n'
        printf 'Inst fluorine-desktop [1] (2 trixie [amd64])\n'
        ;;
    update | upgrade)
        printf '%s\n' "$*" >>"${APT_LOG:?}"
        ;;
esac
STUB
    stub "${dir}/bin/sudo" <<'STUB'
#!/usr/bin/env bash
exec "$@"
STUB
    stub "${dir}/bin/findmnt" <<'STUB'
#!/usr/bin/env bash
printf 'btrfs\n'
STUB
    stub "${dir}/bin/flr-snapshot" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SNAPSHOT_LOG:?}"
exit "${SNAPSHOT_RC:-0}"
STUB
    stub "${dir}/bin/ip" <<'STUB'
#!/usr/bin/env bash
printf 'default via 192.0.2.1 dev eth0\n'
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            APT_LOG="${dir}/apt.log" \
            SNAPSHOT_LOG="${dir}/snapshot.log" \
            SNAPSHOT_RC=1 \
            bash "${repo_root}/bin/flr-update" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-update snapshot gate" "the upgrade continued after the snapshot failed"
    elif grep -qx 'upgrade' "${dir}/apt.log" 2>/dev/null; then
        fail_test "flr-update snapshot gate" "apt-get upgrade ran"
    else
        pass_test "flr-update stops when the snapshot fails"
    fi

    rm -f "${dir}/apt.log"
    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            APT_LOG="${dir}/apt.log" \
            SNAPSHOT_LOG="${dir}/snapshot.log" \
            SNAPSHOT_RC=0 \
            bash "${repo_root}/bin/flr-update" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ] || ! grep -qx 'upgrade' "${dir}/apt.log" 2>/dev/null; then
        fail_test "flr-update success" "exit ${rc}: ${output}"
    elif ! grep -q 'flr-config defaults diff' <<<"${output}"; then
        fail_test "flr-update migration notice" "no defaults review hint: ${output}"
    else
        pass_test "flr-update upgrades after a successful snapshot"
    fi
}

test_mode_idle_control() {
    local dir output rc
    dir=$(new_case mode)

    stub "${dir}/bin/pgrep" <<'STUB'
#!/usr/bin/env bash
exit "${PGREP_RC:-1}"
STUB
    stub "${dir}/bin/pkill" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PKILL_LOG:?}"
STUB
    stub "${dir}/bin/setsid" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SETSID_LOG:?}"
STUB
    stub "${dir}/bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${HYPRCTL_LOG:?}"
STUB
    stub "${dir}/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SYSTEMCTL_LOG:?}"
STUB
    stub "${dir}/bin/swaync-client" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
    stub "${dir}/bin/notify-send" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            PGREP_RC=0 \
            PKILL_LOG="${dir}/pkill.log" \
            SETSID_LOG="${dir}/setsid.log" \
            HYPRCTL_LOG="${dir}/hyprctl.log" \
            SYSTEMCTL_LOG="${dir}/systemctl.log" \
            bash "${repo_root}/bin/flr-mode" present 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-mode present" "exit ${rc}: ${output}"
    elif ! grep -q -- '-x hypridle' "${dir}/pkill.log" 2>/dev/null; then
        fail_test "flr-mode present" "hypridle was not stopped"
    elif [ -s "${dir}/systemctl.log" ]; then
        fail_test "flr-mode present" "systemctl was used: $(cat "${dir}/systemctl.log")"
    else
        pass_test "flr-mode present stops the session hypridle"
    fi

    rm -f "${dir}/pkill.log" "${dir}/setsid.log" "${dir}/systemctl.log"
    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            PGREP_RC=1 \
            PKILL_LOG="${dir}/pkill.log" \
            SETSID_LOG="${dir}/setsid.log" \
            HYPRCTL_LOG="${dir}/hyprctl.log" \
            SYSTEMCTL_LOG="${dir}/systemctl.log" \
            bash "${repo_root}/bin/flr-mode" work 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-mode work" "exit ${rc}: ${output}"
    elif ! grep -q 'hypridle' "${dir}/setsid.log" 2>/dev/null; then
        fail_test "flr-mode work" "hypridle was not restarted"
    elif [ -s "${dir}/systemctl.log" ]; then
        fail_test "flr-mode work" "systemctl was used: $(cat "${dir}/systemctl.log")"
    else
        pass_test "flr-mode work restarts the session hypridle"
    fi
}

test_python_helpers() {
    local dir output rc
    dir=$(new_case python)
    mkdir -p "${dir}/gi"

    cat >"${dir}/gi/__init__.py" <<'PY'
def require_version(*_args, **_kwargs):
    pass
PY

    cat >"${dir}/gi/repository.py" <<'PY'
import os


class _Thing:
    def __init__(self, *args, **kwargs):
        pass


class _Namespace:
    def __getattr__(self, name):
        return _Thing


class _GLib(_Namespace):
    @staticmethod
    def get_user_config_dir():
        return os.environ.get("FLR_TEST_CONFIG_DIR", "/tmp/flr-settings-test/config")

    @staticmethod
    def get_user_state_dir():
        return "/tmp/flr-settings-test/state"


Adw = _Namespace()
Gdk = _Namespace()
GdkPixbuf = _Namespace()
GLib = _GLib()
Gtk = _Namespace()
PY

    if output=$(
        PYTHONPATH="${dir}" FLR_TEST_CONFIG_DIR="${dir}/config-home" \
            python3 - "${repo_root}" <<'PY' 2>&1
import importlib.machinery
import importlib.util
import os
import pathlib
import sys

root = sys.argv[1]


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, path)
    spec = importlib.util.spec_from_loader(name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


store = load("flr_store", root + "/bin/flr-store")
calls = []
store.output = lambda command, timeout=5: (
    calls.append(command),
    "com.spotify.Client\n",
)[1]
assert store.flatpak_installed("com.spotify.Client") is True
assert "--columns=application" in calls[0]
assert store.flatpak_installed("org.example.Other") is False

class Done:
    def __init__(self, returncode, stderr="", stdout=""):
        self.returncode = returncode
        self.stderr = stderr
        self.stdout = stdout


snapshot_calls = []


def snapshot_run(command, timeout=5):
    snapshot_calls.append(command)
    if command[0] == "dpkg-query":
        return Done(0, stdout="kitty:amd64\tii \nfirefox-esr\tii \nobsidian\trc \n")
    if command[0] == "dpkg":
        return Done(0)
    if command[0] == "flatpak":
        return Done(command[1:2] == ["list"], stdout="com.spotify.Client\n")
    return Done(0)


def snapshot_output(command, timeout=5):
    result = snapshot_run(command, timeout)
    return "" if result is None else result.stdout


store.run = snapshot_run
store.output = snapshot_output
snapshot = store.installed_snapshot()
assert snapshot["apt"] == {"kitty", "firefox-esr"}, snapshot["apt"]
assert snapshot["flatpak"] == {"com.spotify.Client"}, snapshot["flatpak"]
assert store.installed_from(snapshot, {"source": "apt", "package": "kitty"}) is True, "apt row"
assert store.installed_from(snapshot, {"source": "apt", "package": "obsidian"}) is False, "rc row"
assert store.installed_from(
    snapshot, {"source": "flatpak", "package": "com.spotify.Client"}
) is True, "flatpak row"
assert store.installed_from(
    snapshot, {"source": "flatpak", "package": "org.example.Other"}
) is False, "flatpak missing row"
assert store.installed_from(snapshot, {"source": "flr-box", "package": "arch"}) is False, "box row"
assert store.install_commands("apt", "kitty")[0][0] == "pkexec", "apt install"
assert store.install_commands("flatpak", "com.spotify.Client")[-1] == [
    "flatpak", "install", "-y", "flathub", "com.spotify.Client"
], "flatpak install"
assert store.install_commands("unknown", "x") == [], "unknown source"

# The catalogue is resolved from the snapshot: no process per row.
snapshot_calls.clear()
for category in store.CATEGORIES:
    for entry in category["entries"]:
        store.installed_from(snapshot, entry)
assert snapshot_calls == [], snapshot_calls
store.installed_snapshot()
assert [command[0] for command in snapshot_calls].count("dpkg-query") == 1, snapshot_calls
assert len([command for command in snapshot_calls if command[0] == "flatpak"]) == 1, snapshot_calls

# Without dpkg-query the per-package check answers instead of an empty system.

def no_query_run(command, timeout=5):
    if command[0] == "dpkg-query":
        return None
    if command[0] == "dpkg":
        return Done(0 if command[-1] == "kitty" else 1)
    return Done(0, stdout="")


store.run = no_query_run
fallback = store.installed_snapshot()
assert fallback["apt"] is None, fallback
assert store.installed_from(fallback, {"source": "apt", "package": "kitty"}) is True, "fallback"
assert store.installed_from(fallback, {"source": "apt", "package": "vim"}) is False, "fallback miss"

bt = load("flr_bt", root + "/bin/flr-bt")
devices = (
    "Controller 00:1A:7D:DA:71:13 fluorinedesk\n"
    "Device AA:BB:CC:DD:EE:01 Headphones\n"
    "Device AA:BB:CC:DD:EE:02 Keyboard With Spaces\n"
    "Device AA:BB:CC:DD:EE:03 Mouse\n"
)
paired_text = "Device AA:BB:CC:DD:EE:01 Headphones\n"
assert bt.parse_devices(devices) == [
    ("AA:BB:CC:DD:EE:01", "Headphones"),
    ("AA:BB:CC:DD:EE:02", "Keyboard With Spaces"),
    ("AA:BB:CC:DD:EE:03", "Mouse"),
], bt.parse_devices(devices)
assert bt.unpaired_devices(devices, paired_text) == [
    ("AA:BB:CC:DD:EE:02", "Keyboard With Spaces"),
    ("AA:BB:CC:DD:EE:03", "Mouse"),
], bt.unpaired_devices(devices, paired_text)
assert bt.unpaired_devices(devices, devices) == []
assert bt.first_line("\n\n  Pairing failed: no agent available\n") == (
    "Pairing failed: no agent available"
)
assert bt.first_line("") == "no detail from bluetoothctl"

sync = load("flr_sync", root + "/bin/flr-sync")
assert {".config/kitty", ".config/fuzzel", ".config/swaync", ".config/kanshi", ".config/mimeapps.list"} <= {name for name, _ in sync.SOURCES}
ok, lines = sync.restore_snapshot(confirmed=False)
assert ok is False
assert any("--yes" in line for line in lines)


class Completed:
    def __init__(self, returncode, stderr="", stdout=""):
        self.returncode = returncode
        self.stderr = stderr
        self.stdout = stdout


settings = load("flr_settings", root + "/bin/flr-settings")
settings.CONFIG_FILE = pathlib.Path(os.environ["FLR_TEST_CONFIG_DIR"]) / "fluorine" / "config.lua"
values = settings.read_config()
assert values["pointer_speed"] == 0.0
assert values["idle_lock"] == 600
settings.CONFIG_FILE.parent.mkdir(parents=True, exist_ok=True)
settings.CONFIG_FILE.write_text("pointer_speed = -0.5\nrepeat_rate = 40\n")
values = settings.read_config()
assert values["pointer_speed"] == -0.5
assert values["repeat_rate"] == 40
assert values["natural_scroll"] == 1
assert values["reduce_motion"] == 0
calls = []


def failing_config(command, timeout=5):
    calls.append(command)
    if command[0] == "flr-config":
        return Completed(1, "read-only config")
    return Completed(0)


settings.run = failing_config


class DummyWindow:
    _gap_timeout = None

    def __init__(self):
        self.messages = []

    def toast(self, message):
        self.messages.append(message)

    def flash_status(self, message):
        self.messages.append(message)

    def refresh_displays(self):
        pass


window = DummyWindow()
settings.SettingsWindow.commit_gaps(window, 7)
assert any("could not apply the gap size" in item for item in window.messages)
assert any("read-only config" in item for item in window.messages)

settings.run = lambda command, timeout=5: (
    calls.append(command),
    Completed(0),
)[1]
window = DummyWindow()
settings.SettingsWindow.commit_gaps(window, 7)
assert "Applied to config.lua" in window.messages

settings.monitors = lambda: [{"name": "DP-1"}, {"name": "HDMI-A-1"}]


def failing_scale(command, timeout=5):
    calls.append(command)
    if command[0] == "hyprctl" and command[-1].startswith("DP-1"):
        return Completed(1, "rejected")
    return Completed(0)


settings.run = failing_scale
window = DummyWindow()
settings.SettingsWindow.apply_scale(window, "1.25")
assert any("Scale was not applied to DP-1" in item for item in window.messages)

settings.run = lambda command, timeout=5: (
    calls.append(command),
    Completed(0),
)[1]
window = DummyWindow()
settings.SettingsWindow.apply_scale(window, "1.25")
assert any("Scale set to 1.25" in item for item in window.messages)

window = DummyWindow()
settings.SettingsWindow.apply_dnd(window, True)
assert any("Do Not Disturb on" in item for item in window.messages)

print("python helper checks passed")
PY
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "Python helper checks" "exit ${rc}: ${output}"
    else
        pass_test "store detection, Bluetooth discovery and flr-sync confirmation"
    fi
}

test_ctl_install_gate() {
    local dir menu status
    dir=$(new_case ctl-install)
    menu="${dir}/menu"

    stub "${dir}/bin/fuzzel" <<'STUB'
#!/usr/bin/env bash
cat >"${FUZZEL_MENU:?}"
STUB
    stub "${dir}/bin/flr-power" <<'STUB'
#!/usr/bin/env bash
printf 'PWR BAL
'
STUB

    # Installed system: no live marker, so the installer must not be offered.
    if (
        PATH="${dir}/bin:${PATH}"             HOME="${dir}/home"             XDG_STATE_HOME="${dir}/state"             FLUORINE_LIVE_MARKER="${dir}/not-live"             FUZZEL_MENU="${menu}"             bash "${repo_root}/bin/flr-ctl"
    ) >/dev/null 2>&1; then
        status=0
    else
        status=$?
    fi

    if [ "${status}" -ne 0 ]; then
        fail_test "flr-ctl installed system" "exit ${status}"
    elif ! grep -qa 'Screen Reader' "${menu}"; then
        fail_test "flr-ctl installed system" "the screen reader entry is missing"
    elif grep -qa 'Install FluorineOS' "${menu}"; then
        fail_test "flr-ctl installed system" "the installer entry is offered without a live marker"
    else
        pass_test "flr-ctl hides the installer on an installed system"
    fi

    mkdir -p "${dir}/live"
    if (
        PATH="${dir}/bin:${PATH}"             HOME="${dir}/home"             XDG_STATE_HOME="${dir}/state"             FLUORINE_LIVE_MARKER="${dir}/live"             FUZZEL_MENU="${menu}"             bash "${repo_root}/bin/flr-ctl"
    ) >/dev/null 2>&1; then
        status=0
    else
        status=$?
    fi

    if [ "${status}" -ne 0 ]; then
        fail_test "flr-ctl live medium" "exit ${status}"
    elif ! grep -qa 'Install FluorineOS' "${menu}"; then
        fail_test "flr-ctl live medium" "the installer entry is missing on the live medium"
    else
        pass_test "flr-ctl offers the installer on the live medium"
    fi
}

test_osd_keyboard_backlight() {
    local dir output rc

    dir=$(new_case osd-kbd)
    mkdir -p "${dir}/leds/tpacpi::kbd_backlight"

    stub "${dir}/bin/brightnessctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${BRIGHTNESSCTL_LOG:?}"
case "$*" in
    *-m*) printf 'tpacpi::kbd_backlight,leds,2,40%%\n' ;;
esac
STUB
    stub "${dir}/bin/notify-send" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${NOTIFY_LOG:?}"
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            FLR_LEDS_ROOT="${dir}/leds" \
            BRIGHTNESSCTL_LOG="${dir}/brightnessctl.log" \
            NOTIFY_LOG="${dir}/notify.log" \
            bash "${repo_root}/bin/flr-osd" kbd up 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-osd kbd up" "exit ${rc}: ${output}"
    elif ! grep -q -- '-d tpacpi::kbd_backlight' "${dir}/brightnessctl.log"; then
        fail_test "flr-osd kbd up" "the discovered device was not used"
    elif ! grep -qa 'Keyboard' "${dir}/notify.log"; then
        fail_test "flr-osd kbd up" "no confirmation card was sent"
    else
        pass_test "flr-osd changes the discovered keyboard backlight"
    fi

    # A machine without a backlit keyboard must fail for the keybinding, which
    # discards the error, instead of writing to an unrelated LED.
    rm -rf "${dir}/leds"
    mkdir -p "${dir}/leds"
    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            FLR_LEDS_ROOT="${dir}/leds" \
            BRIGHTNESSCTL_LOG="${dir}/brightnessctl.log" \
            NOTIFY_LOG="${dir}/notify.log" \
            bash "${repo_root}/bin/flr-osd" kbd up 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-osd kbd without device" "exit 0 without a backlight"
    elif ! printf '%s' "${output}" | grep -qa 'no keyboard backlight'; then
        fail_test "flr-osd kbd without device" "missing message: ${output}"
    else
        pass_test "flr-osd reports a missing keyboard backlight"
    fi
}

# The keybind menu must not print Hyprland's dispatcher names. A bind the script
# does not know is still listed under its own name rather than dropped.
test_keys_readable_labels() {
    local dir rows
    dir=$(new_case keys-labels)

    stub "${dir}/bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
cat <<'JSON'
[{"modmask":64,"key":"Q","dispatcher":"killactive","arg":""},
 {"modmask":64,"key":"Return","dispatcher":"exec","arg":"kitty"},
 {"modmask":64,"key":"F","dispatcher":"fullscreen","arg":""},
 {"modmask":64,"key":"z","dispatcher":"sendshortcut","arg":"x"}]
JSON
STUB

    stub "${dir}/bin/fuzzel" <<'STUB'
#!/usr/bin/env bash
cat >"${FUZZEL_LOG}"
exit 1
STUB

    PATH="${dir}/bin:${PATH}" \
        FUZZEL_LOG="${dir}/rows" \
        HYPRLAND_INSTANCE_SIGNATURE=test \
        bash "${repo_root}/bin/flr-keys" >/dev/null 2>&1 || true

    rows=$(cat "${dir}/rows" 2>/dev/null || true)

    if ! printf '%s' "${rows}" | grep -qa 'close this window'; then
        fail_test "flr-keys labels" "killactive was not described: ${rows}"
    elif ! printf '%s' "${rows}" | grep -qa 'run kitty'; then
        fail_test "flr-keys labels" "exec was not described: ${rows}"
    elif ! printf '%s' "${rows}" | grep -qa 'toggle fullscreen'; then
        fail_test "flr-keys labels" "fullscreen was not described: ${rows}"
    elif printf '%s' "${rows}" | grep -qa 'killactive'; then
        fail_test "flr-keys labels" "the raw dispatcher name is still printed"
    elif ! printf '%s' "${rows}" | grep -qa 'sendshortcut'; then
        fail_test "flr-keys labels" "an unknown dispatcher was dropped"
    else
        pass_test "flr-keys describes dispatchers and keeps unknown ones"
    fi
}

# The live medium is the only session where the installer matters, so it gets the
# install hint instead of the cheat sheet, and the cheat sheet must not run there.
test_onboard_live() {
    local dir output rc marker
    dir=$(new_case onboard-live)
    marker="${dir}/state/fluorine/onboarded"
    mkdir -p "${dir}/live"

    stub "${dir}/bin/notify-send" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${NOTIFY_LOG}"
STUB

    stub "${dir}/bin/flr-keys" <<'STUB'
#!/usr/bin/env bash
touch "${KEYS_CALLED}"
exit 0
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            FLR_LIVE_MARKER="${dir}/live" \
            NOTIFY_LOG="${dir}/notify.log" \
            KEYS_CALLED="${dir}/keys-called" \
            bash "${repo_root}/bin/flr-onboard" 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-onboard live hint" "exit ${rc}: ${output}"
    elif ! grep -qa 'Install FluorineOS' "${dir}/notify.log" 2>/dev/null; then
        fail_test "flr-onboard live hint" "the install hint was not shown"
    elif [ -e "${dir}/keys-called" ]; then
        fail_test "flr-onboard live hint" "the cheat sheet opened on the live medium"
    elif [ ! -e "${marker}" ]; then
        fail_test "flr-onboard live hint" "the onboarded marker was not written"
    else
        pass_test "flr-onboard names the installer on the live medium"
    fi
}

# The installer's layout choice lives in /etc/default/keyboard; the session has
# to push it into Hyprland instead of silently typing US.
test_config_check() {
    local dir cfg before after first second rc output
    dir=$(new_case config-check)
    cfg="${dir}/xdg/fluorine/config.lua"
    mkdir -p "${dir}/xdg/fluorine"

    cat >"${cfg}" <<'EOF'
-- A hand-written note that must survive a check.
gaps_in = 8
border_size = 9
tap_to_click = 1
reduce_motion = 2
custom_note = keep me
EOF

    before=$(cksum "${cfg}")
    if output=$(
        HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
            bash "${repo_root}/bin/flr-config" check 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi
    after=$(cksum "${cfg}")

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-config check rejects invalid values" "exit 0: ${output}"
    elif ! grep -q 'border_size = 9' <<<"${output}" ||
        ! grep -q 'reduce_motion = 2' <<<"${output}"; then
        fail_test "flr-config check rejects invalid values" "missing detail: ${output}"
    elif ! grep -q 'custom_note is not a recognized key' <<<"${output}"; then
        fail_test "flr-config check reports unknown keys" "${output}"
    elif [ "${before}" != "${after}" ]; then
        fail_test "flr-config check is read-only" "the file changed"
    else
        pass_test "flr-config check reports invalid and unknown entries read-only"
    fi

    first=$(HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
        bash "${repo_root}/bin/flr-config" check 2>&1 || true)
    second=$(HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
        bash "${repo_root}/bin/flr-config" check 2>&1 || true)
    if [ "${first}" = "${second}" ]; then
        pass_test "flr-config check is repeatable"
    else
        fail_test "flr-config check is repeatable" "output differed between runs"
    fi

    cat >"${cfg}" <<'EOF'
-- valid configuration with a user note
gaps_in = 8
gaps_out = 6
border_size = 2
idle_lock = 0
tap_to_click = 1
natural_scroll = 0
disable_while_typing = 0
pointer_speed = -0.5
repeat_rate = 25
repeat_delay = 600
reduce_motion = 1
EOF

    if output=$(
        HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
            bash "${repo_root}/bin/flr-config" check 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi
    if [ "${rc}" -ne 0 ] || ! grep -q 'configuration is valid' <<<"${output}"; then
        fail_test "flr-config check accepts a valid configuration" "exit ${rc}: ${output}"
    else
        pass_test "flr-config check accepts a valid configuration"
    fi

    printf 'custom_note = keep me\n' >>"${cfg}"

    if output=$(
        HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
            bash "${repo_root}/bin/flr-config" set gaps_in 10 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi
    if [ "${rc}" -ne 0 ] || ! grep -qx 'gaps_in = 10' "${cfg}" ||
        ! grep -qx 'custom_note = keep me' "${cfg}" ||
        ! grep -qx -- '-- valid configuration with a user note' "${cfg}"; then
        fail_test "flr-config set preserves custom content" "exit ${rc}: ${output}"
    else
        pass_test "flr-config set preserves comments and unknown keys"
    fi

    cat >"${cfg}" <<'EOF'
-- Configuration written before reduce_motion existed.
gaps_in = 4
gaps_out = 6
border_size = 2
idle_lock = 600
tap_to_click = 1
natural_scroll = 1
disable_while_typing = 1
pointer_speed = 0
repeat_rate = 25
repeat_delay = 600
EOF

    if output=$(
        HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
            bash "${repo_root}/bin/flr-config" status 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi
    if [ "${rc}" -ne 0 ] || ! grep -qx 'reduce_motion = 0' <<<"${output}"; then
        fail_test "flr-config applies defaults to an older file" "exit ${rc}: ${output}"
    elif ! HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
        bash "${repo_root}/bin/flr-config" check 2>&1 |
        grep -q 'reduce_motion has no entry'; then
        fail_test "flr-config reports a missing new key" "no note for reduce_motion"
    else
        pass_test "flr-config keeps older files valid with new defaults"
    fi

    rm -f "${cfg}"
    if output=$(
        HOME="${dir}/home" XDG_CONFIG_HOME="${dir}/xdg" \
            bash "${repo_root}/bin/flr-config" check 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi
    if [ "${rc}" -ne 0 ] || ! grep -q 'does not exist' <<<"${output}"; then
        fail_test "flr-config check handles a missing file" "exit ${rc}: ${output}"
    else
        pass_test "flr-config check handles a missing configuration file"
    fi
}

test_config_keyboard() {
    local dir log
    dir=$(new_case config-keyboard)
    log="${dir}/hyprctl.log"

    stub "${dir}/bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${HYPRCTL_LOG}"
exit 0
STUB

    printf 'XKBLAYOUT="de"\nXKBVARIANT="nodeadkeys"\nXKBOPTIONS="caps:escape"\n' \
        >"${dir}/keyboard"

    PATH="${dir}/bin:${PATH}" \
        HOME="${dir}/home" \
        XDG_CONFIG_HOME="${dir}/config" \
        XDG_STATE_HOME="${dir}/state" \
        HYPRLAND_INSTANCE_SIGNATURE=test \
        FLR_KEYBOARD_CONF="${dir}/keyboard" \
        HYPRCTL_LOG="${log}" \
        bash "${repo_root}/bin/flr-config" apply >/dev/null 2>&1 || true

    if ! grep -qa 'input:kb_layout de' "${log}" 2>/dev/null; then
        fail_test "flr-config keyboard" "the layout was not applied"
    elif ! grep -qa 'input:kb_variant nodeadkeys' "${log}" 2>/dev/null; then
        fail_test "flr-config keyboard" "the variant was not applied"
    elif ! grep -qa 'input:kb_options caps:escape' "${log}" 2>/dev/null; then
        fail_test "flr-config keyboard" "the options were not applied"
    else
        pass_test "flr-config applies the installed keyboard layout"
    fi
}

# Input state lives beside the geometry in config.lua. The panel writes it
# through flr-config, so the validation and the apply path have to be tested
# here rather than only in the GUI.
test_config_input() {
    local dir log cfg rc output
    dir=$(new_case config-input)
    log="${dir}/hyprctl.log"
    cfg="${dir}/xdg/fluorine/config.lua"

    stub "${dir}/bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${HYPRCTL_LOG}"
exit 0
STUB

    printf 'XKBLAYOUT="us"\n' >"${dir}/keyboard"

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_CONFIG_HOME="${dir}/xdg" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            FLR_KEYBOARD_CONF="${dir}/keyboard" \
            HYPRCTL_LOG="${log}" \
            bash "${repo_root}/bin/flr-config" set pointer_speed -0.5 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-config pointer speed" "exit ${rc}: ${output}"
    elif ! grep -qx 'pointer_speed = -0.5' "${cfg}" 2>/dev/null; then
        fail_test "flr-config pointer speed" "config.lua did not keep the value"
    elif ! grep -q 'input:sensitivity -0.5' "${log}" 2>/dev/null; then
        fail_test "flr-config pointer speed" "the sensitivity was not applied"
    elif ! grep -q 'input:repeat_rate 25' "${log}" 2>/dev/null; then
        fail_test "flr-config pointer speed" "the default repeat rate was not applied"
    else
        pass_test "flr-config writes and applies the pointer and repeat state"
    fi

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_CONFIG_HOME="${dir}/xdg" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            FLR_KEYBOARD_CONF="${dir}/keyboard" \
            HYPRCTL_LOG="${log}" \
            bash "${repo_root}/bin/flr-config" set repeat_rate 500 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -eq 0 ]; then
        fail_test "flr-config repeat rate range" "500 keys per second was accepted"
    elif grep -q 'repeat_rate = 500' "${cfg}" 2>/dev/null; then
        fail_test "flr-config repeat rate range" "the invalid value reached config.lua"
    else
        pass_test "flr-config rejects an out-of-range repeat rate"
    fi

    if output=$(
        env -u HYPRLAND_INSTANCE_SIGNATURE \
            PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_CONFIG_HOME="${dir}/xdg" \
            FLR_KEYBOARD_CONF="${dir}/keyboard" \
            HYPRCTL_LOG="${log}" \
            bash "${repo_root}/bin/flr-config" set repeat_delay 900 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ] || ! grep -qx 'repeat_delay = 900' "${cfg}" 2>/dev/null; then
        fail_test "flr-config input outside Hyprland" "exit ${rc}: ${output}"
    elif ! grep -q 'next session' <<<"${output}"; then
        fail_test "flr-config input outside Hyprland" "missing the deferred-apply note"
    else
        pass_test "flr-config saves input state without a running Hyprland"
    fi

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_CONFIG_HOME="${dir}/xdg" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            FLR_KEYBOARD_CONF="${dir}/keyboard" \
            HYPRCTL_LOG="${log}" \
            bash "${repo_root}/bin/flr-config" set reduce_motion 1 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ] || ! grep -qx 'reduce_motion = 1' "${cfg}" 2>/dev/null; then
        fail_test "flr-config reduce motion" "exit ${rc}: ${output}"
    elif ! grep -q 'animations:enabled 0' "${log}" 2>/dev/null; then
        fail_test "flr-config reduce motion" "animations were not disabled"
    else
        pass_test "flr-config stores reduce motion and disables animations"
    fi

    if PATH="${dir}/bin:${PATH}" \
        HOME="${dir}/home" \
        XDG_CONFIG_HOME="${dir}/xdg" \
        HYPRLAND_INSTANCE_SIGNATURE=test \
        FLR_KEYBOARD_CONF="${dir}/keyboard" \
        HYPRCTL_LOG="${log}" \
        bash "${repo_root}/bin/flr-config" set reduce_motion 2 >/dev/null 2>&1; then
        fail_test "flr-config reduce motion range" "2 was accepted"
    else
        pass_test "flr-config rejects a non-boolean reduce_motion"
    fi
}

# Reduce motion must reach every animated surface, not just the compositor.
# This checks the GTK settings files and the SwayNC slide together, and that
# turning the preference back off restores the shipped timings.
test_config_motion() {
    local dir log cfg gtk3 gtk4 swaync rc output
    dir=$(new_case config-motion)
    log="${dir}/hyprctl.log"
    cfg="${dir}/xdg/fluorine/config.lua"
    gtk3="${dir}/xdg/gtk-3.0/settings.ini"
    gtk4="${dir}/xdg/gtk-4.0/settings.ini"
    swaync="${dir}/xdg/swaync/config.json"

    mkdir -p "${dir}/xdg/gtk-3.0" "${dir}/xdg/gtk-4.0" "${dir}/xdg/swaync"
    printf '[Settings]\ngtk-enable-animations=true\ngtk-theme-name=Adwaita-dark\n' >"${gtk3}"
    printf '[Settings]\ngtk-enable-animations=true\ngtk-theme-name=Adwaita\n' >"${gtk4}"
    printf '{\n    "transition-time": 150,\n    "positionX": "right"\n}\n' >"${swaync}"
    printf 'XKBLAYOUT="us"\n' >"${dir}/keyboard"

    stub "${dir}/bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${HYPRCTL_LOG}"
exit 0
STUB

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_CONFIG_HOME="${dir}/xdg" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            FLR_KEYBOARD_CONF="${dir}/keyboard" \
            HYPRCTL_LOG="${log}" \
            bash "${repo_root}/bin/flr-config" set reduce_motion 1 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-config reduce motion everywhere" "exit ${rc}: ${output}"
    elif ! grep -qx 'gtk-enable-animations=false' "${gtk3}" ||
        ! grep -qx 'gtk-enable-animations=false' "${gtk4}"; then
        fail_test "flr-config reduce motion everywhere" "GTK animations were not disabled"
    elif ! grep -q '"transition-time": 0' "${swaync}" ||
        ! grep -q '"positionX": "right"' "${swaync}"; then
        fail_test "flr-config reduce motion everywhere" "SwayNC motion was not reduced in place"
    elif ! grep -q 'animations:enabled 0' "${log}"; then
        fail_test "flr-config reduce motion everywhere" "Hyprland animations were not disabled"
    else
        pass_test "flr-config applies reduce motion to Hyprland, GTK, and SwayNC"
    fi

    if output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_CONFIG_HOME="${dir}/xdg" \
            HYPRLAND_INSTANCE_SIGNATURE=test \
            FLR_KEYBOARD_CONF="${dir}/keyboard" \
            HYPRCTL_LOG="${log}" \
            bash "${repo_root}/bin/flr-config" set reduce_motion 0 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-config restore motion" "exit ${rc}: ${output}"
    elif ! grep -qx 'gtk-enable-animations=true' "${gtk3}" ||
        ! grep -qx 'gtk-enable-animations=true' "${gtk4}" ||
        ! grep -q '"transition-time": 150' "${swaync}"; then
        fail_test "flr-config restore motion" "the shipped timings were not restored"
    else
        pass_test "flr-config restores the shipped motion timings"
    fi
}

# A packaged default and a user copy are different files. The comparison has
# to report drift, produce diffs, and stage .new copies without ever replacing
# the original.
test_config_defaults() {
    local dir defaults user output rc
    dir=$(new_case config-defaults)
    defaults="${dir}/skel"
    user="${dir}/xdg"

    mkdir -p "${defaults}/hypr" "${defaults}/waybar" "${user}/hypr"
    printf 'shipped-v2\n' >"${defaults}/hypr/hyprland.lua"
    printf '%s\n' '-- user layer' >"${defaults}/hypr/local.lua"
    printf '{ "layer": "top" }\n' >"${defaults}/waybar/config.jsonc"
    printf 'shipped-v1\n' >"${user}/hypr/hyprland.lua"

    if output=$(
        FLR_DEFAULT_ROOT="${defaults}" XDG_CONFIG_HOME="${user}" \
            bash "${repo_root}/bin/flr-config" defaults 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-config defaults status" "exit ${rc}: ${output}"
    elif ! grep -q 'differs  hypr/hyprland.lua' <<<"${output}"; then
        fail_test "flr-config defaults status" "drift was not reported: ${output}"
    elif ! grep -q 'missing  waybar/config.jsonc' <<<"${output}"; then
        fail_test "flr-config defaults status" "the missing file was not reported"
    elif grep -q 'local.lua' <<<"${output}"; then
        fail_test "flr-config defaults status" "the user override file was compared"
    elif ! grep -q '1 default file(s) differ and 1 are missing' <<<"${output}"; then
        fail_test "flr-config defaults status" "the summary is wrong: ${output}"
    else
        pass_test "flr-config defaults reports drift and missing files"
    fi

    if output=$(
        FLR_DEFAULT_ROOT="${defaults}" XDG_CONFIG_HOME="${user}" \
            bash "${repo_root}/bin/flr-config" defaults diff hypr/hyprland.lua 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    # The packaged side is the first diff label, so its line is removed and the
    # user's line is added.
    if [ "${rc}" -ne 0 ] || ! grep -q '^-shipped-v2' <<<"${output}" ||
        ! grep -q '^+shipped-v1' <<<"${output}"; then
        fail_test "flr-config defaults diff" "exit ${rc}: ${output}"
    else
        pass_test "flr-config defaults diff shows both sides"
    fi

    if output=$(
        FLR_DEFAULT_ROOT="${defaults}" XDG_CONFIG_HOME="${user}" \
            bash "${repo_root}/bin/flr-config" defaults new 2>&1
    ); then
        rc=0
    else
        rc=$?
    fi

    if [ "${rc}" -ne 0 ]; then
        fail_test "flr-config defaults new" "exit ${rc}: ${output}"
    elif [ "$(cat "${user}/hypr/hyprland.lua")" != "shipped-v1" ]; then
        fail_test "flr-config defaults new" "the original was replaced"
    elif [ ! -f "${user}/hypr/hyprland.lua.new" ] ||
        [ "$(cat "${user}/hypr/hyprland.lua.new")" != "shipped-v2" ]; then
        fail_test "flr-config defaults new" ".new was not staged"
    elif [ ! -f "${user}/waybar/config.jsonc.new" ]; then
        fail_test "flr-config defaults new" "the missing file was not staged"
    else
        pass_test "flr-config defaults new stages copies and keeps the originals"
    fi

    printf 'user-edit\n' >"${user}/hypr/hyprland.lua.new"
    FLR_DEFAULT_ROOT="${defaults}" XDG_CONFIG_HOME="${user}" \
        bash "${repo_root}/bin/flr-config" defaults new >/dev/null 2>&1 || true
    if [ "$(cat "${user}/hypr/hyprland.lua.new")" != "user-edit" ]; then
        fail_test "flr-config defaults new" "an existing .new was overwritten"
    else
        pass_test "flr-config defaults new leaves an existing .new alone"
    fi

    if FLR_DEFAULT_ROOT="${defaults}" XDG_CONFIG_HOME="${user}" \
        bash "${repo_root}/bin/flr-config" defaults diff ../escape >/dev/null 2>&1; then
        fail_test "flr-config defaults path guard" "a traversal path was accepted"
    else
        pass_test "flr-config defaults rejects a traversal path"
    fi
}

# flr-doctor is the first thing a bug report runs through, so its safety
# properties are tested rather than asserted: the export must be redacted and
# private, the report must not mutate anything, and a failed unit must appear.
test_doctor_export_is_redacted() {
    local dir report mode host
    dir=$(new_case doctor-export)
    report="${dir}/report.txt"
    host="$(uname -n)"

    PATH="${dir}/bin:${PATH}" \
        USER=alice \
        HOME="${dir}/home" \
        XDG_STATE_HOME="${dir}/state" \
        HYPRLAND_INSTANCE_SIGNATURE=0123456789abcdef0123456789abcdef \
        bash "${repo_root}/bin/flr-doctor" --offline --export "${report}" \
        >"${dir}/stdout.txt" 2>&1 || true

    if [[ ! -f "${report}" ]]; then
        fail_test "flr-doctor export" "no report was written"
        return
    fi

    mode=$(stat -c '%a' "${report}")
    if [[ "${mode}" != "600" ]]; then
        fail_test "flr-doctor export" "mode is ${mode}, expected 600"
    elif grep -qF 'alice' "${report}"; then
        fail_test "flr-doctor export" "the account name survived redaction"
    elif grep -qF "${host}" "${report}"; then
        fail_test "flr-doctor export" "the hostname survived redaction"
    elif ! grep -qF '<host>' "${report}"; then
        fail_test "flr-doctor export" "no redaction marker in the report"
    else
        pass_test "flr-doctor export is redacted and mode 600"
    fi
}

test_doctor_reports_generated_os_version() {
    local dir output expected_version
    dir=$(new_case doctor-version)
    expected_version=$(bash -c '. /etc/os-release; printf "%s" "${VERSION_ID:-${VERSION:-unknown}}"')

    output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            bash "${repo_root}/bin/flr-doctor" --offline 2>&1 || true
    )

    if ! grep -Fqx "FluorineOS diagnostics ${expected_version}" <<<"${output}"; then
        fail_test "flr-doctor OS version" "the report does not use /etc/os-release VERSION_ID"
    else
        pass_test "flr-doctor reports the generated OS version"
    fi
}

test_desktop_configs_do_not_pin_os_version() {
    local kitty hyprland
    kitty="${repo_root}/skel/.config/kitty/kitty.conf"
    hyprland="${repo_root}/skel/.config/hypr/hyprland.lua"

    if grep -Eq '^# FluorineOS [0-9]+\.[0-9]+\.[0-9]+' "${kitty}" ||
        grep -Eq '^-- FluorineOS [0-9]+\.[0-9]+\.[0-9]+' "${hyprland}"; then
        fail_test "desktop OS version literals" "a shipped config contains a pinned FluorineOS version"
    else
        pass_test "desktop configs do not pin the FluorineOS version"
    fi
}

test_flr_record_capture_modes() {
    local dir output rc
    dir=$(new_case record)

    stub "${dir}/bin/slurp" <<'STUB'
#!/usr/bin/env bash
printf '10,20 640x480\n'
STUB

    stub "${dir}/bin/wf-recorder" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${WF_RECORDER_ARGS:?}"
STUB

    output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            WF_RECORDER_ARGS="${dir}/full.args" \
            bash "${repo_root}/bin/flr-record" --full 2>&1
    ) || rc=$?

    if [[ "${rc:-0}" -ne 0 ]]; then
        fail_test "flr-record full-screen mode" "exit ${rc}: ${output}"
    elif grep -qx -- '-g' "${dir}/full.args"; then
        fail_test "flr-record full-screen mode" "full-screen recording requested a region"
    elif ! grep -Fq "${dir}/home/Videos/Recordings/fluorine-" "${dir}/full.args"; then
        fail_test "flr-record full-screen mode" "the recording output path is missing"
    else
        pass_test "flr-record full-screen mode"
    fi

    rc=0
    output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            WF_RECORDER_ARGS="${dir}/region.args" \
            bash "${repo_root}/bin/flr-record" 2>&1
    ) || rc=$?

    if [[ "${rc}" -ne 0 ]]; then
        fail_test "flr-record region mode" "exit ${rc}: ${output}"
    elif ! grep -Fqx '10,20 640x480' "${dir}/region.args"; then
        fail_test "flr-record region mode" "the selected geometry was not passed to wf-recorder"
    else
        pass_test "flr-record region mode"
    fi

    stub "${dir}/bin/slurp" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB

    rc=0
    output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            WF_RECORDER_ARGS="${dir}/cancel.args" \
            bash "${repo_root}/bin/flr-record" 2>&1
    ) || rc=$?

    if [[ "${rc}" -ne 1 ]]; then
        fail_test "flr-record cancelled region" "exit ${rc}, expected 1: ${output}"
    elif [[ -e "${dir}/cancel.args" ]]; then
        fail_test "flr-record cancelled region" "wf-recorder started after slurp was cancelled"
    elif ! grep -Fq 'region selection cancelled' <<<"${output}"; then
        fail_test "flr-record cancelled region" "the cancellation reason was not reported"
    else
        pass_test "flr-record cancelled region"
    fi
}

test_desktop_feature_defaults() {
    local hyprland kitty hyprlock control
    hyprland="${repo_root}/skel/.config/hypr/hyprland.lua"
    kitty="${repo_root}/skel/.config/kitty/kitty.conf"
    hyprlock="${repo_root}/skel/.config/hypr/hyprlock.conf"
    control="${repo_root}/bin/flr-control"

    if grep -Fq 'enable-fcitx5' "${hyprland}" &&
        grep -Fq 'fcitx5 -d' "${hyprland}" &&
        grep -Fq 'GTK_IM_MODULE' "${hyprland}" &&
        grep -Fq 'XMODIFIERS' "${hyprland}"; then
        pass_test "Fcitx5 is opt-in and exports input-method variables"
    else
        fail_test "Fcitx5 opt-in" "the flag or required environment setup is missing"
    fi

    if grep -Fq 'hl.env("MOZ_ENABLE_WAYLAND", "1")' "${hyprland}"; then
        pass_test "Firefox uses the native Wayland backend"
    else
        fail_test "Firefox Wayland backend" "MOZ_ENABLE_WAYLAND is not enabled"
    fi

    if grep -Fq 'clipman restore' "${hyprland}" &&
        grep -Fq 'wl-paste -t text --watch clipman store' "${hyprland}" &&
        grep -Fq 'wl-paste --watch cliphist store' "${hyprland}"; then
        pass_test "clipboard text persists while cliphist retains image history"
    else
        fail_test "clipboard persistence" "clipman restore/store or cliphist watcher is missing"
    fi

    if grep -Eq '^confirm_os_window_close[[:space:]]+1$' "${kitty}"; then
        pass_test "Kitty confirms closing non-empty windows"
    else
        fail_test "Kitty close confirmation" "confirm_os_window_close is not enabled"
    fi

    if grep -Fq '/BAT*/capacity' "${hyprlock}" &&
        ! grep -Fq 'BAT0' "${hyprlock}" &&
        grep -Fq 'upower' "${control}" &&
        ! grep -Fq 'battery_BAT0' "${control}" &&
        grep -Fq 'No battery' "${control}"; then
        pass_test "battery displays discover devices and handle battery-free systems"
    else
        fail_test "battery discovery" "a fixed BAT0 path remains or no-battery state is missing"
    fi

    if grep -Fq 'flr-record' "${hyprland}"; then
        pass_test "screen recording has a compositor shortcut"
    else
        fail_test "screen recording shortcut" "the session keybinding is missing"
    fi
}

test_doctor_is_read_only() {
    local dir log files
    dir=$(new_case doctor-readonly)
    log="${dir}/systemctl.log"

    stub "${dir}/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${SYSTEMCTL_LOG}"
exit 1
STUB

    PATH="${dir}/bin:${PATH}" \
        HOME="${dir}/home" \
        XDG_STATE_HOME="${dir}/state" \
        SYSTEMCTL_LOG="${log}" \
        bash "${repo_root}/bin/flr-doctor" --offline >/dev/null 2>&1 || true

    files=$(find "${dir}/home" -type f 2>/dev/null | wc -l)
    if grep -Eq '(^| )(start|stop|restart|reload|enable|disable|mask|set-default)( |$)' \
        "${log}" 2>/dev/null; then
        fail_test "flr-doctor read-only" "systemctl was asked to change state"
    elif [[ "${files}" -ne 0 ]]; then
        fail_test "flr-doctor read-only" "${files} file(s) appeared in HOME"
    else
        pass_test "flr-doctor changes no unit state and writes nothing without --export"
    fi
}

test_doctor_reports_failed_units() {
    local dir output
    dir=$(new_case doctor-failed)

    stub "${dir}/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
    *--failed*--user* | *--user*--failed*)
        printf 'app-org.example.service loaded failed failed Example
'
        exit 0
        ;;
    *--failed*)
        printf 'sshd.service loaded failed failed OpenSSH server
'
        exit 0
        ;;
esac
exit 1
STUB

    output=$(
        PATH="${dir}/bin:${PATH}" \
            HOME="${dir}/home" \
            XDG_STATE_HOME="${dir}/state" \
            bash "${repo_root}/bin/flr-doctor" --offline 2>&1 || true
    )

    if ! printf '%s\n' "${output}" | grep -q 'sshd.service'; then
        fail_test "flr-doctor failed units" "the failed system unit was not named"
    elif ! printf '%s\n' "${output}" | grep -q '\[WARN\] Failed system units'; then
        fail_test "flr-doctor failed units" "no warning tag for the failed unit"
    elif ! printf '%s\n' "${output}" | grep -q 'app-org.example.service'; then
        fail_test "flr-doctor failed units" "the failed user unit was not named"
    else
        pass_test "flr-doctor names failed system and user units"
    fi
}

test_doctor_refuses_overwrite() {
    local dir report rc
    dir=$(new_case doctor-overwrite)
    report="${dir}/report.txt"
    printf 'keep me\n' >"${report}"

    PATH="${dir}/bin:${PATH}" \
        HOME="${dir}/home" \
        XDG_STATE_HOME="${dir}/state" \
        bash "${repo_root}/bin/flr-doctor" --offline --export "${report}" \
        >/dev/null 2>&1 || rc=$?

    if [[ "${rc:-0}" -ne 3 ]]; then
        fail_test "flr-doctor overwrite" "exit was ${rc:-0}, expected 3"
    elif [[ "$(cat "${report}")" != "keep me" ]]; then
        fail_test "flr-doctor overwrite" "the existing file was modified"
    else
        pass_test "flr-doctor refuses to overwrite an existing export"
    fi
}

# A theme switch has to reach every surface, not only GTK and the terminal.
# Fuzzel, hyprlock, the Hyprland border, and the Qt palette read literal
# colours, and the bar and the notification centre import the token layer.
# The fixture themes use colours no shipped surface already has, so a surface
# that was not rewritten keeps its old value and the check fails.
test_waybar_poll_budget() {
    local dir config rc output polls_per_day
    dir=$(new_case waybar-budget)
    config="${repo_root}/skel/.config/waybar/config.jsonc"

    # Two modules used to poll every 10 and every 30 seconds, and each poll
    # costs six and three process spawns. Only a user action changes either
    # value, and both commands already know when that happens.
    if ! grep -q '"interval": 300' "${config}"; then
        fail_test "Waybar poll budget" "the modules still poll at the old cadence"
        return
    fi

    for module in custom/mode custom/power; do
        if ! awk -v name="\"${module}\": {" '$0 ~ name {found=1} found && /"interval"/ {print; exit}' \
            "${config}" | grep -q '300'; then
            fail_test "Waybar poll budget" "${module} does not poll on the slow timer"
            return
        fi
    done

    if ! awk '/"custom\/power": \{/,/\}/' "${config}" | grep -q '"signal": 11'; then
        fail_test "Waybar poll budget" "the PWR module has no signal to refresh on"
        return
    fi

    if ! awk '/"custom\/mode": \{/,/\}/' "${config}" | grep -q '"signal": 10'; then
        fail_test "Waybar poll budget" "the mode module lost its signal"
        return
    fi

    if ! grep -q -- '-RTMIN+11 -x waybar' "${repo_root}/bin/flr-power"; then
        fail_test "Waybar poll budget" "flr-power does not signal Waybar after a change"
        return
    fi

    stub "${dir}/bin/powerprofilesctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
    get) printf 'balanced\n' ;;
    set) printf '%s\n' "${2:-}" >"${PROFILE_LOG:?}" ;;
    *) exit 2 ;;
esac
STUB

    stub "${dir}/bin/pkill" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >"${PKILL_LOG:?}"
STUB

    rc=0
    output=$(
        PATH="${dir}/bin:${PATH}" \
            PROFILE_LOG="${dir}/profile" \
            PKILL_LOG="${dir}/pkill" \
            bash "${repo_root}/bin/flr-power" cycle 2>&1
    ) || rc=$?

    if [ "${rc}" -ne 0 ]; then
        fail_test "Waybar poll budget" "cycle exited ${rc}: ${output}"
    elif [ "$(cat "${dir}/profile")" != "performance" ]; then
        fail_test "Waybar poll budget" "cycle did not set the next profile"
    elif [ "$(cat "${dir}/pkill" 2>/dev/null)" != "-RTMIN+11 -x waybar" ]; then
        fail_test "Waybar poll budget" "cycle did not signal Waybar for the PWR module"
    elif [ "${output}" != "PWR PERF" ]; then
        fail_test "Waybar poll budget" "cycle printed '${output}'"
    else
        # 86,400 seconds a day, two modules on the slow timer.
        polls_per_day=$(( 2 * (86400 / 300) ))
        pass_test "Waybar polls ${polls_per_day} times a day and refreshes the PWR module on change"
    fi
}

test_theme_propagation() {
    local dir config themes rc output
    dir=$(new_case theme)
    config="${dir}/config"
    themes="${dir}/home/.local/share/fluorineos/themes"

    mkdir -p "${themes}/fixture" "${themes}/second"
    printf '{"version":1}\n' >"${themes}/fixture/meta.json"
    printf '{"version":1}\n' >"${themes}/second/meta.json"
    cat >"${themes}/fixture/tokens.json" <<'JSON'
{
  "version": 1,
  "color": {
    "canvas": "#101010",
    "carbon": "#202020",
    "hairline": "#303030",
    "accent": "#aabbcc",
    "accent_ink": "#000000",
    "moss": "#404040",
    "text": "#d0d0d0",
    "muted": "#909090",
    "success": "#3fb950",
    "warning": "#d29922",
    "error": "#f85149"
  }
}
JSON
    cat >"${themes}/second/tokens.json" <<'JSON'
{
  "version": 1,
  "color": {
    "canvas": "#050505",
    "carbon": "#151515",
    "hairline": "#252525",
    "accent": "#33cc99",
    "accent_ink": "#000000",
    "moss": "#223322",
    "text": "#cccccc",
    "muted": "#808080",
    "success": "#3fb950",
    "warning": "#d29922",
    "error": "#f85149"
  }
}
JSON
    printf '@define-color flr_canvas #101010;\n' >"${themes}/fixture/tokens.css"
    printf '@define-color flr_canvas #050505;\n' >"${themes}/second/tokens.css"

    mkdir -p "${config}"
    cp -a "${repo_root}/skel/.config/." "${config}/"

    # fluorine-artwork installs the Qt palette settings, so the fixture writes
    # the shipped two keys itself rather than depending on that checkout.
    mkdir -p "${config}/qt6ct"
    cat >"${config}/qt6ct/qt6ct.conf" <<'INI'
[Appearance]
color_scheme_path=/usr/share/fluorineos/qt/colors/fluorine.conf
style=Fusion
INI

    rc=0
    output=$(HOME="${dir}/home" XDG_CONFIG_HOME="${config}" \
        XDG_STATE_HOME="${dir}/state" \
        bash "${repo_root}/bin/flr-theme" set fixture 2>&1) || rc=$?

    if [ "${rc}" -ne 0 ]; then
        fail_test "theme propagation" "exit ${rc}: ${output}"
        return
    fi

    if ! grep -q 'flr_canvas #101010' "${config}/fluorine/tokens.css"; then
        fail_test "theme propagation" "the GTK token layer was not replaced"
    elif [[ "$(head -n 1 "${config}/waybar/style.css")" != '@import url("../fluorine/tokens.css");' ]]; then
        fail_test "theme propagation" "the Waybar stylesheet lost its token import"
    elif [[ "$(head -n 1 "${config}/swaync/style.css")" != '@import url("../fluorine/tokens.css");' ]]; then
        fail_test "theme propagation" "the SwayNC stylesheet lost its token import"
    elif ! grep -q '^background=#202020ff$' "${config}/fuzzel/fuzzel.ini"; then
        fail_test "theme propagation" "Fuzzel kept the old background"
    elif ! grep -q '^border=#303030ff$' "${config}/fuzzel/fuzzel.ini"; then
        fail_test "theme propagation" "Fuzzel kept the old border"
    elif ! grep -q '^line-height=24$' "${config}/fuzzel/fuzzel.ini"; then
        fail_test "theme propagation" "Fuzzel lost the shipped line height"
    elif ! grep -q 'inner_color = rgba(202020ff)' "${config}/hypr/hyprlock.conf"; then
        fail_test "theme propagation" "hyprlock kept the old input colour"
    elif ! grep -q 'check_color = rgba(aabbccff)' "${config}/hypr/hyprlock.conf"; then
        fail_test "theme propagation" "hyprlock kept the old check colour"
    elif ! grep -q '^    color = rgba(101010ff)$' "${config}/hypr/hyprlock.conf"; then
        fail_test "theme propagation" "hyprlock lost the canvas background"
    elif ! grep -q 'active_border   = { colors = { "rgba(aabbccff)" } }' \
        "${config}/hypr/hyprland.lua"; then
        fail_test "theme propagation" "the compositor border kept the old accent"
    elif ! grep -qx 'background #101010' "${config}/kitty/kitty.conf"; then
        fail_test "theme propagation" "Kitty kept the old background"
    elif [ ! -f "${config}/fluorineos/qt/fixture.conf" ]; then
        fail_test "theme propagation" "no Qt colour scheme was generated"
    elif ! grep -q '^active_colors=#ffd0d0d0, #ff202020, #ff303030,' \
        "${config}/fluorineos/qt/fixture.conf"; then
        fail_test "theme propagation" "the Qt palette roles are in the wrong order"
    elif ! grep -q ', #ff404040, #ffd0d0d0, #ffaabbcc, #ffaabbcc,' \
        "${config}/fluorineos/qt/fixture.conf"; then
        fail_test "theme propagation" "the Qt highlight and link roles are wrong"
    elif ! grep -q '^disabled_colors=#ff909090, #ff202020,' \
        "${config}/fluorineos/qt/fixture.conf"; then
        fail_test "theme propagation" "the disabled Qt roles are not muted"
    elif ! grep -q "^color_scheme_path=${config}/fluorineos/qt/fixture.conf$" \
        "${config}/qt6ct/qt6ct.conf"; then
        fail_test "theme propagation" "qt6ct does not point at the generated scheme"
    elif ! grep -q '^style=Fusion$' "${config}/qt6ct/qt6ct.conf"; then
        fail_test "theme propagation" "qt6ct lost the user's style setting"
    else
        pass_test "a theme reaches GTK, Waybar, SwayNC, Fuzzel, hyprlock, Hyprland, Kitty and Qt"
    fi

    # Applying the same theme again must not grow the files.
    HOME="${dir}/home" XDG_CONFIG_HOME="${config}" \
        XDG_STATE_HOME="${dir}/state" \
        bash "${repo_root}/bin/flr-theme" set fixture >/dev/null 2>&1 || true

    # A second theme must replace every value the first one wrote.
    HOME="${dir}/home" XDG_CONFIG_HOME="${config}" \
        XDG_STATE_HOME="${dir}/state" \
        bash "${repo_root}/bin/flr-theme" set second >/dev/null 2>&1 || true

    if [ "$(grep -c 'fluorine/tokens.css' "${config}/waybar/style.css")" -ne 1 ]; then
        fail_test "theme propagation idempotency" "the Waybar import was duplicated"
    elif [ "$(grep -c '^background=' "${config}/fuzzel/fuzzel.ini")" -ne 1 ]; then
        fail_test "theme propagation idempotency" "Fuzzel gained a second background key"
    elif ! grep -q '^background=#151515ff$' "${config}/fuzzel/fuzzel.ini"; then
        fail_test "theme propagation switch" "Fuzzel kept the first theme's background"
    elif ! grep -q '^    color = rgba(050505ff)$' "${config}/hypr/hyprlock.conf"; then
        fail_test "theme propagation switch" "hyprlock kept the first theme's canvas"
    elif ! grep -qx 'background #050505' "${config}/kitty/kitty.conf"; then
        fail_test "theme propagation switch" "Kitty kept the first theme's background"
    else
        pass_test "a second theme replaces every surface and stays idempotent"
    fi

    # A shipped utility must not name a workstation path, a placeholder, or a
    # development checkout: this is what made Fuzzel depend on one machine.
    if grep -rqE --exclude-dir=__pycache__ 'PLACEHOLDER|freebuff|worktrees|/mnt/c/' \
        "${repo_root}/bin"; then
        fail_test "theme utilities" "a shipped utility names a development path or placeholder"
    else
        pass_test "the shipped theme utilities name no development path"
    fi
}

test_osd_keyboard_backlight
test_ctl_help_without_fuzzel
test_ctl_application_launch
test_ctl_confirmation
test_ctl_install_gate
test_power_failure
test_keys_outside_session
test_onboard_marker
test_config_keyboard
test_config_check
test_keys_readable_labels
test_onboard_live
test_update_snapshot_gate
test_update_offline
test_mode_idle_control
test_config_input
test_config_motion
test_config_defaults
test_python_helpers
test_doctor_export_is_redacted
test_doctor_reports_generated_os_version
test_desktop_configs_do_not_pin_os_version
test_flr_record_capture_modes
test_desktop_feature_defaults
test_doctor_is_read_only
test_doctor_reports_failed_units
test_doctor_refuses_overwrite
test_theme_propagation
test_waybar_poll_budget

printf '\n%d passed, %d failed\n' "${passed}" "${failed}"
[ "${failed}" -eq 0 ]
