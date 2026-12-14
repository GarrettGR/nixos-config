# Disk health alerting: smartd for SMART/NVMe health, plus btrfs error
# counters and scrub failures (which catch silent corruption SMART can't see).
#
# Alerts go to the desktop (systembus-notify -> Atoll's notifications), `wall`, and the journal
# (`journalctl -t disk-alert`).
#
# Device classes:
#   - Permanent drives are listed explicitly per type (custom.diskHealth.
#     {nvme,hdd}Devices) and get full monitoring + scheduled self-tests.
#     They're marked removable so a drive pulled before the config is updated
#     doesn't stop smartd from monitoring everything else; instead the boot-time
#     inventory check alerts that a listed drive is missing.
#   - Anything else present at boot (transient drives connected for a data
#     ingest) is picked up by DEVICESCAN with lighter, type-agnostic settings
#     and no self-tests. DEVICESCAN only runs when smartd starts, so a drive
#     hot-plugged later is covered after `systemctl restart smartd`.
#
# btrfs error counters persist until reset, so the daily check re-alerts until
# acknowledged with: sudo btrfs device stats -z <mountpoint>
{...}: {
  flake.modules.nixos.disk-health = {
    config,
    lib,
    pkgs,
    utils,
    ...
  }: let
    cfg = config.custom.diskHealth;

    # Shared alert sink: journal, desktop notification, wall.
    alert = pkgs.writeShellScript "disk-alert" ''
      subject=$1
      body=$2
      ${pkgs.util-linux}/bin/logger -p user.crit -t disk-alert -- "$subject: $body"
      ${pkgs.dbus}/bin/dbus-send --system / net.nuetzlich.SystemNotifications.Notify \
        "string:$subject" "string:$body" || true
      printf '%s\n\n%s\n' "$subject" "$body" | ${pkgs.util-linux}/bin/wall 2>/dev/null || true
    '';

    onFailureAlert = {onFailure = ["disk-alert-failure@%n.service"];};

    # Short self-test Sundays 02:00; long test on the 15th 03:00, clear of the
    # monthly btrfs scrub (1st of the month). A 6TB Exos long test takes ~10h.
    selfTests = "-s (S/../../7/02|L/../15/./03)";

    # Per-class smartd directives (appended to the DEFAULT line's `-a`).
    opts = {
      # -W: log at 70C, alert at 80C. -H (from -a) also covers the drive's own
      # spare / reliability / read-only / over-temperature critical warnings.
      nvme = "-d removable -W 0,70,80 ${selfTests}";

      #   -n standby,15,q  don't spin up sleeping drives (forced check after 15 skips)
      #   -o on -S on      enable offline data collection and attribute autosave
      #   -W 0,45,55       log at 45C, alert at 55C
      #   -R ID!           alert on any raw-value change: 5 reallocated sectors,
      #                    187 reported uncorrectable, 199 UDMA CRC (cabling)
      hdd = "-d removable -n standby,15,q -o on -S on -W 0,45,55 -R 5! -R 187! -R 199! ${selfTests}";

      # Transient drives: type unknown, so a temperature limit that suits both
      # (alert at 60C), ATA-only directives are ignored for NVMe. No self-tests
      # and no drive-setting changes on borrowed hardware.
      transient = "-n standby,q -W 0,50,60 -R 5! -R 199!";
    };

    mkEntries = options: map (device: {inherit device options;});
  in {
    options.custom.diskHealth = {
      nvmeDevices = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_2TB_S6B0NL0TB14354J"];
        description = "Permanently installed NVMe drives (stable /dev/disk/by-id paths).";
      };
      hddDevices = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["/dev/disk/by-id/ata-ST6000NM0115-1YZ110_ZAD38EEF"];
        description = "Permanently installed SATA HDDs (stable /dev/disk/by-id paths).";
      };
    };

    config = {
      services.smartd = {
        enable = true;
        autodetect = true; # transient drives
        notifications = {
          wall.enable = true;
          systembus-notify.enable = true;
          x11.enable = false; # xmessage can't reach a Wayland session
          mail.enable = false;
        };

        # DEFAULT line, applied to every entry after it. -a: overall health,
        # failing/changed attributes, error + self-test logs, pending (197) and
        # offline-uncorrectable (198) sectors.
        defaults.monitored = "-a";
        devices = mkEntries opts.nvme cfg.nvmeDevices ++ mkEntries opts.hdd cfg.hddDevices;
        defaults.autodetected = opts.transient;
      };

      systemd.services = lib.mkMerge [
        {
          # Listed drives are `-d removable`, so smartd won't complain if one is
          # gone. Flag it here instead, so the config gets updated.
          disk-health-inventory = {
            description = "Check that all configured disks are present";
            wantedBy = ["multi-user.target"];
            after = ["local-fs.target"];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = ''
              missing=()
              for dev in ${lib.escapeShellArgs (cfg.nvmeDevices ++ cfg.hddDevices)}; do
                [ -e "$dev" ] || missing+=("$dev")
              done
              if [ ''${#missing[@]} -gt 0 ]; then
                ${alert} "Configured disk(s) missing" \
                  "Not monitored until reconnected or removed from custom.diskHealth: ''${missing[*]}"
              fi
            '';
          };

          btrfs-device-stats = {
            description = "Check btrfs device error counters";
            path = [pkgs.btrfs-progs pkgs.util-linux pkgs.coreutils pkgs.gnugrep];
            serviceConfig.Type = "oneshot";
            script = ''
              status=0
              while read -r uuid target; do
                if ! out=$(btrfs device stats --check "$target" 2>&1); then
                  ${alert} "btrfs errors on $target" "$(grep -v ' 0$' <<<"$out")"
                  status=1
                fi
              done < <(findmnt -t btrfs -nr -o UUID,TARGET | sort -u -k1,1)
              exit $status
            '';
          };

          # Template: alert when a watched unit fails (%i = failed unit name).
          "disk-alert-failure@" = {
            description = "Disk alert for failed unit %i";
            serviceConfig.Type = "oneshot";
            scriptArgs = "%i";
            script = ''
              ${alert} "$1 failed" "$(${pkgs.systemd}/bin/journalctl -u "$1" -n 15 --no-pager -o cat)"
            '';
          };

          # smartd dying silently would mean no monitoring at all.
          smartd = onFailureAlert;
        }

        # Uncorrectable scrub errors make the scrub unit fail (exit 3).
        # Corrected errors land in the device stats checked above.
        (lib.mkIf config.services.btrfs.autoScrub.enable (
          lib.listToAttrs (map (fs: lib.nameValuePair "btrfs-scrub-${utils.escapeSystemdPath fs}" onFailureAlert)
            config.services.btrfs.autoScrub.fileSystems)
        ))
      ];

      systemd.timers.btrfs-device-stats = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
    };
  };
}
