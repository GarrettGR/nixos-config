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

  count = warn: crit: {
    decimals = 0;
    noValue = "–";
    thresholds = thresholds warn crit;
    custom.cellOptions.type = "color-text";
  };

  smart = lib.mergedTable {
    title = "SMART";
    gridPos = {
      x = 0;
      y = 0;
      w = 24;
      h = 12;
    };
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
        width = 170;
      }
    ];
    # by-id paths: long and redundant with model + serial.
    hide = ["device"];
    sortBy = [
      {
        displayName = "Host";
        desc = false;
      }
    ];
    columns = [
      {
        # Info metric: contributes model_name / serial_number to the row.
        name = "info";
        expr = "max by (instance, device, model_name, serial_number) (last_over_time(smartctl_device[1d]))";
        hidden = true;
      }
      {
        name = "Health";
        expr = last "smartctl_device_smart_status";
        field = {
          width = 80;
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
      }
      {
        name = "State";
        # Current only: a drive with no sample now reads "–" (exporter down).
        expr = "max by (instance, device) (smartctl_device_state)";
        field = {
          width = 80;
          noValue = "–";
          mappings = [
            {
              type = "value";
              options = {
                "0" = {
                  text = "active";
                  index = 0;
                };
                "1" = {
                  text = "standby";
                  index = 1;
                };
                "2" = {
                  text = "sleep";
                  index = 2;
                };
              };
            }
          ];
        };
      }
      {
        name = "Temp";
        expr = last ''smartctl_device_temperature{temperature_type="current"}'';
        field = {
          width = 70;
          unit = "celsius";
          decimals = 0;
          thresholds = thresholds 50 60;
          custom.cellOptions.type = "color-text";
        };
      }
      {
        name = "Powered on";
        expr = last "smartctl_device_power_on_seconds";
        field = {
          width = 110;
          unit = "dtdurations";
        };
      }
      {
        # NVMe endurance used (can exceed 100).
        name = "Wear";
        expr = last "smartctl_device_percentage_used";
        field = {
          width = 70;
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
          width = 70;
          unit = "percent";
          decimals = 0;
          noValue = "–";
          thresholds = thresholdsLow 10 20;
          custom.cellOptions.type = "color-text";
        };
      }
      {
        name = "Media errors";
        expr = last "smartctl_device_media_errors";
        field = count 1 1 // {width = 100;};
      }
      {
        name = "Reallocated";
        expr = attr "5";
        field = count 1 50 // {width = 100;};
      }
      {
        name = "Pending";
        expr = attr "197";
        field = count 1 1 // {width = 80;};
      }
      {
        name = "Uncorrectable";
        expr = attr "198";
        field = count 1 1 // {width = 110;};
      }
      {
        # Head parks; laptop drives are typically rated 300k-600k.
        name = "Load cycles";
        expr = attr "193";
        field = count 300000 600000 // {width = 100;};
      }
    ];
  };

  temperatures = {
    type = "stat";
    title = "Drive temperatures";
    inherit (lib) datasource;
    gridPos = {
      x = 0;
      y = 12;
      w = 24;
      h = 5;
    };
    targets = [
      {
        inherit (lib) datasource;
        refId = "A";
        expr = ''max by (instance, device, model_name, serial_number) (smartctl_device_temperature{temperature_type="current"} * on(instance, device) group_left(model_name, serial_number) smartctl_device)'';
        legendFormat = "{{model_name}} · {{serial_number}}";
      }
    ];
    options = {
      reduceOptions = {
        calcs = ["lastNotNull"];
        values = false;
      };
      graphMode = "area";
      colorMode = "value";
      textMode = "value_and_name";
      orientation = "vertical";
    };
    fieldConfig = {
      defaults = {
        unit = "celsius";
        decimals = 0;
        thresholds = thresholds 50 60;
      };
      overrides = [];
    };
  };

  # --- BTRFS ---------------------------------------------------------------

  fs = expr: "max by (instance, uuid) (${expr})";
  group = type: metric: ''sum by (instance, uuid) (${metric}{block_group_type="${type}"})'';
  ratio = {
    unit = "percentunit";
    min = 0;
    max = 1;
    decimals = 0;
    thresholds = thresholds 0.8 0.9;
    custom.cellOptions = {
      type = "gauge";
      mode = "basic";
      valueDisplayMode = "text";
    };
  };

  btrfs = lib.mergedTable {
    title = "BTRFS";
    gridPos = {
      x = 0;
      y = 17;
      w = 24;
      h = 6;
    };
    keys = [
      {
        label = "instance";
        name = "Host";
        width = 110;
      }
      {
        label = "label";
        name = "Filesystem";
        width = 130;
      }
    ];
    hide = ["uuid"];
    columns = [
      {
        name = "info";
        expr = "max by (instance, uuid, label) (node_btrfs_info)";
        hidden = true;
      }
      {
        name = "Size";
        expr = "sum by (instance, uuid) (node_btrfs_device_size_bytes)";
        field = {
          width = 90;
          unit = "bytes";
        };
      }
      {
        # Chunks allocated to block groups. Running out of unallocated space
        # (not data space) is what causes BTRFS ENOSPC; balance frees it.
        name = "Allocated";
        expr = "1 - sum by (instance, uuid) (node_btrfs_device_unused_bytes) / sum by (instance, uuid) (node_btrfs_device_size_bytes)";
        field = ratio;
      }
      {
        name = "Data used";
        expr = "${group "data" "node_btrfs_used_bytes"} / ${group "data" "node_btrfs_size_bytes"}";
        field = ratio;
      }
      {
        name = "Metadata used";
        expr = "${group "metadata" "node_btrfs_used_bytes"} / ${group "metadata" "node_btrfs_size_bytes"}";
        field = ratio;
      }
      {
        # read/write/flush/corruption/generation; they persist until reset
        # with `btrfs device stats -z` (disk-health alerts on them too).
        name = "Device errors";
        expr = fs "sum by (instance, uuid) (node_btrfs_device_errors_total)";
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
  panels = [smart temperatures btrfs];
}
