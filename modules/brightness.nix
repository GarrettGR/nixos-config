# Per-output brightness: lumen (its own flake input), a user daemon that
# drives each output by the best method it has (built-in backlight, DDC/CI,
# or Hyprland's per-output colour matrix) behind one D-Bus API. The
# brightness keys call `lumen up/down` for the focused output
# (_hypr/keymaps.nix).
#
#   nixos.ddc               i2c-dev with seat access to the buses, for hosts
#                           whose monitors answer DDC/CI
#   homeManager.brightness  the daemon and CLI (imported by desktop)
{inputs, ...}: let
  lumen = inputs.lumen;
in {
  flake.modules.nixos.ddc = {pkgs, ...}: {
    imports = [lumen.nixosModules.default];
    services.lumen.ddc.enable = true;
    environment.systemPackages = [pkgs.ddcutil]; # for poking at monitors by hand
  };

  flake.modules.homeManager.brightness = {
    imports = [lumen.homeModules.default];
    services.lumen.enable = true;
  };
}
