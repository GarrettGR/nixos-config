# brightness: per-output brightness for the focused (or a named) output.
#
#   brightness [-o OUTPUT|all] get           level in percent
#   brightness [-o OUTPUT|all] set PCT
#   brightness [-o OUTPUT|all] up|down [STEP]   default step 5
#   brightness list [--json]                 every output: method and level
#   brightness rescan                        forget the cached DDC bus map
#
# Each output is driven by exactly one method, picked in this order:
#   backlight  built-in panels (eDP/LVDS/DSI) with a /sys/class/backlight device
#   ddc        external monitors that answer DDC/CI (real backlight, ~100-200 ms/call)
#   gamma      anything else, via wl-gammarelay-rs's per-output gamma ramps
#   none       nothing available (e.g. Asahi, which has no gamma LUTs)
#
# Stage 2 replaces this with a daemon; its D-Bus interface mirrors this CLI:
# one object per output (Name, Description, Method, Level 0..1, Set, Adjust,
# PropertiesChanged), and this CLI becomes a thin client of it.
#
# DDC and GAMMA (0/1) are set by the Nix wrapper.

STATE="${XDG_RUNTIME_DIR:-/tmp}/brightness"
mkdir -p "$STATE"

GAMMA_MIN=10 # gamma at 0 is a black screen with no way to see what you're doing

usage() {
  cat >&2 <<'USAGE'
usage: brightness [-o OUTPUT|all] get|set PCT|up [STEP]|down [STEP]
       brightness list [--json]
       brightness rescan
OUTPUT defaults to the focused output.
USAGE
}

die() {
  echo "brightness: $*" >&2
  exit 1
}

# ---- outputs ---------------------------------------------------------------

monitors() { hyprctl -j monitors; }

resolve_outputs() { # $1: "" (focused) | all | NAME
  case "$1" in
    "") monitors | jq -r '.[] | select(.focused) | .name' ;;
    all) monitors | jq -r '.[].name' ;;
    *) echo "$1" ;;
  esac
}

# ---- backlight -------------------------------------------------------------

backlight_dev() {
  local d
  for d in /sys/class/backlight/*; do
    [ -e "$d/brightness" ] && {
      basename "$d"
      return 0
    }
  done
  return 1
}

# -e4: perceptual curve, same feel as the old brightnessctl binds.
backlight_get() { brightnessctl -c backlight -d "$1" -e4 -m info | cut -d, -f4 | tr -d %; }
backlight_set() { brightnessctl -q -c backlight -d "$1" -e4 -n2 set "$2%"; }
backlight_adjust() { # dev, signed step
  if [ "$2" -ge 0 ]; then
    brightnessctl -q -c backlight -d "$1" -e4 -n2 set "$2%+"
  else
    brightnessctl -q -c backlight -d "$1" -e4 -n2 set "${2#-}%-"
  fi
}

# ---- ddc -------------------------------------------------------------------

i2c_usable() {
  local d
  for d in /dev/i2c-*; do
    [ -r "$d" ] && [ -w "$d" ] && echo "$d"
  done
  return 0
}

# Bus map ("OUTPUT BUS", BUS "-" for monitors that don't answer DDC/CI),
# cached per set of connected monitors and usable i2c buses (so gaining the
# i2c group invalidates it): `ddcutil detect` takes seconds.
ddc_map() {
  local key map
  key=$({
    hyprctl -j monitors all | jq -r '[.[] | "\(.name)=\(.description)"] | sort | join(";")'
    i2c_usable
  } | md5sum | cut -d' ' -f1)
  map="$STATE/ddcmap-$key"
  if [ ! -e "$map" ]; then
    (
      flock 8
      [ -e "$map" ] && exit 0
      rm -f "$STATE"/ddcmap-* "$STATE"/ddcval-*
      [ -n "$(i2c_usable)" ] || {
        : >"$map"
        exit 0
      }
      ddcutil detect 2>/dev/null | awk '
        /^Display [0-9]+/   { valid = 1; bus = ""; next }
        /^[A-Z][a-z]+ display/ { valid = 0; bus = ""; next }
        /I2C bus:/          { bus = $NF; sub(/.*i2c-/, "", bus) }
        /DRM[_ ]connector:/ {
          c = $NF; sub(/^card[0-9]+-/, "", c)
          print c, (valid && bus != "" ? bus : "-")
        }' >"$map.tmp" || true
      mv "$map.tmp" "$map"
    ) 8>"$STATE/detect.lock"
  fi
  echo "$map"
}

ddc_bus() {
  local map
  map=$(ddc_map)
  awk -v o="$1" '$1 == o && $2 != "-" { print $2; f = 1 } END { exit !f }' "$map"
}

# "CUR MAX" for VCP 0x10 (luminance). Values we wrote stay trusted for 10 s
# so held keys don't pay a read on every step.
ddc_read() {
  local f="$STATE/ddcval-$1"
  if [ -n "$(find "$f" -newermt '-10 seconds' 2>/dev/null)" ]; then
    cat "$f"
  else
    local v
    v=$(ddcutil --bus "$1" getvcp 10 --brief | awk '$1 == "VCP" { print $4, $5 }') || true
    [ -n "$v" ] && echo "$v" >"$f"
    echo "$v"
  fi
}

ddc_get() {
  local cur max
  read -r cur max < <(ddc_read "$1")
  [ -n "${max:-}" ] && [ "$max" -gt 0 ] || die "ddc: no reply from bus $1"
  echo $(((cur * 100 + max / 2) / max))
}

ddc_set() {
  local cur max v
  read -r cur max < <(ddc_read "$1")
  [ -n "${max:-}" ] && [ "$max" -gt 0 ] || die "ddc: no reply from bus $1"
  v=$((($2 * max + 50) / 100))
  [ "$v" = "$cur" ] && return 0
  ddcutil --bus "$1" --noverify setvcp 10 "$v"
  echo "$v $max" >"$STATE/ddcval-$1"
}

# ---- gamma -----------------------------------------------------------------

gamma_path() { echo "/outputs/${1//-/_}"; }
gamma_has() { busctl --user introspect rs.wl-gammarelay "$(gamma_path "$1")" rs.wl.gammarelay >/dev/null 2>&1; }
gamma_get() {
  busctl --user get-property rs.wl-gammarelay "$(gamma_path "$1")" rs.wl.gammarelay Brightness |
    awk '{ printf "%d\n", $2 * 100 + 0.5 }'
}
gamma_set() {
  local p=$2
  [ "$p" -lt "$GAMMA_MIN" ] && p=$GAMMA_MIN
  busctl --user set-property rs.wl-gammarelay "$(gamma_path "$1")" rs.wl.gammarelay Brightness \
    d "$(awk -v p="$p" 'BEGIN { print p / 100 }')"
}

# ---- dispatch --------------------------------------------------------------

method_of() { # output -> "backlight DEV" | "ddc BUS" | "gamma" | "none"
  local dev bus
  case "$1" in
    eDP-* | LVDS-* | DSI-*)
      if dev=$(backlight_dev); then
        echo "backlight $dev"
        return
      fi
      ;;
  esac
  if [ "$DDC" = 1 ] && bus=$(ddc_bus "$1"); then
    echo "ddc $bus"
    return
  fi
  if [ "$GAMMA" = 1 ] && gamma_has "$1"; then
    echo gamma
    return
  fi
  echo none
}

clamp() {
  local v=$1
  [ "$v" -lt 0 ] && v=0
  [ "$v" -gt 100 ] && v=100
  echo "$v"
}

level_get() { # method arg output
  case "$1" in
    backlight) backlight_get "$2" ;;
    ddc) ddc_get "$2" ;;
    gamma) gamma_get "$3" ;;
    *) return 1 ;;
  esac
}

level_set() { # method arg output pct
  case "$1" in
    backlight) backlight_set "$2" "$4" ;;
    ddc) ddc_set "$2" "$4" ;;
    gamma) gamma_set "$3" "$4" ;;
  esac
}

# Runs one verb on one output; prints the resulting level.
run() { # output verb [value]
  local out=$1 verb=$2 val=${3:-} method arg cur
  read -r method arg < <(method_of "$out")
  if [ "$method" = none ]; then
    echo "brightness: $out: no brightness control available" >&2
    return 1
  fi

  if [ "$verb" != get ]; then
    # One change per output at a time; held keys drop steps rather than
    # queueing slow DDC writes behind each other.
    exec 9>"$STATE/lock-$out"
    flock -n 9 || return 0
  fi

  case "$verb" in
    get) ;;
    set) level_set "$method" "$arg" "$out" "$(clamp "$val")" ;;
    up | down)
      local step=${val:-5}
      [ "$verb" = down ] && step=$((-step))
      if [ "$method" = backlight ]; then
        backlight_adjust "$arg" "$step"
      else
        cur=$(level_get "$method" "$arg" "$out")
        level_set "$method" "$arg" "$out" "$(clamp $((cur + step)))"
      fi
      ;;
  esac
  level_get "$method" "$arg" "$out"
}

list() {
  local json=${1:-} name desc method arg level
  monitors | jq -r '.[] | "\(.name)\t\(.description)"' | while IFS=$'\t' read -r name desc; do
    read -r method arg < <(method_of "$name")
    level=$(level_get "$method" "${arg:-}" "$name" 2>/dev/null || echo null)
    if [ "$json" = --json ]; then
      jq -nc --arg name "$name" --arg desc "$desc" --arg method "$method" --argjson level "$level" \
        '{name: $name, description: $desc, method: $method, level: $level}'
    else
      printf '%-10s %-10s %5s  %s\n' "$name" "$method" "${level/null/-}" "$desc"
    fi
  done | if [ "$json" = --json ]; then jq -s .; else cat; fi
}

# ---- main ------------------------------------------------------------------

target=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o | --output)
      target=${2:?}
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) break ;;
  esac
done

verb=${1:-get}
shift || true

case "$verb" in
  list)
    list "${1:-}"
    exit
    ;;
  rescan)
    rm -f "$STATE"/ddcmap-* "$STATE"/ddcval-*
    exit
    ;;
  get | up | down) ;;
  set) [[ "${1:-}" =~ ^[0-9]+$ ]] || die "set needs a percentage" ;;
  *)
    usage
    exit 2
    ;;
esac
[ -z "${1:-}" ] || [[ "$1" =~ ^[0-9]+$ ]] || die "not a number: $1"

status=0
while read -r out; do
  [ -n "$out" ] || continue
  if [ "$target" = all ]; then
    printf '%s ' "$out"
  fi
  run "$out" "$verb" "${1:-}" || status=1
done < <(resolve_outputs "$target")
exit "$status"
