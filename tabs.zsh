################# Multi-screen tab-workflow launcher
# Open a named set of browser tabs across multiple monitors in ONE command.
#
#   tabs run <name> [--screen X] [--dry-run]   open a workflow
#   tabs ls                                     list workflows
#   tabs edit <name>                            edit a workflow file
#   tabs new <name>                             create a workflow from the template
#   screen-bounds <name>                        save the front Chrome window's bounds
#   pm [...]                                    shortcut for: tabs run pm
#
# Workflow files live in $TABS_DIR as <name>.tabs (plain text):
#   # ...                       comment / blank line  -> ignored
#   @window screen=NAME         start a window placed on screen NAME (screens.conf)
#   @window bounds=x1,y1,x2,y2  start a window at explicit pixel bounds
#   <url>                       a tab in the current window (one URL per line)
# URLs before the first @window go into a single default-position window.
#
# Screen map: $TABS_DIR/screens.conf   ->   NAME=x1,y1,x2,y2  (global pixels)
# Note: the `tabs` function shadows the rarely-used /usr/bin/tabs utility.

TABS_DIR="${TABS_DIR:-$HOME/.config/tab-workflows}"
TABS_BROWSER="${TABS_BROWSER:-Google Chrome}"

# Window ids created by the most recent open. _tabs_open_window appends here so
# callers (e.g. the pm toggle) can remember exactly which windows they opened.
typeset -ga TABS_LAST_WINDOW_IDS

# Resolve a screen NAME (or 1-based index) to "x1,y1,x2,y2" from screens.conf.
_tabs_screen_bounds() {
  local key="$1" conf="$TABS_DIR/screens.conf" line n=0
  [[ -f "$conf" ]] || return 1
  if [[ "$key" == <-> ]]; then            # numeric -> Nth real entry
    while IFS= read -r line; do
      [[ "$line" == \#* || -z "${line//[[:space:]]/}" || "$line" != *=* ]] && continue
      (( ++n == key )) && { print -- "${${line#*=}// /}"; return 0; }
    done < "$conf"
    return 1
  fi
  line=$(grep -E "^[[:space:]]*${key}[[:space:]]*=" "$conf" 2>/dev/null | head -1)
  [[ -z "$line" ]] && return 1
  print -- "${${line#*=}// /}"
}

# Open ONE browser window: bounds ("" = don't position) followed by its URLs.
_tabs_open_window() {
  local bounds="$1"; shift
  local -a urls=("$@")
  (( ${#urls} )) || return 0
  local hasB=0 x1=0 y1=0 x2=0 y2=0
  if [[ -n "$bounds" ]]; then
    IFS=, read -r x1 y1 x2 y2 <<< "$bounds"
    hasB=1
  fi
  local osa="on run argv
  set hasB to (item 1 of argv)
  tell application \"$TABS_BROWSER\"
    activate
    set w to make new window
    set theID to id of w
    try
      if hasB is \"1\" then
        set bounds of w to {(item 2 of argv) as integer, (item 3 of argv) as integer, (item 4 of argv) as integer, (item 5 of argv) as integer}
      end if
    end try
    try
      set URL of active tab of w to (item 6 of argv)
      repeat with i from 7 to (count of argv)
        tell w to make new tab at end of tabs with properties {URL:(item i of argv)}
      end repeat
    end try
    return theID
  end tell
end run"
  local wid
  wid=$(osascript -e "$osa" "$hasB" "$x1" "$y1" "$x2" "$y2" "${urls[@]}")
  [[ "$wid" == <-> ]] && TABS_LAST_WINDOW_IDS+=("$wid")
}

_tabs_run() {
  local name="" override="" dry=0
  while (( $# )); do
    case "$1" in
      --screen)    override="$2"; shift 2 ;;
      --screen=*)  override="${1#*=}"; shift ;;
      --dry-run|-n) dry=1; shift ;;
      -h|--help)   _tabs_usage; return 0 ;;
      -*)          print "tabs run: unknown flag $1" >&2; return 1 ;;
      *)           name="$1"; shift ;;
    esac
  done
  [[ -z "$name" ]] && { print "usage: tabs run <name> [--screen X] [--dry-run]" >&2; return 1; }
  local file="$TABS_DIR/$name.tabs"
  [[ -f "$file" ]] || { print "tabs: no workflow '$name' ($file)" >&2; return 1; }

  # Parse the file into window groups.
  local -a grp_spec grp_urls
  local g=0 line trimmed rest
  while IFS= read -r line || [[ -n "$line" ]]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"        # strip leading whitespace
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"   # strip trailing whitespace
    [[ -z "$trimmed" || "$trimmed" == '#'* ]] && continue
    if [[ "$trimmed" == '@window'* ]]; then
      (( g++ )); grp_urls[g]=""
      rest="${trimmed#@window}"
      rest="${rest#"${rest%%[![:space:]]*}"}"
      grp_spec[g]="$rest"
      continue
    fi
    (( g == 0 )) && { g=1; grp_urls[1]=""; grp_spec[1]=""; }
    [[ -n "${grp_urls[g]}" ]] && grp_urls[g]+=$'\n'
    grp_urls[g]+="$trimmed"
  done < "$file"
  (( g == 0 )) && { print "tabs: '$name' has no URLs" >&2; return 1; }

  # --screen override: merge everything into one window on that screen.
  if [[ -n "$override" ]]; then
    local ob; ob=$(_tabs_screen_bounds "$override")
    [[ -z "$ob" ]] && { print "tabs: --screen '$override' not in screens.conf" >&2; return 1; }
    local -a all; local i
    for (( i=1; i<=g; i++ )); do [[ -n "${grp_urls[i]}" ]] && all+=("${(f)grp_urls[i]}"); done
    if (( dry )); then
      print "DRY: 1 window on '$override' [$ob]"; printf '  %s\n' "${all[@]}"; return 0
    fi
    _tabs_open_window "$ob" "${all[@]}"; return 0
  fi

  # Per-group: one window each, placed by its screen=/bounds= spec.
  local i spec sname bounds label
  for (( i=1; i<=g; i++ )); do
    [[ -z "${grp_urls[i]}" ]] && continue
    spec="${grp_spec[i]}"; bounds=""; label="(default position)"
    if [[ "$spec" == screen=* ]]; then
      sname="${spec#screen=}"; sname="${sname%% *}"
      bounds=$(_tabs_screen_bounds "$sname")
      if [[ -z "$bounds" ]]; then
        print "tabs: warning: screen '$sname' not in screens.conf -> opening unplaced" >&2
        label="screen '$sname' (UNRESOLVED)"
      else
        label="screen '$sname' [$bounds]"
      fi
    elif [[ "$spec" == bounds=* ]]; then
      bounds="${${spec#bounds=}%% *}"; bounds="${bounds// /}"; label="bounds [$bounds]"
    fi
    local -a wurls=("${(f)grp_urls[i]}")
    if (( dry )); then
      print "DRY: window $i -> $label"; printf '  %s\n' "${wurls[@]}"; continue
    fi
    _tabs_open_window "$bounds" "${wurls[@]}"
  done
}

_tabs_ls() {
  local f found=0
  for f in "$TABS_DIR"/*.tabs(N); do
    [[ "${f:t}" == _* ]] && continue          # skip _template.tabs
    found=1; print -- "${f:t:r}"
  done
  (( found )) || print "(no workflows in $TABS_DIR)"
}

_tabs_edit() {
  [[ -z "$1" ]] && { print "usage: tabs edit <name>" >&2; return 1; }
  ${EDITOR:-nano} "$TABS_DIR/$1.tabs"
}

_tabs_new() {
  [[ -z "$1" ]] && { print "usage: tabs new <name>" >&2; return 1; }
  local file="$TABS_DIR/$1.tabs"
  [[ -e "$file" ]] && { print "tabs: '$1' already exists ($file)" >&2; return 1; }
  mkdir -p "$TABS_DIR"
  if [[ -f "$TABS_DIR/_template.tabs" ]]; then
    cp "$TABS_DIR/_template.tabs" "$file"
  else
    print "# $1 workflow\n@window screen=middle\nhttps://example.com" > "$file"
  fi
  print "created $file"
  ${EDITOR:-nano} "$file"
}

_tabs_usage() {
  print -rl -- \
    "tabs — multi-screen tab-workflow launcher" \
    "" \
    "  tabs run <name> [--screen X] [--dry-run]   open a workflow" \
    "  tabs ls                                     list workflows" \
    "  tabs edit <name>                            edit a workflow" \
    "  tabs new <name>                             create from template" \
    "  screen-bounds <name>                        save front $TABS_BROWSER window bounds" \
    "  screen-detect                               auto-fill screens.conf from monitor layout" \
    "" \
    "  pm [...]   = tabs run pm" \
    "" \
    "workflows: $TABS_DIR/*.tabs   |   screens: $TABS_DIR/screens.conf"
}

tabs() {
  local sub="${1:-}"; (( $# )) && shift
  case "$sub" in
    run)          _tabs_run "$@" ;;
    ls|list)      _tabs_ls ;;
    edit)         _tabs_edit "$@" ;;
    new)          _tabs_new "$@" ;;
    ""|-h|--help) _tabs_usage ;;
    *) print "tabs: unknown subcommand '$sub' (try: tabs -h)" >&2; return 1 ;;
  esac
}

# Capture the front browser window's current bounds into screens.conf as <name>.
screen-bounds() {
  local name="$1"
  [[ -z "$name" || "$name" == -h || "$name" == --help ]] && {
    print "usage: screen-bounds <name>   # save front $TABS_BROWSER window bounds as <name>"; return 1; }
  local b
  b=$(osascript -e "tell application \"$TABS_BROWSER\" to get bounds of front window" 2>/dev/null)
  [[ -z "$b" ]] && { print "screen-bounds: no front window of $TABS_BROWSER (open one first)" >&2; return 1; }
  b="${b// /}"
  local conf="$TABS_DIR/screens.conf" tmp
  mkdir -p "$TABS_DIR"
  [[ -f "$conf" ]] || print "# screen name = x1,y1,x2,y2 (macOS global pixels)" > "$conf"
  if grep -qE "^[[:space:]]*${name}[[:space:]]*=" "$conf" 2>/dev/null; then
    tmp="$conf.tmp.$$"
    grep -vE "^[[:space:]]*${name}[[:space:]]*=" "$conf" > "$tmp" && mv "$tmp" "$conf"
  fi
  print -- "$name=$b" >> "$conf"
  print "saved: $name=$b  ->  $conf"
}

# Auto-detect monitor geometry into screens.conf so each window fills its screen's
# usable area (menu bar/Dock excluded). Needs a python3 with pyobjc/AppKit (Anaconda
# has it). Falls back to a clear message; screen-bounds still works manually.
screen-detect() {
  local py="" cand
  for cand in python3 /opt/anaconda3/bin/python3 /usr/bin/python3; do
    command -v "$cand" >/dev/null 2>&1 || continue
    if "$cand" -c 'import AppKit' >/dev/null 2>&1; then py="$cand"; break; fi
  done
  [[ -z "$py" ]] && {
    print "screen-detect: no python3 with AppKit (pyobjc) found." >&2
    print "  fix:  pip install pyobjc-framework-Cocoa   — or set bounds with screen-bounds." >&2
    return 1; }
  mkdir -p "$TABS_DIR"
  "$py" - "$TABS_DIR/screens.conf" <<'PY'
import sys
from AppKit import NSScreen
def tup(f): return (f.origin.x, f.origin.y, f.size.width, f.size.height)
scr = list(NSScreen.screens())
# Height of the main screen (global origin 0,0) flips Cocoa (bottom-left) to
# Chrome's top-left global pixel space.
main_h = next((tup(s.frame())[3] for s in scr if tup(s.frame())[0]==0 and tup(s.frame())[1]==0),
              tup(scr[0].frame())[3])
rows = []
for s in scr:
    fx, fy, fw, fh = tup(s.visibleFrame())
    rows.append((round(fx), round(main_h-(fy+fh)), round(fx+fw), round(main_h-fy)))
rows.sort(key=lambda r: r[0])  # left to right
names = {1:["main"], 2:["left","right"], 3:["left","middle","right"]}.get(
        len(rows), [f"screen{i+1}" for i in range(len(rows))])
with open(sys.argv[1], "w") as fh:
    fh.write("# screen name = x1,y1,x2,y2 (macOS global pixels) — auto-generated by: screen-detect\n")
    fh.write("# Fills each screen's usable area (menu bar/Dock excluded). Re-run after rearranging monitors.\n")
    fh.write("# Tweak one screen by hand, or recapture it with: screen-bounds <name>\n")
    for n, r in zip(names, rows):
        fh.write(f"{n}={r[0]},{r[1]},{r[2]},{r[3]}\n")
print(f"screen-detect: wrote {len(rows)} screen(s) -> {sys.argv[1]}")
for n, r in zip(names, rows):
    print(f"  {n} = {r[0]},{r[1]},{r[2]},{r[3]}")
PY
}

# pm — toggle my project-management tabs (one window per screen).
#   pm            open the pm windows; run bare `pm` again to CLOSE just those.
#   pm close      explicitly close the tracked pm windows (aliases: off, x).
#   pm --dry-run  preview only (never toggles); other flags pass to `tabs run pm`.
pm() {
  local state="$TABS_DIR/.pm-windows"

  # Close path: explicit `pm close`, or bare `pm` while we have tracked windows.
  if [[ "$1" == (close|off|x) ]] || { (( $# == 0 )) && [[ -f "$state" ]]; }; then
    local -a ids
    [[ -f "$state" ]] && ids=(${(f)"$(<"$state")"})
    ids=(${ids:#})                                   # drop blank lines
    if (( ${#ids} )); then
      local n
      n=$(osascript -e "tell application \"$TABS_BROWSER\"
            set n to 0
            repeat with wid in {${(j:, :)ids}}
              repeat with w in (every window whose id is (wid as integer))
                close w
                set n to n + 1
              end repeat
            end repeat
            return n
          end tell" 2>/dev/null)
      rm -f "$state"
      if [[ "$n" == <1-> ]]; then
        print "pm: closed $n window(s)"
        return 0
      fi
      # Nothing matched (windows already gone). If the user explicitly asked to
      # close, report it; if it was a bare `pm`, fall through and re-open.
    fi
    if [[ "$1" == (close|off|x) ]]; then
      print "pm: nothing to close"
      return 0
    fi
  fi

  # Open path: record the ids of the windows we create so the next `pm` closes them.
  TABS_LAST_WINDOW_IDS=()
  tabs run pm "$@"
  local rc=$?
  (( ${#TABS_LAST_WINDOW_IDS} )) && print -rl -- "${TABS_LAST_WINDOW_IDS[@]}" > "$state"
  return $rc
}
