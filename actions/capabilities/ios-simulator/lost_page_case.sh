# shellcheck shell=bash
# Names what happened to the page of one browser, from what Safari logged of it or from a crash report.
#
# Sourced by lost_page.sh, whose head has the cases and what each means, and which has
# wait_lib.sh and `at`. It reads files and prints one line; it asks neither the phone nor
# the Mac.

# judge <opened> <closing> <from> <to> <safari> <log>: the case of one browser, read from the
# lines of the log between the two local times.
judge() {
  if [ "$1" = - ]; then
    echo "never opened"
    return 0  # passes: the browser has its case
  fi
  awk -v from="$3" -v to="$4" -v safari="$5" '
    { at = $1 " " substr($2, 1, 8) }
    at < from || at > to { next }
    !match($0, /MobileSafari\[[0-9]+/) { next }
    { pid = substr($0, RSTART + 13, RLENGTH - 13); lines++ }
    # A Safari that was closed with the browser before still logs its last lines.
    /::did(StartProvisional|Commit)LoadForFrame/ {
      page = ""
      if (match($0, /pageProxyID ?= ?[0-9]+/)) { page = pid "/" substr($0, RSTART, RLENGTH) }
      if ($0 ~ /isMainFrame/) { if ($0 !~ /isMainFrame ?= ?1/) next }
      else {
        frame = match($0, /frameID ?= ?[0-9]+/) ? substr($0, RSTART, RLENGTH) : ""
        if (!(page in main)) main[page] = frame
        if (frame != main[page]) next
      }
      if (own == "" && /StartProvisional/) { own = page; next }
      if (page != own || failed) next
      if (/Commit/) { loaded = 1; next }
      if (what == "") what = "page reloaded or left, at " substr($2, 1, 8)
      next
    }
    # Safari shows a page of its own in the place of one whose load failed.
    /::didFailProvisionalLoadForFrame/ {
      if (own != "" && !loaded && !failed && match($0, /pageProxyID ?= ?[0-9]+/) && pid "/" substr($0, RSTART, RLENGTH) == own)
        failed = "the load failed, at " substr($2, 1, 8)
      next
    }
    /::dispatchProcessDidTerminate/ {
      if (!match($0, /pageProxyID ?= ?[0-9]+/) || pid "/" substr($0, RSTART, RLENGTH) != own || what != "") next
      why = match($0, /reason ?= ?[A-Za-z]+/) ? substr($0, RSTART, RLENGTH) : "no reason"
      sub(/reason ?= ?/, "reason ", why)
      process = match($0, /PID ?= ?[0-9]+/) ? substr($0, RSTART, RLENGTH) : "PID=?"
      sub(/PID ?= ?/, "", process)
      what = "page process gone, " why ", process " process ", at " substr($2, 1, 8)
      next
    }
    /NetworkProcessProxy::didClose/ {
      if (own != "" && index(own, pid "/") == 1 && what == "") what = "network process gone, at " substr($2, 1, 8)
    }
    END {
      if (what == "" && safari == "no") what = "Safari gone"
      if (what == "" && !lines) what = "not decided: Safari\047s log is empty for that time"
      if (what == "" && !loaded) what = "opened, never loaded" (failed ? ": " failed : "")
      print (what == "" ? "not decided" : what)
    }' "$6"
}

# page_report <opening> <closing> <list>: the process, the time and the name of the first
# crash report in that list of files whose page process was in front and ended between those clocks, by
# the capture time the report itself holds; nothing when there is none. A browser that
# was never closed was open until now.
page_report() {
  local file name row
  while IFS= read -r file; do
    name="${file##*/}"
    case "$name" in com.apple.WebKit.WebContent*) ;; *) continue ;; esac
    row="$(sed -n '2,$p' "$file" | perl -MTime::Local=timegm -0777 -ne '
      next unless /"procRole" : "Foreground"/;
      my ($pid) = /"pid" : (\d+)/ or next;
      /"captureTime" : "(\d+)-(\d+)-(\d+) (\d+):(\d+):(\d+)(\.\d+)? ([+-])(\d\d)(\d\d)"/ or next;
      my $clock = timegm($6, $5, $4, $3, $2 - 1, $1) + ("0" . ($7 // "")) - ($8 eq "-" ? -1 : 1) * ($9 * 3600 + $10 * 60);
      printf "%.3f %s\n", $clock, $pid')"
    [ -z "$row" ] || echo "$row $name"
  done < "$3" | sort -n | while read -r clock pid name; do
    if clock_past "$clock" "$1" && { [ "$2" = - ] || ! clock_past "$clock" "$2"; }; then
      echo "process $pid, at $(at "$clock" | cut -c12-), as the crash report $name says"
    fi
  done | sed -n 1p
}
