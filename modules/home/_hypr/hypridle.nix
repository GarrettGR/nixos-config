{
  config,
  lib,
  pkgs,
  ...
}: let
  # Idle dimming for every output through lumen (backlight, DDC or CTM,
  # whichever each has). lumen has no save/restore of its own, so record
  # the levels before dimming and put them back on resume. A second dim
  # without a resume in between keeps the first record (the real levels).
  idleDim = pkgs.writeShellScript "idle-dim" ''
    lumen=${lib.getExe config.services.lumen.package}
    state="''${XDG_RUNTIME_DIR:-/tmp}/lumen-idle-levels"
    # lumen levels are perceptual (backlight raw = max * level^4): 35% is
    # about raw 8 of 500 on hardin's panel, close to the old
    # `brightnessctl set 10`, and a similar visible step on external monitors.
    dim=35
    case "$1" in
      dim)
        if [ ! -s "$state" ]; then
          "$lumen" -o all get 2>/dev/null >"$state.tmp" || true
          mv "$state.tmp" "$state"
        fi
        while read -r name pct; do
          [ "$pct" -gt "$dim" ] && "$lumen" -o "$name" set "$dim" >/dev/null
        done <"$state"
        ;;
      restore)
        [ -s "$state" ] || exit 0
        while read -r name pct; do
          "$lumen" -o "$name" set "$pct" >/dev/null
        done <"$state"
        rm -f "$state"
        ;;
    esac
    exit 0
  '';
in {
  services.hypridle = {
    enable = true;
    settings = {
      general = {
        lock_cmd = "pidof hyprlock || hyprlock";
        before_sleep_cmd = "loginctl lock-session";
        after_sleep_cmd = "hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'";
      };

      listener = [
        {
          timeout = 150;
          on-timeout = "${idleDim} dim";
          on-resume = "${idleDim} restore";
        }
        {
          timeout = 150;
          on-timeout = "brightnessctl -sd rgb:kbd_backlight set 0";
          on-resume = "brightnessctl -rd rgb:kbd_backlight";
        }
        {
          timeout = 300;
          on-timeout = "loginctl lock-session";
        }
        {
          timeout = 330;
          on-timeout = "hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })'";
          on-resume = "hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'";
        }
        {
          timeout = 1800;
          on-timeout = "systemctl suspend";
        }
      ];
    };
  };
}
