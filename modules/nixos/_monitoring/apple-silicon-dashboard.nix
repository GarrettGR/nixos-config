let
  datasource = {
    type = "prometheus";
    uid = "prometheus";
  };

  smc = ''chip=~".*macsmc_hwmon"'';

  # The "Host" variable. Every selector carries it, and every join matches on
  # instance too, so other hosts in the same Prometheus (the fleet collector)
  # neither leak into panels nor make the label joins ambiguous.
  host = ''instance="$instance"'';

  labeled = metric: ''${metric}{${host}, ${smc}} * on(instance, chip, sensor) group_left(label) node_hwmon_sensor_label{${host}}'';
  labeledOne = metric: label: ''${metric}{${host}, ${smc}} * on(instance, chip, sensor) group_left(label) node_hwmon_sensor_label{${host}, label="${label}"}'';

  # M2 Max: cpu0-3 are the efficiency (Blizzard) cores, cpu4-11 performance (Avalanche) -- need to verify (?)
  # TODO: THIS NEEDS TO BE CHANGED NOW THAT THIS HAS A HOST-SELECTOR, MIGHT NOT ONLY BE M2 MAX CHIPS IN THE FUTURE
  byCluster = expr: ''label_replace(label_replace(${expr}, "cluster", "Performance", "cpu", ".*"), "cluster", "Efficiency", "cpu", "[0-3]")'';

  battery = ''${host}, power_supply="macsmc-battery"'';

  # Only hosts with Apple SMC sensors; single-select, since the stat panels
  # would otherwise sum across hosts.
  hostVariable = let
    query = "label_values(node_hwmon_temp_celsius{${smc}}, instance)";
  in {
    name = "instance";
    label = "Host";
    type = "query";
    inherit datasource;
    definition = query;
    query = {
      qryType = 1;
      inherit query;
      refId = "PrometheusVariableQueryEditor-VariableQuery";
    };
    refresh = 2; # on time range change: a host that was offline reappears
    sort = 1;
    multi = false;
    includeAll = false;
  };

  target = expr: legend: {
    inherit datasource expr;
    legendFormat = legend;
  };

  panel = type: title: unit: pos: targets: {
    inherit type title datasource targets;
    gridPos = pos;
    fieldConfig = {
      defaults = {inherit unit;};
      overrides = [];
    };
  };

  stat = title: unit: x: expr:
    panel "stat" title unit {
      inherit x;
      y = 0;
      w = 6;
      h = 4;
    } [(target expr title)];

  timeseries = title: unit: x: y: targets:
    panel "timeseries" title unit {
      inherit x y;
      w = 12;
      h = 9;
    }
    targets;
in {
  uid = "apple-silicon";
  title = "Apple Silicon";
  tags = ["asahi" "hardware"];
  timezone = "browser";
  # refresh: set to "auto" for every dashboard by the monitoring module.
  time = {
    from = "now-1h";
    to = "now";
  };
  schemaVersion = 39;
  templating.list = [hostVariable];

  panels = [
    (stat "Total System Power" "watt" 0 (labeledOne "node_hwmon_power_watt" "Total System Power"))
    (stat "Heatpipe Power" "watt" 6 (labeledOne "node_hwmon_power_watt" "Heatpipe Power"))
    (stat "Hottest Sensor" "celsius" 12 "max(node_hwmon_temp_celsius{${host}, ${smc}})")
    (stat "Battery" "percent" 18 "node_power_supply_capacity{${battery}}")

    (timeseries "Power" "watt" 0 4 [
      (target (labeled "node_hwmon_power_watt") "{{label}}")
    ])
    (timeseries "Temperatures" "celsius" 12 4 [
      (target (labeled "node_hwmon_temp_celsius") "{{label}}")
      (target ''node_hwmon_temp_celsius{${host}, chip="nvme_nvme0"}'' "NVMe SSD")
      (target ''node_thermal_zone_temp{${host}, type="macsmc-battery"}'' "Battery Pack")
      (target ''max(node_hwmon_temp_celsius{${host}} * on(instance, chip) group_left node_hwmon_chip_names{${host}, chip_name="tas2764"})'' "Speaker Amps (hottest)")
    ])

    (timeseries "Fans" "rotrpm" 0 13 [
      (target (labeled "node_hwmon_fan_rpm") "{{label}}")
    ])
    (timeseries "CPU Frequency by Cluster" "hertz" 12 13 [
      (target "avg by (cluster) (${byCluster "node_cpu_scaling_frequency_hertz{${host}}"})" "{{cluster}} (avg)")
      (target "max by (cluster) (${byCluster "node_cpu_scaling_frequency_hertz{${host}}"})" "{{cluster}} (max)")
    ])

    (timeseries "CPU Usage by Cluster" "percentunit" 0 22 [
      (target ''1 - avg by (cluster) (${byCluster ''rate(node_cpu_seconds_total{${host}, mode="idle"}[$__rate_interval])''})'' "{{cluster}}")
    ])
    ((timeseries "Battery" "percent" 12 22 [
        (target "node_power_supply_capacity{${battery}}" "Charge")
        (target "node_power_supply_power_watt{${battery}}" "Battery Power")
      ])
      // {
        fieldConfig = {
          defaults.unit = "percent";
          overrides = [
            {
              matcher = {
                id = "byName";
                options = "Battery Power";
              };
              properties = [
                {
                  id = "unit";
                  value = "watt";
                }
                {
                  id = "custom.axisPlacement";
                  value = "right";
                }
              ];
            }
          ];
        };
      })
  ];
}
