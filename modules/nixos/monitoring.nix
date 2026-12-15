# Prometheus + Grafana, in these features:
#
#   node-exporter     every monitored host. Exposes node_exporter on the host's
#                     tailnet address (or loopback if it isn't in `tailnet`).
#   nvidia-gpu-exporter
#                     hosts with NVIDIA cards (node_exporter sees nothing of
#                     them). nvidia-smi based; same exposure as node-exporter.
#   process-exporter  per-process-name CPU / memory / IO (process-exporter),
#                     user processes only. Same exposure as node-exporter.
#   pdu-exporter      wall power from a Baytech RPC3-NC on a dedicated NIC of
#                     the host (`monitoring.pdu.interface`), read over telnet
#                     (_monitoring/baytech-exporter.py). Same exposure as
#                     node-exporter. The meter covers the whole unit, so only
#                     the host itself should be plugged in.
#   monitoring        the collector: Prometheus scraping `monitoring.targets`,
#                     and Grafana. Imports node-exporter itself. Defaults are
#                     hardin's local Asahi debug stack (1s scrape, loopback
#                     only); hyperion overrides them to collect the fleet, take
#                     remote writes, and serve Grafana at
#                     `monitoring.grafana.domain` (fronted by tycho's Caddy).
#   prometheus-agent  hosts that drop off the tailnet (laptops). Remote-writes
#                     this host's node metrics to the collector, catching up on
#                     reconnect instead of leaving a gap. On its own it runs
#                     Prometheus in agent mode; alongside `monitoring` (hardin's
#                     debug specialisation) agent mode yields to the local
#                     server, which does the remote write instead.
{config, ...}: let
  top = config;

  # Tailscale addresses (`tailscale status`). Prometheus targets by IP rather
  # than MagicDNS so a scrape never depends on resolver state.
  tailnet = {
    arrakis-nix = "100.82.74.104";
    hyperion-nix = "100.98.175.99";
    tycho-nix = "100.89.114.69";
  };

  # Fixed series color per host for the "Machines" overview, so a host keeps
  # its color in every panel. All four pairwise-distinct for common colour-
  # vision deficiencies on both Grafana themes (dataviz validate_palette.js,
  # --pairs all, surfaces #181b1f / #ffffff); avoids the status green/red.
  hostColors = {
    hyperion-nix = "#338ced"; # blue
    arrakis-nix = "#e76624"; # orange
    tycho-nix = "#00a888"; # aqua
    hardin-nix = "#6a4ce2"; # violet
  };

  # The host running `monitoring` with remoteWriteReceiver on.
  collector = "hyperion-nix";

  # How far behind an agent may fall and still have its backlog land: the
  # agent's WAL keeps this much, and the collector accepts samples this old.
  backlog = "24h";

  # Exporter ports, keyed by exporter (= scrape job) name. Set on the exporter
  # and used for the collector's targets, which can't read other hosts' configs.
  ports = {
    node = 9100;
    nvidia-gpu = 9835;
    smartctl = 9633;
    process = 9256;
    baytech = 9118;
  };

  # The Baytech RPC3-NC on the host running pdu-exporter: its network card is
  # 10 Mbps half-duplex only, and passed no traffic through the UniFi gateway,
  # so it sits alone on a spare NIC of the host it meters, which serves it
  # DHCP. It only asks at power-on (five requests over ~20s, then never again),
  # so the lease is infinite and the address is fixed by its MAC.
  pdu = {
    mac = "00:c0:48:32:62:86";
    address = "192.168.99.10";
    hostAddress = "192.168.99.1";
    prefixLength = 24;
  };

  # One static_config per host so `instance` is the hostname rather than
  # ip:port: that's what the dashboards' host picker shows.
  scrapeTarget = port: host: {
    targets = ["${tailnet.${host} or "127.0.0.1"}:${toString port}"];
    labels.instance = host;
  };

  # A switch that restarts tailscaled drops the tailnet address, and
  # switch-to-configuration reports a tailnet-bound exporter as failed (status
  # 4) before its 5s retry lands. Letting the bind succeed before the address
  # exists removes the race outright. Host-wide side effect: a wrong IPv4 listen
  # address in any service no longer fails at bind time, it just never receives
  # traffic.
  #
  # Host-wide and unique-valued, so it lives in a keyed module: every exporter
  # imports it, the module system includes it once.
  tailnetNonlocalBind = {
    key = "nixos-config/monitoring/tailnet-nonlocal-bind";
    imports = [
      ({
        config,
        lib,
        ...
      }: {
        boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" =
          lib.mkIf (tailnet ? ${config.networking.hostName}) 1;
      })
    ];
  };

  # A feature module running nixpkgs' `services.prometheus.exporters.<name>`,
  # exposed only to the tailnet. Keyed, like every exporter feature: hardin's
  # debug specialisation imports node-exporter twice (via prometheus-agent and
  # monitoring), and unkeyed list options (enabledCollectors, extraFlags) would
  # be concatenated twice, so node_exporter refuses the repeated flags.
  tailnetExporter = name: {
    key = "nixos-config/monitoring/tailnet-exporter-${name}";
    imports = [(tailnetExporterConfig name)];
  };
  tailnetExporterConfig = name: {
    config,
    lib,
    ...
  }: let
    addr = tailnet.${config.networking.hostName} or null;
    onTailnet = addr != null;
  in {
    imports = [tailnetNonlocalBind];

    services.prometheus.exporters.${name} = {
      enable = true;
      port = ports.${name};
      # Not 0.0.0.0: networking.nix opens 1024-65535 on every interface, which
      # would put the exporter on the LAN.
      listenAddress =
        if onTailnet
        then addr
        else "127.0.0.1";
    };

    # The tailnet address only exists once tailscaled has brought tailscale0
    # up, so binding to it can fail at boot. Retry slowly enough that systemd's
    # start limit (5 starts / 10s) never gives up on it.
    systemd.services."prometheus-${name}-exporter" = lib.mkIf onTailnet {
      after = ["tailscaled.service"];
      wants = ["tailscaled.service"];
      serviceConfig.RestartSec = "5s";
    };

    # A no-op where tailscale0 is already trusted (networking.nix); needed on
    # tycho, whose firewall only opens 80/443 publicly.
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = lib.mkIf onTailnet [ports.${name}];
  };
  # node_exporter's rapl collector (CPU package / Intel psys energy) reads
  # /sys/class/powercap/intel-rapl:*/energy_uj, which the kernel makes
  # root-only: fine-grained energy readings are a side channel (PLATYPUS,
  # CVE-2020-8694). Open them to a group only the exporter joins, not to every
  # user. Every zone, MMIO ones (intel-rapl-mmio:*, e.g. hyperion) included:
  # one unreadable zone fails the whole collector. A no-op where there's no
  # RAPL (hardin, tycho's VM).
  #
  # Applied twice. The exporter does it itself before every start, as root
  # (`+`: outside its sandbox): udev's boot-time add alone wasn't enough. On
  # hyperion's 2026-12-14 boot the rule matched intel-rapl-mmio:0 (as
  # `udevadm test` shows) but the zone stayed root-only while the MSR zones
  # handled 30ms later were fixed, so psys was missing until a manual add.
  # The udev rule stays for zones registered while the exporter runs. To
  # replay it by hand: `sudo udevadm trigger --action=add
  # --subsystem-match=powercap` (a bare trigger sends `change`, which the rule
  # ignores).
  raplAccess = {pkgs, ...}: {
    users.groups.rapl = {};
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="powercap", KERNEL=="intel-rapl*:*", RUN+="${pkgs.coreutils}/bin/chgrp rapl /sys%p/energy_uj", RUN+="${pkgs.coreutils}/bin/chmod 0440 /sys%p/energy_uj"
    '';
    systemd.services.prometheus-node-exporter.serviceConfig = {
      SupplementaryGroups = ["rapl"];
      ExecStartPre = [
        "+${pkgs.writeShellScript "rapl-access" ''
          for f in /sys/class/powercap/intel-rapl*:*/energy_uj; do
            [ -e "$f" ] || continue
            { ${pkgs.coreutils}/bin/chgrp rapl "$f" && ${pkgs.coreutils}/bin/chmod 0440 "$f"; } \
              || echo "rapl-access: $f: failed" >&2
          done
        ''}"
      ];
    };
  };
in {
  flake.modules.nixos.node-exporter = {
    key = "nixos-config/monitoring/node-exporter";
    imports = [(tailnetExporter "node") raplAccess];

    services.prometheus.exporters.node = {
      # Unit states, so failed services show up (the overview's Failed units).
      enabledCollectors = ["systemd"];
      extraFlags = [
        # drivetemp's hwmon chips (named after the SCSI device: target<h>_<c>_
        # <t>_<h>_<c>_<t>_<l>). Reading an HDD's temperature can reset its
        # spin-down timer, and node_exporter reads hwmon every scrape, which
        # would keep the drives spinning. drivetemp stays loaded for `sensors`
        # and other on-demand tools; Grafana gets HDD temperatures from SMART.
        "--collector.hwmon.chip-exclude=^target[0-9_]+$"
      ];
    };
  };

  # SMART health of every drive listed in custom.diskHealth (disk-health.nix),
  # via smartctl_exporter. Standby-safe: it calls smartctl --nocheck=standby
  # (its default), so a sleeping drive is skipped, not spun up. And it reads
  # each drive at most every 30 minutes (smartd's default check interval),
  # since any SMART read on an awake drive resets its idle timer: polling every
  # minute would keep the HDDs from ever spinning down. NVMe temperatures stay
  # live through node_exporter's hwmon.
  flake.modules.nixos.smartctl-exporter = {
    key = "nixos-config/monitoring/smartctl-exporter";
    imports = [
      ({
        config,
        lib,
        ...
      }: let
        disks = config.custom.diskHealth or {};
        hdds = disks.hddDevices or [];
        cfg = config.services.prometheus.exporters.smartctl;
      in {
        imports = [(tailnetExporter "smartctl")];

        assertions = [
          {
            # An empty list makes smartctl_exporter scan and poll every disk,
            # including transient ones.
            assertion = cfg.devices != [];
            message = "smartctl-exporter: no drives; list custom.diskHealth.{nvme,hdd}Devices (disk-health) or set services.prometheus.exporters.smartctl.devices.";
          }
        ];

        services.prometheus.exporters.smartctl = {
          # The disk-health drive lists where a host has them; hosts without
          # disk-health set devices themselves.
          devices = lib.mkDefault ((disks.nvmeDevices or []) ++ hdds);
          maxInterval = "30m";
        };

        # HDD temperatures in hwmon for `sensors`; excluded from node_exporter
        # (see node-exporter) so they're never read on a schedule. Only with
        # SATA hard drives: it does nothing for NVMe, and a kernel without it
        # (e.g. Asahi's) would leave systemd-modules-load failed.
        boot.kernelModules = lib.mkIf (hdds != []) ["drivetemp"];
      })
    ];
  };
  # Groups by command name (comm). Kernel threads have an empty cmdline, so
  # `.+` leaves them out: on arrakis they were ~640 of ~710 groups (16k series),
  # most with churning names (kworker/…). Per-thread metrics off: with them
  # each group's series roughly triple. Measured on arrakis: 70 groups, ~1.7k
  # series, ~24 MB RSS, ~0.2 s per scrape (it reads all of /proc regardless).
  flake.modules.nixos.process-exporter = {
    key = "nixos-config/monitoring/process-exporter";
    imports = [(tailnetExporter "process")];
    services.prometheus.exporters.process = {
      settings.process_names = [
        {
          name = "{{.Comm}}";
          cmdline = [".+"];
        }
      ];
      extraFlags = ["-threads=false"];
    };
  };

  flake.modules.nixos.nvidia-gpu-exporter = {
    key = "nixos-config/monitoring/nvidia-gpu-exporter";
    imports = [(tailnetExporter "nvidia-gpu")];
    services.prometheus.exporters.nvidia-gpu.extraFlags = ["--collect.compute-apps"];
  };

  flake.modules.nixos.pdu-exporter = {
    key = "nixos-config/monitoring/pdu-exporter";
    imports = [
      tailnetNonlocalBind
      ({
        config,
        lib,
        pkgs,
        ...
      }: let
        iface = config.monitoring.pdu.interface;
        addr = tailnet.${config.networking.hostName} or null;
        onTailnet = addr != null;
        exporter =
          pkgs.writers.writePython3Bin "baytech-exporter" {flakeIgnore = ["E501"];}
          (builtins.readFile ./_monitoring/baytech-exporter.py);
      in {
        options.monitoring.pdu.interface = lib.mkOption {
          type = lib.types.str;
          example = "enp69s0";
          description = "NIC the Baytech is cabled to directly, given to it alone.";
        };

        config = {
          # The address on the link, through NetworkManager like every other
          # interface. Ethernet needs carrier to activate, so it's only there
          # while the Baytech is powered: dnsmasq's bind-dynamic follows it.
          networking.networkmanager.ensureProfiles.profiles.baytech-pdu = {
            connection = {
              id = "Baytech PDU";
              type = "ethernet";
              interface-name = iface;
              autoconnect = true;
            };
            ipv4 = {
              method = "manual";
              address1 = "${pdu.hostAddress}/${toString pdu.prefixLength}";
              never-default = true;
            };
            ipv6.method = "disabled";
          };

          # DHCP for the Baytech only; DNS off. No router or DNS server given:
          # nothing but this host ever talks to it.
          services.dnsmasq = {
            enable = true;
            resolveLocalQueries = false;
            settings = {
              port = 0;
              interface = iface;
              bind-dynamic = true;
              dhcp-range = ["${pdu.address},static,255.255.255.0,infinite"];
              dhcp-host = ["${pdu.mac},${pdu.address},infinite"];
              dhcp-option = ["option:router" "option:dns-server"];
            };
          };
          # The firewall only opens 1024-65535 (networking.nix).
          networking.firewall.interfaces.${iface}.allowedUDPPorts = [67];

          # Not snmp_exporter: the unit's SNMP agent has live voltage and
          # current, but only refreshes its power reading when someone runs
          # `status` on the console (115 W over SNMP through a 51 -> 147 W
          # swing in CPU package power, while telnet read 117 -> 236 W). So
          # the exporter runs `status` itself on every scrape.
          systemd.services.prometheus-baytech-exporter = {
            description = "Prometheus exporter for the Baytech RPC3-NC (telnet)";
            wantedBy = ["multi-user.target"];
            # Same boot race as tailnetExporter: the tailnet address needs
            # tailscaled, and the retry outlasts systemd's start limit.
            after = ["network.target"] ++ lib.optional onTailnet "tailscaled.service";
            wants = lib.optional onTailnet "tailscaled.service";
            serviceConfig = {
              ExecStart = lib.escapeShellArgs [
                (lib.getExe exporter)
                "--listen"
                "${
                  if onTailnet
                  then addr
                  else "127.0.0.1"
                }:${toString ports.baytech}"
                "--target"
                pdu.address
              ];
              Restart = "always";
              RestartSec = "5s";
              DynamicUser = true;
              CapabilityBoundingSet = [""];
              NoNewPrivileges = true;
              PrivateDevices = true;
              PrivateTmp = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              ProtectClock = true;
              ProtectControlGroups = true;
              ProtectHostname = true;
              ProtectKernelLogs = true;
              ProtectKernelModules = true;
              ProtectKernelTunables = true;
              ProtectProc = "invisible";
              RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
              RestrictNamespaces = true;
              RestrictRealtime = true;
              LockPersonality = true;
              SystemCallArchitectures = "native";
              SystemCallFilter = ["@system-service" "~@privileged"];
            };
          };
          networking.firewall.interfaces.tailscale0.allowedTCPPorts = lib.mkIf onTailnet [ports.baytech];
        };
      })
    ];
  };

  flake.modules.nixos.prometheus-agent = {
    config,
    lib,
    ...
  }: let
    prom = config.services.prometheus;
  in {
    imports = [top.flake.modules.nixos.node-exporter];

    # Where this host's data ends up, for things that read it back (Atoll,
    # in the default entry, where the agent has no query API of its own).
    options.monitoring.collectorUrl = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "http://${tailnet.${collector}}:${toString prom.port}";
      description = "Prometheus HTTP API of the collector this host remote-writes to.";
    };

    config = lib.mkMerge [
      {
        # `monitoring` sets this false: a local server replaces the agent.
        services.prometheus.enableAgentMode = lib.mkDefault true;

        # In both modes. Only these jobs are shipped, so atoll's per-process
        # exporter stays local. asahi-gpu only exists in the debug entry.
        services.prometheus.remoteWrite = [
          {
            url = "${config.monitoring.collectorUrl}/api/v1/write";
            write_relabel_configs = [
              {
                source_labels = ["job"];
                regex = "node|asahi-gpu|smartctl";
                action = "keep";
              }
              # Local jobs label instance as 127.0.0.1:port; on the collector
              # every series from this host should read as the host.
              {
                target_label = "instance";
                replacement = config.networking.hostName;
              }
            ];
          }
        ];
      }

      # In both modes: the debug entry's local server (monitoring) only
      # scrapes node by default.
      (lib.mkIf prom.exporters.smartctl.enable {
        services.prometheus.scrapeConfigs = [
          {
            job_name = "smartctl";
            static_configs = [(scrapeTarget ports.smartctl config.networking.hostName)];
          }
        ];
      })

      (lib.mkIf prom.enableAgentMode {
        services.prometheus = {
          enable = true;
          # The agent serves only its own status page; nothing scrapes it.
          listenAddress = "127.0.0.1";
          globalConfig.scrape_interval = "15s";
          scrapeConfigs = [
            {
              job_name = "node";
              static_configs = [(scrapeTarget ports.node config.networking.hostName)];
            }
          ];
          extraFlags = ["--storage.agent.retention.max-time=${backlog}"];
        };
      })
    ];
  };

  flake.modules.nixos.monitoring = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.monitoring;
    grafanaDataDir = config.services.grafana.dataDir;
    grafanaPort = config.services.grafana.settings.server.http_port;

    nodeExporterFull = pkgs.fetchurl {
      url = "https://raw.githubusercontent.com/rfmoz/grafana-dashboards/99a25cc154c21c4fcbae1aa24352bf1b6764d847/prometheus/node-exporter-full.json";
      hash = "sha256-3+opah4hCqZoGXYU03CLVnGKmb53lKHCwBLNUdp+y4k=";
    };

    # The dashboards shipped with the nixpkgs exporter's version (1.15.1).
    nvidiaDashboard = file: hash:
      pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/utkuozdemir/nvidia_gpu_exporter/87afc069c5ce6a37b13db58989ec0f30d9b87217/charts/nvidia-gpu-exporter/dashboards/${file}";
        inherit hash;
      };

    # Every provisioned dashboard opens on Grafana's "Auto" refresh (interval
    # from the time range and panel width, floored at min_refresh_interval)
    # instead of whatever each upstream JSON hard-codes.
    withAutoRefresh = name: src:
      pkgs.runCommand name {nativeBuildInputs = [pkgs.jq];} ''
        jq '.refresh = "auto"' ${src} > $out
      '';

    # grafana.com's "Named processes" (249, rev 2: the only one, from 2016),
    # for process-exporter. Exported for UI import, so its datasource is a
    # ${DS_PROMETHEUS} input that file provisioning never fills in; point it at
    # the provisioned uid. It also has no host picker, so add one and filter
    # every query (and the process list) by it.
    namedProcesses = pkgs.runCommand "named-processes.json" {
      nativeBuildInputs = [pkgs.jq];
      src = pkgs.fetchurl {
        url = "https://grafana.com/api/dashboards/249/revisions/2/download";
        hash = "sha256-fX+krJmDDSwC87Xoecy70vUnLdOQ8sKkXPppgQy/FVE=";
      };
      filter = ''
        del(.__inputs, .__requires, .id)
        | .uid = "named-processes"
        | walk(if . == "''${DS_PROMETHEUS}" then {type: "prometheus", uid: "prometheus"} else . end)
        | walk(if type == "string" then gsub("groupname=~\"\\$processes\""; "instance=\"$host\", groupname=~\"$processes\"") else . end)
        | .templating.list |= map(if .name == "processes" then .query = "label_values(namedprocess_namegroup_cpu_seconds_total{instance=\"$host\"},groupname)" else . end)
        | .templating.list = [{
            name: "host", label: "Host", type: "query", refresh: 1, sort: 1,
            datasource: {type: "prometheus", uid: "prometheus"},
            query: "label_values(namedprocess_namegroup_num_procs, instance)",
            multi: false, includeAll: false, hide: 0, options: [], current: {}
          }] + .templating.list
      '';
      passAsFile = ["filter"];
    } ''
      jq -f "$filterPath" "$src" > $out
    '';

    drives = pkgs.writeText "drives.json" (builtins.toJSON (import ./_monitoring/drives-dashboard.nix));

    fleetOverview = pkgs.writeText "fleet-overview.json" (builtins.toJSON (import ./_monitoring/fleet-overview-dashboard.nix {inherit hostColors;}));

    dashboards = lib.mapAttrs withAutoRefresh (
      {
        "fleet-overview.json" = fleetOverview;
        "node-exporter-full.json" = nodeExporterFull;
      }
      // lib.optionalAttrs cfg.appleSiliconDashboard {"apple-silicon.json" = appleSilicon;}
      // lib.optionalAttrs (cfg.targets ? smartctl) {"drives.json" = drives;}
      // lib.optionalAttrs (cfg.targets ? process) {"named-processes.json" = namedProcesses;}
      // lib.optionalAttrs (cfg.targets ? nvidia-gpu) {
        "nvidia-gpu-metrics.json" = nvidiaDashboard "nvidia-gpu-metrics.json" "sha256-sJJlq8vLw560FFPWQneJTvhH4h6HZ0A+oKnyL5mKm1Q=";
        "nvidia-gpu-overview.json" = nvidiaDashboard "nvidia-gpu-overview.json" "sha256-dOiffWVVA/DoDiiUbUyv0FtUook42HIiOBHkiLXrgOE=";
      }
    );

    appleSilicon = pkgs.writeText "apple-silicon.json" (builtins.toJSON (import ./_monitoring/apple-silicon-dashboard.nix));

    prom = config.services.prometheus;
    tailnetAddr = tailnet.${config.networking.hostName};

    # Mirrors nixpkgs' (private) filterValidPrometheus: option submodules leave
    # unset fields as null, which Prometheus would read as explicit values.
    clean = x:
      if lib.isAttrs x
      then lib.mapAttrs (_: clean) (lib.filterAttrs (n: v: n != "_module" && v != null) x)
      else if lib.isList x
      then map clean x
      else x;

    # Grafana's own files, created once on first start and kept in its state
    # dir. admin_password is only read when Grafana creates its database, so
    # an existing install keeps whatever password it already has.
    generatedSecrets = ["secret_key" "admin_password"];
  in {
    imports = [top.flake.modules.nixos.node-exporter];

    options.monitoring = {
      scrapeInterval = lib.mkOption {
        type = lib.types.str;
        default = "1s";
        description = "Prometheus scrape interval, and Grafana's minimum refresh.";
      };

      targets = lib.mkOption {
        type = with lib.types; attrsOf (listOf str);
        default = {node = [config.networking.hostName];};
        example = {
          node = ["arrakis-nix" "hyperion-nix"];
          nvidia-gpu = ["arrakis-nix"];
        };
        description = "Scrape job (an exporter in `ports`) to the hostnames running it; addresses come from the tailnet table.";
      };

      appleSiliconDashboard = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Provision the Apple Silicon (macsmc) dashboard.";
      };

      remoteWriteReceiver = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Accept remote writes from prometheus-agent hosts over the tailnet.";
      };

      retentionSize = lib.mkOption {
        type = lib.types.str;
        default = "4GB";
        description = "Cap on Prometheus' TSDB size; whichever of this and 30 days is hit first wins.";
      };

      grafana.domain = lib.mkOption {
        type = with lib.types; nullOr str;
        default = null;
        example = "grafana.garrettgr.net";
        description = "Public hostname to serve Grafana on through nginx; null keeps it local.";
      };
    };

    config = lib.mkMerge [
      {
        services.prometheus = {
          enable = true;
          enableAgentMode = false;
          listenAddress = "127.0.0.1";
          retentionTime = "30d";
          extraFlags = ["--storage.tsdb.retention.size=${cfg.retentionSize}"];
          globalConfig.scrape_interval = cfg.scrapeInterval;
          scrapeConfigs =
            lib.mapAttrsToList (job: hosts:
              {
                job_name = job;
                static_configs = map (scrapeTarget ports.${job}) hosts;
              })
            cfg.targets;
        };

        services.grafana = {
          enable = true;
          declarativePlugins = [pkgs.grafanaPlugins.prometheus];
          settings = {
            server = {
              http_addr = "127.0.0.1";
              http_port = 3001;
            };
            security = {
              secret_key = "$__file{${grafanaDataDir}/secret_key}";
              admin_user = top.flake.user.name;
              admin_password = "$__file{${grafanaDataDir}/admin_password}";
            };
            users.allow_sign_up = false;
            "auth.anonymous".enabled = false;
            dashboards = {
              min_refresh_interval = cfg.scrapeInterval;
              # The same file is also provisioned, so it's listed and searchable.
              default_home_dashboard_path = "${dashboards."fleet-overview.json"}";
            };
            analytics.reporting_enabled = false;
          };

          provision = {
            enable = true;
            datasources.settings.datasources = [
              {
                name = "Prometheus";
                type = "prometheus";
                uid = "prometheus";
                url = "http://127.0.0.1:${toString config.services.prometheus.port}";
                isDefault = true;
                # Lets $__rate_interval shrink to match the scrape interval.
                jsonData.timeInterval = cfg.scrapeInterval;
              }
            ];
            dashboards.settings.providers = [
              {
                name = "default";
                options.path = pkgs.linkFarm "grafana-dashboards" dashboards;
              }
            ];
          };
        };

        systemd.services.grafana.serviceConfig.ExecStartPre = [
          (pkgs.writeShellScript "grafana-generated-secrets" ''
            umask 077
            for name in ${lib.escapeShellArgs generatedSecrets}; do
              f=${grafanaDataDir}/$name
              [ -s "$f" ] || ${lib.getExe pkgs.openssl} rand -hex 32 > "$f"
            done
          '')
        ];
      }

      (lib.mkIf cfg.remoteWriteReceiver {
        services.prometheus = {
          # Loopback stays the main address (Grafana); the tailnet one is a
          # second listener, not 0.0.0.0, because Prometheus has no auth and
          # networking.nix opens high ports to the LAN.
          extraFlags = [
            "--web.enable-remote-write-receiver"
            "--web.listen-address=${tailnetAddr}:${toString prom.port}"
          ];

          # An agent's backlog after time offline is older than the head
          # block accepts (~1h behind the newest sample), so it needs an
          # out-of-order window. nixpkgs can't express `storage`, so write the
          # whole file: every section its generated promConfig has, from the
          # same options, plus `storage`. Re-check against
          # nixos/modules/services/monitoring/prometheus/default.nix when
          # bumping nixpkgs. promtool (checkConfig) also validates rule_files.
          configText = builtins.toJSON {
            global = clean prom.globalConfig;
            scrape_configs = clean prom.scrapeConfigs;
            remote_write = clean prom.remoteWrite;
            remote_read = clean prom.remoteRead;
            rule_files =
              map toString prom.ruleFiles
              ++ lib.optional (prom.rules != [])
              (toString (pkgs.writeText "prometheus.rules" (lib.concatStringsSep "\n" prom.rules)));
            alerting.alertmanagers = clean prom.alertmanagers;
            storage.tsdb.out_of_order_time_window = backlog;
          };
        };

        # Same boot race as node-exporter: the tailnet address may not exist
        # yet when Prometheus starts.
        systemd.services.prometheus = {
          after = ["tailscaled.service"];
          wants = ["tailscaled.service"];
          serviceConfig.RestartSec = "5s";
        };
      })

      (lib.mkIf (cfg.grafana.domain != null) {
        services.grafana.settings = {
          server = {
            domain = cfg.grafana.domain;
            root_url = "https://${cfg.grafana.domain}/";
          };
          # Only ever reached over https once public (TLS ends at tycho).
          security.cookie_secure = true;
        };

        # Same shape as hyperion's other public vhosts: tycho's Caddy terminates
        # TLS and proxies plain HTTP over the tailnet to this nginx.
        services.nginx = {
          enable = true;
          virtualHosts.${cfg.grafana.domain}.locations."/" = {
            proxyPass = "http://127.0.0.1:${toString grafanaPort}";
            proxyWebsockets = true; # Grafana Live
            recommendedProxySettings = true;
          };
        };
      })
    ];
  };
}
