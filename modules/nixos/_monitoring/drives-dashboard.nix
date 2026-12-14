# "Drives": SMART health per drive (smartctl_exporter) and BTRFS filesystem
# state (node_exporter), across every host that reports them.
#
# smartctl_exporter polls each drive at most every 30 minutes and skips drives
# in standby (smartctl --nocheck=standby), so a sleeping drive has no fresh
# samples: SMART values below are the last ones read in the past day, and
# State says whether the drive is awake now.
let
  lib = import ./grafana-lib.nix;
  inherit (lib) thresholds thresholdsLow;

  last = expr: "max by (instance, device) (last_over_time(${expr}[1d]))";
  attr = id: last ''smartctl_device_attribute{attribute_id="${id}", attribute_value_type="raw"}'';
  sector = ''max by (instance, device) (last_over_time(smartctl_device_block_size{blocks_type="logical"}[1d]))'';

  count = warn: crit: {
    decimals = 0;
    noValue = "–";
    thresholds = thresholds warn crit;
    custom.cellOptions.type = "color-text";
  };

  # SSDs vs HDDs: a spindle speed above zero means a hard drive (only ATA
  # drives report one). Every column is filtered to its table's drives, since
  # merging the queries would otherwise add stray rows from the other kind.
  hdds = "(last_over_time(smartctl_device_rotation_rate[1d]) > 0)";
  ssds = "(max by (instance, device) (last_over_time(smartctl_device[1d])) unless on(instance, device) ${hdds})";
  only = set: expr: "(${expr}) and on(instance, device) ${set}";

  keys = [
    {
      label = "instance";
      name = "Host";
      width = 110;
    }
    {
      label = "model_name";
      name = "Model";
    }
    {
      label = "serial_number";
      name = "Serial";
      width = 160; # NVMe serials run to ~20 characters
    }
  ];

  # Columns both tables share.
  info = set: {
    # Info metric: contributes model_name / serial_number to the row.
    name = "info";
    expr = only set "max by (instance, device, model_name, serial_number) (last_over_time(smartctl_device[1d]))";
    hidden = true;
  };
  health = {
    name = "Health";
    expr = last "smartctl_device_smart_status";
    field = {
      width = 75;
      mappings = [
        {
          type = "value";
          options = {
            "1" = {
              text = "OK";
              color = lib.good;
              index = 0;
            };
            "0" = {
              text = "FAILING";
              color = lib.critical;
              index = 1;
            };
          };
        }
      ];
      custom.cellOptions.type = "color-text";
    };
  };
  # Temperature limits per kind, the same as smartd's -W in disk-health.nix:
  # NVMe runs hot by design (throttling starts near 80 C); hard drives are
  # rated to ~60 C and last longest below ~45 C.
  limits = {
    ssd = {
      warn = 70;
      crit = 80;
      max = 85;
    };
    hdd = {
      warn = 45;
      crit = 55;
      max = 60;
    };
  };

  temp = l: {
    name = "Temp";
    expr = last ''smartctl_device_temperature{temperature_type="current"}'';
    field = {
      width = 65;
      unit = "celsius";
      decimals = 0;
      thresholds = thresholds l.warn l.crit;
      custom.cellOptions.type = "color-text";
    };
  };
  poweredOn = {
    name = "Powered on";
    expr = last "smartctl_device_power_on_seconds";
    field = {
      width = 105;
      unit = "dtdurations";
    };
  };
  # smartctl's exit status from the last successful read. Bits 1-2 never get
  # here (the exporter discards those reads); the rest are worth seeing.
  flags = {
    name = "Flags";
    expr = last "smartctl_device_smartctl_exit_status";
    field = {
      width = 70;
      decimals = 0;
      description = "smartctl exit status bits. 4: a SMART command failed or a checksum was bad. 8: DISK FAILING. 16: prefail attribute at or below threshold now. 32: some attribute was at or below threshold in the past. 64: the error log has errors. 128: the self-test log has errors.";
      mappings = [
        {
          type = "value";
          options."0" = {
            text = "none";
            index = 0;
          };
        }
      ];
      # Any flag is a warning: the bits aren't a scale, and DISK FAILING (8)
      # already shows as critical in Health.
      thresholds = thresholds 1 1.0e9;
      custom.cellOptions.type = "color-text";
    };
  };

  bytes = name: expr: {
    inherit name expr;
    field = {
      width = 85;
      unit = "bytes";
      decimals = 1;
      noValue = "–"; # some drives don't report 241/242
    };
  };

  table = {
    title,
    y,
    h,
    set,
    columns,
  }:
    lib.mergedTable {
      inherit title keys;
      gridPos = {
        x = 0;
        inherit y h;
        w = 24;
      };
      # by-id paths: long and redundant with model + serial.
      hide = ["device"];
      sortBy = [
        {
          displayName = "Host";
          desc = false;
        }
      ];
      columns = [(info set)] ++ map (c: c // {expr = only set c.expr;}) columns;
    };

  ssd = table {
    title = "SSDs";
    y = 10;
    h = 11;
    set = ssds;
    columns = [
      health
      flags
      (temp limits.ssd)
      poweredOn
      {
        # NVMe endurance used (can exceed 100).
        name = "Wear";
        expr = last "smartctl_device_percentage_used";
        field = {
          width = 65;
          unit = "percent";
          decimals = 0;
          noValue = "–";
          thresholds = thresholds 80 100;
          custom.cellOptions.type = "color-text";
        };
      }
      {
        name = "Spare";
        expr = last "smartctl_device_available_spare";
        field = {
          width = 65;
          unit = "percent";
          decimals = 0;
          noValue = "–";
          thresholds = thresholdsLow 10 20;
          custom.cellOptions.type = "color-text";
        };
      }
      (bytes "Written" (last "smartctl_device_bytes_written"))
      (bytes "Read" (last "smartctl_device_bytes_read"))
      {
        # Average over the past week (or as much history as exists).
        name = "Written/day";
        expr = "max by (instance, device) (rate(smartctl_device_bytes_written[7d])) * 86400";
        field = {
          width = 100;
          unit = "bytes";
          decimals = 1;
          noValue = "–";
        };
      }
      {
        name = "Media errors";
        expr = last "smartctl_device_media_errors";
        field = count 1 1 // {width = 100;};
      }
      {
        # Entries in the controller's error log. Not colored: some controllers
        # (Samsung's) log harmless ones, e.g. commands they don't support, by
        # the thousand; what matters is a sudden climb.
        name = "Error log";
        expr = last "smartctl_device_num_err_log_entries";
        field = {
          width = 85;
          decimals = 0;
          noValue = "–";
        };
      }
    ];
  };

  hdd = table {
    title = "HDDs";
    y = 21;
    h = 7;
    set = hdds;
    columns = [
      health
      flags
      (temp limits.hdd)
      poweredOn
      # Total LBAs written/read x the drive's logical sector size. (Seagate's
      # other raw attributes, e.g. 1/7/188/190/194/240, pack several fields
      # into one number and aren't usable as plain values.)
      (bytes "Written" "${attr "241"} * on(instance, device) ${sector}")
      (bytes "Read" "${attr "242"} * on(instance, device) ${sector}")
      {
        name = "Start/stops";
        expr = attr "4";
        field = count 50000 100000 // {width = 95;};
      }
      {
        # Head parks; laptop drives are typically rated 300k-600k.
        name = "Load cycles";
        expr = attr "193";
        field = count 300000 600000 // {width = 95;};
      }
      {
        name = "Reallocated";
        expr = attr "5";
        field = count 1 50 // {width = 95;};
      }
      {
        name = "Pending";
        expr = attr "197";
        field = count 1 1 // {width = 75;};
      }
      {
        name = "Uncorrectable";
        expr = attr "198";
        field = count 1 1 // {width = 110;};
      }
      {
        # Interface CRC errors: usually a bad cable or connector, not the disk.
        name = "CRC errors";
        expr = attr "199";
        field = count 1 100 // {width = 90;};
      }
      {
        name = "Error log";
        expr = last ''smartctl_device_error_log_count{error_log_type="summary"}'';
        field = count 1 100 // {width = 85;};
      }
    ];
  };

  # One row per drive: name on its own line above a bar with the value at its
  # right, so every value sits in the same place and no name is truncated
  # (Grafana caps the width of names placed to the left). Split like the
  # tables.
  temperatures = {
    title,
    x,
    set,
    l,
  }: {
    type = "bargauge";
    inherit title;
    inherit (lib) datasource;
    gridPos = {
      inherit x;
      y = 28;
      w = 12;
      h = 12; # 8 drives at ~47px a row (name line + bar)
    };
    targets = [
      {
        inherit (lib) datasource;
        refId = "A";
        # Last 4 of the serial tells same-model drives apart.
        expr = only set ''label_replace(max by (instance, device, model_name, serial_number) (last_over_time(smartctl_device_temperature{temperature_type="current"}[1d]) * on(instance, device) group_left(model_name, serial_number) last_over_time(smartctl_device[1d])), "serial_tail", "$1", "serial_number", ".*(.{4})")'';
        legendFormat = "{{instance}} · {{model_name}} (…{{serial_tail}})";
        instant = true;
      }
    ];
    options = {
      reduceOptions = {
        calcs = ["lastNotNull"];
        values = false;
      };
      orientation = "horizontal";
      displayMode = "basic";
      valueMode = "color";
      namePlacement = "top";
      showUnfilled = true;
      sizing = "manual";
      # Per row, name line included.
      minVizHeight = 34;
      maxVizHeight = 40;
    };
    fieldConfig = {
      defaults = {
        unit = "celsius";
        decimals = 0;
        min = 20;
        inherit (l) max;
        thresholds = thresholds l.warn l.crit;
      };
      overrides = [];
    };
  };

  # --- Filesystems -----------------------------------------------------------

  # Real filesystems; vfat for /boot, which fills up on NixOS.
  fsSel = ''job="node", fstype=~"ext[234]|btrfs|xfs|f2fs|vfat"'';
  # One row per filesystem: a device holding "/" appears once, as "/" (its
  # other mounts are BTRFS subvolumes or bind mounts like /nix/store); any
  # other device by each of its mounts.
  rows = metric: ''(${metric}{${fsSel}, mountpoint="/"} or (${metric}{${fsSel}} unless on(instance, device) ${metric}{${fsSel}, mountpoint="/"}))'';
  fsCol = expr: "max by (instance, mountpoint, fstype, device) (${expr})";

  # BTRFS figures are per filesystem (uuid); map them onto its devices, named
  # like node_filesystem's (/dev/...), so they join the rows above. ext4,
  # xfs and vfat rows get "–".
  devmap = ''(0 * max by (instance, uuid, device) (label_replace(node_btrfs_device_size_bytes, "device", "/dev/$1", "device", "(.*)")) + 1)'';
  onDevice = expr: "max by (instance, device) (${devmap} * on(instance, uuid) group_left() (${expr}))";
  group = type: metric: ''sum by (instance, uuid) (${metric}{block_group_type="${type}"})'';
  ratio = {
    unit = "percentunit";
    min = 0;
    max = 1;
    decimals = 0;
    noValue = "–";
    thresholds = thresholds 0.8 0.9;
    custom.cellOptions = {
      type = "gauge";
      mode = "basic";
      valueDisplayMode = "text";
    };
  };

  filesystems = lib.mergedTable {
    title = "Filesystems";
    gridPos = {
      x = 0;
      y = 0;
      w = 24;
      h = 10;
    };
    keys = [
      {
        label = "instance";
        name = "Host";
        width = 110;
      }
      {
        label = "mountpoint";
        name = "Mount";
        width = 100;
      }
      {
        label = "fstype";
        name = "Type";
        width = 70;
      }
      {
        label = "device";
        name = "Device";
        width = 140;
      }
    ];
    sortBy = [
      {
        displayName = "Host";
        desc = false;
      }
    ];
    columns = [
      {
        name = "Size";
        expr = fsCol (rows "node_filesystem_size_bytes");
        field = {
          width = 85;
          unit = "bytes";
          decimals = 0;
        };
      }
      {
        # Space available to ordinary users (ext4 keeps ~5% back for root).
        name = "Used";
        expr = fsCol "1 - ${rows "node_filesystem_avail_bytes"} / ${rows "node_filesystem_size_bytes"}";
        field = ratio;
      }
      {
        name = "Free";
        expr = fsCol (rows "node_filesystem_avail_bytes");
        field = {
          width = 85;
          unit = "bytes";
          decimals = 0;
        };
      }
      {
        # BTRFS: chunks allocated to block groups. Running out of unallocated
        # space (not data space) is what causes BTRFS ENOSPC; balance frees it.
        name = "Allocated";
        expr = onDevice "1 - sum by (instance, uuid) (node_btrfs_device_unused_bytes) / sum by (instance, uuid) (node_btrfs_device_size_bytes)";
        field = ratio;
      }
      {
        name = "Data used";
        expr = onDevice "${group "data" "node_btrfs_used_bytes"} / ${group "data" "node_btrfs_size_bytes"}";
        field = ratio;
      }
      {
        name = "Metadata used";
        expr = onDevice "${group "metadata" "node_btrfs_used_bytes"} / ${group "metadata" "node_btrfs_size_bytes"}";
        field = ratio;
      }
      {
        # BTRFS read/write/flush/corruption/generation errors, per device;
        # they persist until reset with `btrfs device stats -z` (disk-health
        # alerts on them too).
        name = "Device errors";
        expr = ''sum by (instance, device) (label_replace(node_btrfs_device_errors_total, "device", "/dev/$1", "device", "(.*)"))'';
        field = count 1 1 // {width = 110;};
      }
    ];
  };
in {
  uid = "drives";
  title = "Drives";
  tags = ["fleet" "hardware"];
  timezone = "browser";
  time = {
    from = "now-24h";
    to = "now";
  };
  schemaVersion = 39;
  panels = [
    filesystems
    ssd
    hdd
    (temperatures {
      title = "SSD temperatures";
      x = 0;
      set = ssds;
      l = limits.ssd;
    })
    (temperatures {
      title = "HDD temperatures";
      x = 12;
      set = hdds;
      l = limits.hdd;
    })
  ];
}
