{
  lib,
  pkgs,
  ...
}: let
  hlMonitor = rule:
    toString (pkgs.writeShellScript "kanshi-hl-monitor-${rule.output}" ''
      exec hyprctl eval ${lib.escapeShellArg "hl.monitor(${lib.generators.toLua {multiline = false;} rule})"}
    '');
  hlReset = "hyprctl reload";
  wallpaperFill = "awww-fill";
in {
  services.kanshi = {
    enable = true;
    # systemdTarget = "graphical.target"; # "hyprland-session.target";

    settings = [
      {
        profile.name = "undocked";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
          }
        ];
        profile.exec = [hlReset wallpaperFill];
      }
      {
        profile.name = "desk";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
          }
          {
            criteria = "HDMI-A-1";
            status = "enable";
          }
        ];
        profile.exec = [hlReset wallpaperFill];
      }
      {
        profile.name = "docked";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "disable";
          }
          {
            criteria = "HDMI-A-1";
            status = "enable";
          }
        ];
        profile.exec = [hlReset wallpaperFill];
      }
      {
        profile.name = "presenting";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
          }
          {
            criteria = "HDMI-A-1";
            status = "enable";
          }
        ];
        profile.exec = [
          (hlMonitor {
            output = "HDMI-A-1";
            mode = "preferred";
            position = "auto";
            scale = "auto";
          })
          (hlMonitor {
            output = "eDP-1";
            mode = "preferred";
            position = "auto";
            scale = 1;
            mirror = "HDMI-A-1";
          })
          wallpaperFill
        ];
      }
    ];
  };
}
