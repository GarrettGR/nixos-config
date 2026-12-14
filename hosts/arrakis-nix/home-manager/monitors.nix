{lib, ...}: {
  wayland.windowManager.hyprland.settings.monitor = lib.mkBefore [
    {
      output = "desc:Samsung Electric Company SAMSUNG";
      # once new cable arrives: mode = "3840x2160@60"; scale = 1.6;
      mode = "2560x1440@59.95";
      position = "1920x0";
      scale = 1;
      cm = "auto";
    }
    {
      output = "desc:Dell Inc. DELL SE2222H 622PZG3";
      mode = "1920x1080@60";
      position = "0x0";
      scale = 1;
      cm = "auto";
    }
    {
      output = "desc:Telecom Technology Centre Co. Ltd. Woieyeks-DP";
      mode = "1920x1080@60";
      position = "0x0";
      scale = 1;
      cm = "auto";
    }
  ];
}
