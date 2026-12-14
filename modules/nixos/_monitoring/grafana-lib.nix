# Shared pieces of the hand-written dashboards (fleet overview, drives).
rec {
  datasource = {
    type = "prometheus";
    uid = "prometheus";
  };

  # Status colors, reserved for state and never used for a series identity.
  # Every cell that uses them also shows its value or a label.
  good = "#0aac23";
  warning = "#fbb315";
  critical = "#dc3c3d";

  # Higher is worse: good below warn, warning from warn, critical from crit.
  thresholds = warn: crit: {
    mode = "absolute";
    steps = [
      {
        color = good;
        value = null;
      }
      {
        color = warning;
        value = warn;
      }
      {
        color = critical;
        value = crit;
      }
    ];
  };

  # Lower is worse (e.g. NVMe available spare): critical below crit, warning
  # below warn, good from warn up.
  thresholdsLow = crit: warn: {
    mode = "absolute";
    steps = [
      {
        color = critical;
        value = null;
      }
      {
        color = warning;
        value = crit;
      }
      {
        color = good;
        value = warn;
      }
    ];
  };

  refIds = ["A" "B" "C" "D" "E" "F" "G" "H" "I" "J" "K" "L" "M" "N" "O" "P"];

  # One row per key: instant queries, each reduced to the key labels (plus any
  # label in `keys` that only one query carries, e.g. an info metric's
  # model_name), merged on those labels.
  #
  #   columns: [{name; expr; field ? {}; hidden ? false}]. field holds Grafana
  #            field-config properties (unit, decimals, thresholds, mappings,
  #            noValue, description, ...) plus `width` and `custom` (cell
  #            options). hidden: queried for its labels, value not shown.
  #   keys:    [{label; name; width ? null}], leftmost columns, in order.
  #   hide:    labels present in the results but not shown.
  mergedTable = {
    title,
    gridPos,
    columns,
    keys,
    hide ? [],
    extraOverrides ? [],
    sortBy ? [],
    cellHeight ? "sm",
  }: let
    indexed = builtins.genList (i: (builtins.elemAt columns i) // {refId = builtins.elemAt refIds i;}) (builtins.length columns);
    nKeys = builtins.length keys;
    fieldProps = field: let
      flat = builtins.removeAttrs field ["custom" "width"];
    in
      map (k: {
        id = k;
        value = flat.${k};
      }) (builtins.attrNames flat)
      ++ (
        if field ? width
        then [
          {
            id = "custom.width";
            value = field.width;
          }
        ]
        else []
      )
      ++ (
        if field ? custom
        then [
          {
            id = "custom.cellOptions";
            value = field.custom.cellOptions;
          }
        ]
        else []
      );
  in {
    type = "table";
    inherit title datasource gridPos;
    targets =
      map (c: {
        inherit datasource;
        inherit (c) expr refId;
        instant = true;
        range = false;
        format = "table";
      })
      indexed;
    transformations = [
      {
        id = "merge";
        options = {};
      }
      {
        id = "organize";
        options = {
          excludeByName =
            {Time = true;}
            // builtins.listToAttrs (map (l: {
                name = l;
                value = true;
              })
              hide)
            // builtins.listToAttrs (map (c: {
              name = "Value #${c.refId}";
              value = true;
            }) (builtins.filter (c: c.hidden or false) indexed));
          indexByName =
            builtins.listToAttrs (builtins.genList (i: {
                name = (builtins.elemAt keys i).label;
                value = i;
              })
              nKeys)
            // builtins.listToAttrs (builtins.genList (i: {
                name = "Value #${builtins.elemAt refIds i}";
                value = nKeys + i;
              })
              (builtins.length columns));
          renameByName =
            builtins.listToAttrs (map (k: {
                name = k.label;
                value = k.name;
              })
              keys)
            // builtins.listToAttrs (map (c: {
                name = "Value #${c.refId}";
                value = c.name;
              })
              indexed);
        };
      }
    ];
    options = {
      showHeader = true;
      inherit cellHeight sortBy;
    };
    fieldConfig = {
      defaults.custom.align = "auto";
      overrides =
        map (k: {
          matcher = {
            id = "byName";
            options = k.name;
          };
          properties = fieldProps (
            if (k.width or null) != null
            then {inherit (k) width;}
            else {}
          );
        }) (builtins.filter (k: (k.width or null) != null) keys)
        ++ extraOverrides
        ++ map (c: {
          matcher = {
            id = "byName";
            options = c.name;
          };
          properties = fieldProps (c.field or {});
        }) (builtins.filter (c: !(c.hidden or false) && (c.field or {}) != {}) indexed);
    };
  };
}
