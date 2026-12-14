# "Machines": one-glance overview of every host in the Prometheus it runs on.
# A table (one row per host) for the current state, then time series with one
# line per host. Set as Grafana's home dashboard by the monitoring module.
#
# hostColors: hostname -> fixed series color, so a host keeps its color in every
# panel (and when a host drops out, the others don't repaint). Hosts not listed
# fall back to Grafana's palette.
{hostColors}: let
  lib = import ./grafana-lib.nix;
  inherit (lib) datasource good warning critical thresholds refIds;

  node = ''job="node"'';
  # Physical traffic only: tailscale0 would double-count what it carries.
  nic = ''${node}, device!~"lo|veth.*|docker.*|br-.*|virbr.*|vnet.*|tailscale.*"'';

  cpu = window: ''1 - avg by (instance) (rate(node_cpu_seconds_total{${node}, mode="idle"}[${window}]))'';
  memory = ''max by (instance) (1 - node_memory_MemAvailable_bytes{${node}} / node_memory_MemTotal_bytes{${node}})'';

  # Adds a `basis` label (shown after the host name in legends) saying what a
  # series measures when hosts measure different things.
  basis = text: expr: ''label_replace(${expr}, "basis", "${text}", "", "")'';

  # GPU utilization.
  #   NVIDIA: utilization.gpu, the share of time a kernel was running.
  #   Apple (Asahi telemetry; hardin's debug entry only): the patches have no
  #   busy counter, so the stand-in is the POWERED fraction (time powered on /
  #   firmware time sampled). The exporter documents it as an upper bound on
  #   busy time: the GPU stays powered briefly after work, so it reads high at
  #   light load. Labelled "(powered)" in charts and noted in descriptions.
  nvidiaUtil = "max by (instance) (nvidia_smi_utilization_gpu_ratio)";
  asahiPowered = w: "max by (instance) (rate(asahi_gpu_powered_seconds_total[${w}]) / rate(asahi_gpu_sampled_seconds_total[${w}]))";

  # Apple GPU memory, as a share of total RAM (unified memory: CPU and GPU
  # draw from one pool, so RAM is the honest ceiling; "available" would move
  # with CPU use). ESTIMATE: there is no device-wide counter, only per-client
  # drm-*-memory, where buffers shared between clients (compositor <-> app)
  # count once per client. Private memory of every client plus the largest
  # single client's shared memory: a lower bound on the true total.
  # TODO: replace with a device-wide GEM total once the telemetry ioctl
  # (patch 0010) reports one.
  asahiGpuMemory = let
    mem = kind: ''asahi_gpu_client_memory_bytes{kind="${kind}"}'';
  in ''
    (sum by (instance) (${mem "total"}) - sum by (instance) (${mem "shared"}) + max by (instance) (${mem "shared"}))
    / on(instance) max by (instance) (node_memory_MemTotal_bytes{${node}})'';

  gpuTemp = "max by (instance) (nvidia_smi_temperature_gpu) or max by (instance) (asahi_gpu_temperature_celsius)";

  # Power. Each host's line is the best whole-machine figure it has, and says
  # which (tycho, a VM, has no power sensors):
  #   hardin    Apple SMC "Total System Power": measured at the board.
  #   hyperion  Intel RAPL psys: platform power as the SoC reports it.
  #   arrakis   CPU package + GPU: a lower bound (no board, RAM, drives, fans,
  #             PSU losses). Labelled "(CPU only)" / "(GPU only)" when one of
  #             the two is missing (e.g. RAPL not readable).
  # CPU and GPU power are tooltip-only extras where they exist.
  smcTotal = ''max by (instance) (node_hwmon_power_watt{${node}, chip=~".*macsmc_hwmon"} * on(instance, chip, sensor) group_left(label) node_hwmon_sensor_label{${node}, label="Total System Power"})'';
  # One value per (host, zone index) before summing packages: a zone can be
  # exposed twice, through MSR (intel-rapl:N) and MMIO (intel-rapl-mmio:N),
  # with the same index (hyperion), which a plain sum would double.
  rapl = zone: w: ''sum by (instance) (max by (instance, index) (rate(node_rapl_${zone}_joules_total{${node}}[${w}])))'';
  psys = rapl "psys";
  cpuPower = rapl "package";
  nvidiaPower = "sum by (instance) (nvidia_smi_power_draw_watts)";
  gpuPower = w: "${nvidiaPower} or (sum by (instance) (rate(asahi_gpu_energy_joules_total[${w}])) / sum by (instance) (rate(asahi_gpu_sampled_seconds_total[${w}])))";
  # One series per host whatever it measures: a measurement label in the
  # series would make a host's line split in two the moment its basis changes
  # (e.g. RAPL becoming readable), so the Power draw description says which
  # is which instead.
  totalPower = w: ''
    ${smcTotal}
    or (${psys w} unless on(instance) ${smcTotal})
    or (((${cpuPower w} + ${nvidiaPower}) or ${cpuPower w} or ${nvidiaPower})
      unless on(instance) (${smcTotal} or ${psys w}))'';

  # --- table -------------------------------------------------------------

  columns = [
    {
      name = "Status";
      # Hosts seen in the last day but not now (a sleeping laptop) stay listed.
      expr = ''max by (instance) (up{${node}}) or (0 * max by (instance) (last_over_time(up{${node}}[24h])))'';
      field = {
        width = 80;
        mappings = [
          {
            type = "value";
            options = {
              "1" = {
                text = "Up";
                color = good;
                index = 0;
              };
              "0" = {
                text = "Offline";
                color = warning;
                index = 1;
              };
            };
          }
        ];
        custom.cellOptions.type = "color-text";
      };
    }
    {
      name = "Last seen";
      # node_time_seconds is the host's clock at its last sample.
      expr = ''time() - max by (instance) (last_over_time(node_time_seconds{${node}}[24h]))'';
      field = {
        width = 90;
        unit = "s";
        decimals = 0;
        thresholds = thresholds 120 3600;
        custom.cellOptions.type = "color-text";
      };
    }
    {
      name = "Uptime";
      expr = ''max by (instance) (node_time_seconds{${node}} - node_boot_time_seconds{${node}})'';
      field = {
        unit = "dtdurations";
        width = 110;
      };
    }
    {
      name = "CPU";
      expr = cpu "5m";
      field = gauge;
    }
    {
      name = "Memory";
      expr = memory;
      field = gauge;
    }
    {
      name = "Disk (/)";
      expr = ''max by (instance) (1 - node_filesystem_avail_bytes{${node}, mountpoint="/"} / node_filesystem_size_bytes{${node}, mountpoint="/"})'';
      field = gauge;
    }
    {
      name = "Load / core";
      expr = ''max by (instance) (node_load1{${node}}) / count by (instance) (node_cpu_seconds_total{${node}, mode="idle"})'';
      field = {
        width = 100;
        decimals = 2;
        thresholds = thresholds 1 2;
        custom.cellOptions.type = "color-text";
      };
    }
    {
      # systemd collector: units currently in the failed state.
      name = "Failed units";
      expr = ''count by (instance) (node_systemd_unit_state{${node}, state="failed"} == 1) or (0 * max by (instance) (up{${node}}))'';
      field = {
        width = 100;
        decimals = 0;
        thresholds = thresholds 1 1;
        custom.cellOptions.type = "color-text";
      };
    }
    {
      name = "Power";
      expr = totalPower "5m";
      field = {
        width = 80;
        unit = "watt";
        decimals = 0;
        noValue = "–";
      };
    }
    {
      name = "GPU";
      expr = "${nvidiaUtil} or ${asahiPowered "5m"}";
      field = gpuGauge;
    }
    {
      name = "GPU memory";
      expr = "max by (instance) (nvidia_smi_memory_used_bytes / nvidia_smi_memory_total_bytes) or ${asahiGpuMemory}";
      field = gpuGauge;
    }
    {
      name = "GPU temp";
      expr = gpuTemp;
      field = {
        width = 90;
        unit = "celsius";
        noValue = "–";
        decimals = 0;
        thresholds = thresholds 80 90;
        custom.cellOptions.type = "color-text";
      };
    }
  ];

  gauge = {
    unit = "percentunit";
    min = 0;
    max = 1;
    decimals = 0;
    thresholds = thresholds 0.75 0.9;
    custom.cellOptions = {
      type = "gauge";
      mode = "basic";
      valueDisplayMode = "text";
    };
  };

  # Hosts without the metric (no NVIDIA card) read as "not applicable", not as
  # an empty 0% bar.
  gpuGauge = gauge // {noValue = "–";};

  table = lib.mergedTable {
    title = "Machines";
    gridPos = {
      x = 0;
      y = 0;
      w = 24;
      h = 6;
    };
    inherit columns;
    keys = [
      {
        label = "instance";
        name = "Host";
      }
    ];
    sortBy = [
      {
        displayName = "Host";
        desc = false;
      }
    ];
    extraOverrides = [
      {
        matcher = {
          id = "byName";
          options = "Host";
        };
        properties = [
          {
            id = "links";
            value = [
              {
                title = "Node Exporter Full: \${__value.raw}";
                # node_uname_info's nodename equals the instance label on
                # every host, and the dashboard filters node by nodename.
                url = "/d/rYdddlPWk/node-exporter-full?var-job=node&var-nodename=\${__value.raw}&var-node=\${__value.raw}&\${__url_time_range}";
              }
            ];
          }
        ];
      }
    ];
  };

  # Legend for the Network chart: Grafana's legend can't put upload and
  # download side by side, so a table does, one row per host, the host name
  # on its line color as the key.
  networkNow = lib.mergedTable {
    title = "Network now";
    gridPos = {
      x = 7;
      y = 14;
      w = 5;
      h = 8;
    };
    keys = [
      {
        label = "instance";
        name = "Host";
        width = 105;
      }
    ];
    sortBy = [
      {
        displayName = "Host";
        desc = false;
      }
    ];
    extraOverrides = [
      {
        matcher = {
          id = "byName";
          options = "Host";
        };
        properties = [
          {
            id = "mappings";
            value = [
              {
                type = "value";
                options = builtins.mapAttrs (_: color: {inherit color;}) hostColors;
              }
            ];
          }
          {
            id = "custom.cellOptions";
            value = {
              type = "color-background";
              mode = "basic";
            };
          }
        ];
      }
    ];
    columns = [
      {
        name = "↑ Upload";
        expr = rate "node_network_transmit_bytes_total" nic "5m";
        field = {
          unit = "Bps";
          width = 100;
        };
      }
      {
        name = "↓ Download";
        expr = rate "node_network_receive_bytes_total" nic "5m";
        field = {
          unit = "Bps";
          width = 100;
        };
      }
    ];
  };

  # --- time series ---------------------------------------------------------

  # By name prefix, so "arrakis-nix ↑ sent" or "hardin-nix (powered)" keep the
  # host's color.
  hostOverrides =
    map (host: {
      matcher = {
        id = "byRegexp";
        options = "^${host}( .*)?$";
      };
      properties = [
        {
          id = "color";
          value = {
            mode = "fixed";
            fixedColor = hostColors.${host};
          };
        }
      ];
    })
    (builtins.attrNames hostColors);

  # A series: {expr; legend ? "{{instance}}"; tooltipOnly ? false; negate ?
  # false; unit ? null; decimals ? null}. tooltipOnly: extra values shown when
  # hovering (absolute values beside a percentage, CPU/GPU beside a total).
  # Grafana's tooltip leaves out series hidden from the chart, so these stay
  # in it but are drawn with zero width and a transparent color, kept out of
  # the legend, and get no visible axis. negate = drawn below zero (Grafana's
  # negative-Y; values stay positive in legend and tooltip).
  timeseries = {
    title,
    unit,
    x,
    y,
    series,
    description ? null,
    defaults ? {},
    custom ? {},
    w ? 12,
    showLegend ? true,
  }: let
    indexed = builtins.genList (i: (builtins.elemAt series i) // {refId = builtins.elemAt refIds i;}) (builtins.length series);
    anyHidden = builtins.any (s: s.tooltipOnly or false) series;
    seriesOverride = s: let
      props =
        (
          if s.tooltipOnly or false
          then [
            {
              id = "custom.hideFrom";
              value = {
                viz = false;
                legend = true;
                tooltip = false;
              };
            }
            {
              id = "custom.lineWidth";
              value = 0;
            }
            {
              id = "color";
              value = {
                mode = "fixed";
                fixedColor = "transparent";
              };
            }
            {
              id = "custom.axisPlacement";
              value = "hidden";
            }
          ]
          else []
        )
        ++ (
          if s.negate or false
          then [
            {
              id = "custom.transform";
              value = "negative-Y";
            }
          ]
          else []
        )
        ++ (
          if s ? unit
          then [
            {
              id = "unit";
              value = s.unit;
            }
          ]
          else []
        )
        ++ (
          if s ? decimals
          then [
            {
              id = "decimals";
              value = s.decimals;
            }
          ]
          else []
        );
    in
      if props == []
      then []
      else [
        {
          matcher = {
            id = "byFrameRefID";
            options = s.refId;
          };
          properties = props;
        }
      ];
  in
    {
      type = "timeseries";
      inherit title datasource;
      gridPos = {
        inherit x y w;
        h = 8;
      };
      targets =
        map (s: {
          inherit datasource;
          inherit (s) expr refId;
          legendFormat = s.legend or "{{instance}}";
        })
        indexed;
      options = {
        legend = {
          inherit showLegend;
          displayMode = "table";
          placement = "right";
          calcs = ["lastNotNull" "max"];
        };
        tooltip = {
          mode = "multi";
          # Sorting by value would interleave the tooltip-only series (other
          # units) with the drawn ones; keep query order instead.
          sort =
            if anyHidden
            then "none"
            else "desc";
        };
      };
      fieldConfig = {
        defaults =
          {
            inherit unit;
            custom =
              {
                lineWidth = 2;
                fillOpacity = 0;
                showPoints = "never";
                spanNulls = false; # an offline host shows a gap, not a ramp
              }
              // custom;
          }
          // defaults;
        # Host colors first, so per-series settings are applied after them.
        overrides = hostOverrides ++ builtins.concatMap seriesOverride indexed;
      };
    }
    // (
      if description == null
      then {}
      else {inherit description;}
    );

  ratio = {
    min = 0;
    max = 1;
  };
  rate = metric: sel: window: "sum by (instance) (rate(${metric}{${sel}}[${window}]))";
  ri = "$__rate_interval";
in {
  uid = "fleet-overview";
  title = "Machines";
  tags = ["fleet"];
  timezone = "browser";
  time = {
    from = "now-6h";
    to = "now";
  };
  schemaVersion = 39;

  panels = [
    table

    (timeseries {
      title = "CPU";
      unit = "percentunit";
      x = 0;
      y = 6;
      defaults = ratio;
      series = [
        {expr = cpu ri;}
        {
          expr = ''count by (instance) (node_cpu_seconds_total{${node}, mode="idle"}) - sum by (instance) (rate(node_cpu_seconds_total{${node}, mode="idle"}[${ri}]))'';
          legend = "{{instance}} cores busy";
          tooltipOnly = true;
          unit = "none";
          decimals = 1;
        }
        {
          expr = ''count by (instance) (node_cpu_seconds_total{${node}, mode="idle"})'';
          legend = "{{instance}} cores";
          tooltipOnly = true;
          unit = "none";
          decimals = 0;
        }
      ];
    })
    (timeseries {
      title = "Memory used";
      unit = "percentunit";
      x = 12;
      y = 6;
      defaults = ratio;
      series = [
        {expr = memory;}
        {
          expr = ''max by (instance) (node_memory_MemTotal_bytes{${node}} - node_memory_MemAvailable_bytes{${node}})'';
          legend = "{{instance}} used";
          tooltipOnly = true;
          unit = "bytes";
        }
        {
          expr = ''max by (instance) (node_memory_MemTotal_bytes{${node}})'';
          legend = "{{instance}} total";
          tooltipOnly = true;
          unit = "bytes";
        }
      ];
    })

    (timeseries {
      title = "Network";
      unit = "Bps";
      x = 0;
      y = 14;
      w = 7;
      showLegend = false; # "Network now" beside it is the legend
      description = "Physical interfaces (tailscale0 and container bridges excluded). Upload above zero, download below. Log scale, so a burst doesn't flatten the rest.";
      # Zero line between upload and download: one threshold at 0, drawn as a
      # line; neutral grey, since it marks the axis, not a state.
      defaults.thresholds = {
        mode = "absolute";
        steps = [
          {
            color = "transparent";
            value = null;
          }
          {
            color = "#8e8e8e";
            value = 0;
          }
        ];
      };
      # Symmetric log: a download burst would otherwise flatten the upload
      # half (and everything else) to a line at zero. Linear within ±1 kB/s.
      custom = {
        axisLabel = "↓ received · ↑ sent";
        axisGridShow = false; # symlog draws a gridline per minor step: hatching
        thresholdsStyle.mode = "line";
        scaleDistribution = {
          type = "symlog";
          log = 10;
          linearThreshold = 1000;
        };
      };
      series = [
        {
          expr = rate "node_network_transmit_bytes_total" nic ri;
          legend = "{{instance}} ↑ sent";
        }
        {
          expr = rate "node_network_receive_bytes_total" nic ri;
          legend = "{{instance}} ↓ received";
          negate = true;
        }
      ];
    })
    networkNow
    (timeseries {
      title = "Power draw";
      unit = "watt";
      x = 12;
      y = 14;
      defaults.min = 0;
      description = "The best whole-machine figure each host has. hardin: Apple SMC Total System Power, measured at the board. hyperion: Intel RAPL psys, platform power as the SoC reports it. arrakis: CPU package + GPU only, a lower bound (no board, RAM, drives, fans or PSU losses). tycho is a VM with no power sensors. Hover for CPU and GPU power where available.";
      series = [
        {
          expr = totalPower ri;
        }
        {
          expr = cpuPower ri;
          legend = "{{instance}} CPU";
          tooltipOnly = true;
        }
        {
          expr = gpuPower ri;
          legend = "{{instance}} GPU";
          tooltipOnly = true;
        }
      ];
    })

    (timeseries {
      title = "GPU utilization";
      unit = "percentunit";
      x = 0;
      y = 22;
      defaults = ratio;
      series = [
        {
          expr = "${basis "" nvidiaUtil} or ${basis " (powered)" (asahiPowered ri)}";
          legend = "{{instance}}{{basis}}";
        }
      ];
    })
    (timeseries {
      title = "GPU temperature";
      unit = "celsius";
      x = 12;
      y = 22;
      series = [{expr = gpuTemp;}];
    })
  ];
}
