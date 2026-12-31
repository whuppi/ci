# shellcheck shell=bash
# Proves that a phone's browser loads and draws a page of this machine, before tests need it.
#
# A phone that says it has booted may still refuse to open a page, or open its
# browser and load nothing. A test program that meets such a phone gives up on
# its own page, and its output does not say why. The capabilities that boot a
# phone call prove_page first. Sourced, never run.
#
#   prove_page <phone> <limit> <pause> <report>
#       Opens a page of this machine in the browser of <phone> through
#       tool/phone_browser.sh, the way a test program opens its own, and waits
#       until the page has run a script that asks this machine for a second
#       address, and until its animation frames keep coming (page_server.py
#       has the numbers). No exit code of an open command proves
#       that. It looks again every <pause> seconds.
#
#       A page that loaded and is not drawn within PAGE_DRAWN_LIMIT seconds
#       fails at once: something covers it, and opening it again does not
#       take that away.
#
#       A browser that a phone has just started can take the address, answer
#       that it is open, and never ask for it, for minutes, while the same
#       address opened again loads at once. So a page that was opened and has
#       not run after PAGE_TRY_LIMIT seconds is closed and opened again, with a
#       warning, and each try gets twice the time of the one before.
#
#       After <limit> seconds in all, or as soon as phone_browser.sh gives up,
#       it prints an error and returns 1. Every try that did not load the page
#       says how far the page came and what phone_browser.sh said, and calls the
#       function <report> with the port of the page while the browser is still
#       open. At the end the browser is closed, if it was ever opened.
#
#   page_kept
#       Says where the pictures of a report go. actions/row uploads them when
#       the row fails and gives the artifact's name in ROW_SCREENS_ARTIFACT;
#       with no such name nothing uploads them, and nothing is said.
#
# Env: PAGE_SUBJECT, the word that starts its lines (default page); PHONE_DEVICE,
# PHONE_XCRUN and PHONE_ADB as tool/phone_browser.sh reads them.
: "${PAGE_TRY_LIMIT:=60}"       # seconds an opened page gets to load before it is opened again, doubled for each try
: "${PAGE_DRAWN_LIMIT:=60}"     # seconds a loaded page gets for its frames, which take five on a phone that draws it
: "${PAGE_CLOSE_LIMIT:=60}"     # seconds phone_browser.sh may take to close the browser once it is ended
: "${PAGE_CLOSE_PAUSE:=0.1}"    # seconds between looks for its end

page_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$page_root/tool/ci/wait_lib.sh"

page_kept() {
  if [ -n "${ROW_SCREENS_ARTIFACT:-}" ]; then
    echo "${PAGE_SUBJECT:-page}: if the row fails, the pictures are kept as the artifact $ROW_SCREENS_ARTIFACT of this run"
  fi
}

# The probes wait_until reads: 0 when it is done, 1 when it is not yet, 2 when
# the process that must bring it about has ended, 3 when an opened page has had
# its try, and 4 when a loaded page has had its time to be drawn. A try is timed from the open, not from the start of
# phone_browser.sh, which itself repeats an open command that fails.
page_served() {
  [ -s "$page_dir/port" ] && return 0  # passes: a probe answers yes: the server listens
  kill -0 "$page_server" 2>/dev/null || return 2
  return 1
}

page_drawn() {
  page_asked /drawn && return 0  # passes: a probe answers yes: the page has its frames
  kill -0 "$page_opener" 2>/dev/null || return 2
  if [ -n "$page_drawn_end" ]; then
    clock_past "$(clock_at)" "$page_drawn_end" && return 4
  elif page_asked /loaded; then
    page_drawn_end="$(clock_at "$PAGE_DRAWN_LIMIT")"
  elif [ -n "$page_try_end" ]; then
    clock_past "$(clock_at)" "$page_try_end" && return 3
  elif grep -F "has the page" "$page_dir/opener.log" > /dev/null; then
    page_try_end="$(clock_at "$page_try")"
  fi
  return 1
}

page_opener_gone() { ! kill -0 "$page_opener" 2>/dev/null; }

# page_asked <path>: the server has a request for exactly that path.
page_asked() { cut -f1 "$page_dir/requests" | grep -Fx -- "$1" > /dev/null; }

# The frames the page had in each second, in the order of the seconds.
page_frames() {
  sed -n 's#^/frames/\([0-9]*\)/\([0-9]*\).*#\1 \2#p' "$page_dir/requests" | sort -n | cut -d' ' -f2 | tr '\n' ' ' | sed 's/ $//'
}

# page_open <phone> <limit> <pause>: one try. It returns what the wait returned:
# 0 drawn, 2 phone_browser.sh gave up, 3 the try is over, 4 loaded and not drawn,
# 124 the limit is over.
page_open() {
  local limit="$2" whole
  page_try_end=""
  # phone_browser.sh counts its own limit in whole seconds.
  whole="$(awk -v l="$limit" 'BEGIN { print (l > int(l) ? int(l) + 1 : int(l)) }')"
  # Its files lie in the folder of the page: a phone_browser.sh that is ended at
  # PAGE_CLOSE_LIMIT runs no trap that would take them away.
  TMPDIR="$page_dir" PHONE_OPEN_LIMIT="$whole" bash "$page_root/tool/phone_browser.sh" --phone="$1" \
    "http://localhost:$page_port/" > "$page_dir/opener.log" 2>&1 &
  page_opener=$!
  WAIT_SUBJECT="$page_subject: $1" wait_until "$limit" "$3" page_drawn
}

# Ends phone_browser.sh, which closes the phone's browser on its way out, then
# whatever it left running.
page_close() {
  local left p
  left="$(_bounded_tree "$page_opener")"
  kill "$page_opener" 2>/dev/null || true
  WAIT_SUBJECT="$page_subject: closing the browser" \
    wait_until "$PAGE_CLOSE_LIMIT" "$PAGE_CLOSE_PAUSE" page_opener_gone || true
  for p in $left $(_bounded_tree "$page_opener"); do kill -9 "$p" 2>/dev/null || true; done
  wait "$page_opener" 2>/dev/null || true
}

page_server_end() {
  kill "$page_server" 2>/dev/null || true
  wait "$page_server" 2>/dev/null || true
  rm -rf "${page_dir:?}"
}

prove_page() {
  local phone="$1" limit="$2" pause="$3" report="$4"
  local page_dir page_server page_opener page_port page_try="$PAGE_TRY_LIMIT" page_try_end="" page_drawn_end=""
  local page_subject="${PAGE_SUBJECT:-page}" status=0 came deadline started=$SECONDS
  deadline="$(clock_at "$limit")"
  page_dir="$(mktemp -d)" || return 1
  : > "$page_dir/requests"

  python3 "$page_root/tool/ci/page_server.py" "$page_dir/requests" "$page_dir/port" > "$page_dir/server.log" 2>&1 &
  page_server=$!
  WAIT_SUBJECT="$page_subject: the server of the page" wait_until "$limit" 0.1 page_served || status=$?
  if [ "$status" != 0 ]; then
    echo "::error::$page_subject: this machine could not serve a page: $(cat "$page_dir/server.log")" >&2
    page_server_end
    return 1
  fi
  page_port="$(cat "$page_dir/port")"

  echo "$page_subject: opening a page of this machine in $phone, for at most ${limit}s"
  while :; do
    status=0
    page_open "$phone" "$(clock_left "$deadline")" "$pause" || status=$?
    [ "$status" != 0 ] || break
    came="the browser never asked for the page"
    if page_asked /; then came="the browser asked for the page, and the page's script never ran"; fi
    if page_asked /loaded; then
      came="the page loaded and is not drawn; something covers it or the browser does not render it (frames in each second: $(page_frames))"
    fi
    if [ "$status" = 3 ]; then
      echo "::warning::$page_subject: $phone opened a page of this machine and did not load it in ${page_try}s: $came; opening it again"
    else
      echo "::error::$page_subject: $phone did not show a page of this machine in $((SECONDS - started))s (limit ${limit}s): $came" >&2
    fi
    echo "::group::what phone_browser.sh said"
    cat "$page_dir/opener.log"
    echo "::endgroup::"
    "$report" "$page_port" || true
    [ "$status" = 3 ] || break
    page_close
    page_try="$(awk -v t="$page_try" 'BEGIN { print t * 2 }')"
  done

  if [ "$status" = 0 ]; then
    echo "$page_subject: $phone loaded and drew the page after $((SECONDS - started))s: $(awk -F'\t' '$1 == "/loaded" { print $2; exit }' "$page_dir/requests")"
  fi
  page_close
  page_server_end
  [ "$status" = 0 ]
}
