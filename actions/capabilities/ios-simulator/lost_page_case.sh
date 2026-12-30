# shellcheck shell=bash
# Names what happened to the page of one browser, from what Safari logged of it.
#
# Sourced by lost_page.sh, whose head has the cases and what each means. It reads a file
# and prints one line; it asks neither the phone nor the Mac.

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
