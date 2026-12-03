# `screenshot <hyprshot args>` (e.g. `-m region -z`): capture first, then ask for a name
#   Enter (empty) -> save under the capture's date & time
#   Enter (text)  -> save under that name
#   Escape        -> don't save
# Every path copies to the clipboard
#
# `screenshot --annotate <hyprshot args>`: edit in satty before naming
#   Enter  -> continue to the name prompt
#   Escape -> discard, so an unredacted image never reaches the clipboard
#
# `screenshot-text <hyprshot args>`: OCR the capture to the clipboard
{pkgs, ...}: let
  # all languages is ~1 GB
  tesseract = pkgs.tesseract.override {enableLanguages = ["eng"];};
in {
  home.packages = [
    (pkgs.writeShellApplication {
      name = "screenshot";
      runtimeInputs = with pkgs; [hyprshot satty wofi wl-clipboard libnotify coreutils];
      text = ''
        dir="$HOME/Pictures/Screenshots"
        work="$(mktemp -d)"
        trap 'rm -rf "$work"' EXIT
        tmp="$work/capture.png"

        annotate=0
        if [ "''${1:-}" = "--annotate" ]; then
          annotate=1
          shift
        fi

        hyprshot "$@" --silent --raw | cat > "$tmp" || true
        stamp="$(date +%Y-%m-%d-%H%M%S)"

        [ -s "$tmp" ] || exit 0

        if [ "$annotate" -eq 1 ]; then
          satty --filename "$tmp" --output-filename "$work/annotated.png" \
            --actions-on-enter save-to-file --actions-on-escape exit --early-exit all \
            --copy-command "wl-copy --type image/png" --disable-notifications
          tmp="$work/annotated.png"
          [ -s "$tmp" ] || exit 0
        fi

        save=1
        name="$(wofi --dmenu --prompt "Name (empty: $stamp)" --lines 1 --width 500 --cache-file /dev/null < /dev/null)" || save=0

        wl-copy --type image/png < "$tmp"

        if [ "$save" -eq 0 ]; then
          notify-send -a Screenshot "Screenshot copied" "Not saved to disk"
          exit 0
        fi

        name="''${name%.png}"
        name="''${name//\//-}"
        name="''${name:-$stamp}"

        file="$dir/$name.png"
        n=1
        while [ -e "$file" ]; do
          file="$dir/$name-$n.png"
          n=$((n + 1))
        done

        if mkdir -p "$dir" && install -m 644 "$tmp" "$file"; then
          notify-send -a Screenshot -i "$file" "Screenshot saved" "''${file##*/}"
        else
          notify-send -a Screenshot -u critical "Screenshot not saved" "It is still on the clipboard"
          exit 1
        fi
      '';
    })

    (pkgs.writeShellApplication {
      name = "screenshot-text";
      runtimeInputs = [tesseract] ++ (with pkgs; [hyprshot wl-clipboard libnotify coreutils]);
      text = ''
        tmp="$(mktemp --suffix=.png)"
        trap 'rm -f "$tmp"' EXIT

        hyprshot "$@" --silent --raw | cat > "$tmp" || true

        [ -s "$tmp" ] || exit 0

        text="$(tesseract "$tmp" - -l eng -c page_separator= 2>/dev/null)" || text=""

        if [ -z "''${text//[[:space:]]/}" ]; then
          notify-send -a Screenshot "No text found"
          exit 0
        fi

        printf '%s' "$text" | wl-copy --type text/plain
        notify-send -a Screenshot "Text copied" "''${#text} characters"
      '';
    })
  ];
}
