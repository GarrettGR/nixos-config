# Per-output brightness (stage 1): the `brightness` CLI drives whichever
# method each output supports (sysfs backlight, DDC/CI, or gamma ramps via
# wl-gammarelay-rs) for the focused output; the brightness keys call it.
# See ./home/_brightness/brightness.sh for the methods and the planned daemon.
#
#   nixos.ddc           i2c-dev + the i2c group, for hosts whose monitors
#                       answer DDC/CI; also turns on brightness.ddc in home
#   homeManager.brightness  the CLI and the gamma relay (imported by desktop)
{config, ...}: let
  userName = config.flake.user.name;
in {
  flake.modules.nixos.ddc = {pkgs, ...}: {
    hardware.i2c.enable = true;
    environment.systemPackages = [pkgs.ddcutil];
    users.users.${userName}.extraGroups = ["i2c"];
    home-manager.users.${userName}.brightness.ddc.enable = true;
  };

  flake.modules.homeManager.brightness = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.brightness;
    flag = b:
      if b
      then "1"
      else "0";
  in {
    options.brightness = {
      ddc.enable = lib.mkEnableOption "DDC/CI control of external monitors (set by nixos.ddc)";
      gamma.enable =
        lib.mkEnableOption ''
          gamma-ramp dimming (wl-gammarelay-rs) for outputs with no backlight
          or DDC. Needs GAMMA_LUT support in the display driver, which Asahi
          lacks''
        // {default = true;};
    };

    config = {
      home.packages = [
        (pkgs.writeShellApplication {
          name = "brightness";
          # hyprctl comes from PATH, so it always matches the running compositor.
          runtimeInputs = with pkgs;
            [jq brightnessctl coreutils findutils gawk util-linux systemd]
            ++ lib.optional cfg.ddc.enable ddcutil;
          text = ''
            DDC=${flag cfg.ddc.enable}
            GAMMA=${flag cfg.gamma.enable}
            ${builtins.readFile ./home/_brightness/brightness.sh}
          '';
        })
      ];

      systemd.user.services.wl-gammarelay-rs = lib.mkIf cfg.gamma.enable {
        Unit = {
          Description = "Per-output gamma relay (rs.wl-gammarelay on the session bus)";
          PartOf = [config.wayland.systemd.target];
          After = [config.wayland.systemd.target];
          ConditionEnvironment = "WAYLAND_DISPLAY";
        };
        Service = {
          Type = "dbus";
          BusName = "rs.wl-gammarelay";
          ExecStart = "${pkgs.wl-gammarelay-rs}/bin/wl-gammarelay-rs run";
          Restart = "on-failure";
        };
        Install.WantedBy = [config.wayland.systemd.target];
      };
    };
  };
}
