#!/usr/bin/env bash
# Words check: every repository says one word per thing, and tool/words.tsv lists the
# words that were retired and what to write instead. This guard fails a file
# that uses one again.
#   words_guard.sh [--table <file>] [path...]
# The table defaults to words.tsv beside this script. When the repository has a
# tool/words.tsv of its own, that table is read too; a pattern that appears in
# both is refused with exit 2, naming both files. With no path it takes
# `git ls-files`.
#
# What is checked: every line of *.md files; and, in Makefile, *.mk, *.sh,
# *.yml, *.yaml, *.dart and *.py, only the comment part of a line (from the
# first # for the first four kinds and *.py, from // for *.dart). A # or //
# inside a quoted string is not handled: it starts the comment part early, so
# the text after it is checked as if it were a comment. Besides comments, the
# text a person reads is checked too: in *.yml and *.yaml the value of every
# `description:` and `name:` key, with the lines of a block value (`>` or `|`),
# and in *.sh the text of an echo or printf string from its `::error::`,
# `::warning::` or `::notice::` marker to the end of the line. Code is never
# checked.
# Never checked: CHANGELOG*.md, anything under vendor/, third_party/ or
# .dart_tool/, tool/words.tsv and the guard's own test, and a line that carries `words-ok:`
# followed by a reason.
#
# A table row is: pattern and say, separated by a tab. The pattern is a
# regular expression read by perl (a superset of the extended syntax), matched
# case-insensitively. Output: <file>:<line>: "<matched text>": say <say>.
# Exit 0 for no hit, 1 for any hit, 2 for a bad table or bad usage.
# Run through tool/ci_tool.sh at the release a package pins; edit it in whuppi/ci.
set -euo pipefail

table="$(cd "$(dirname "$0")" && pwd)/words.tsv"
paths=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --table)
      [ "$#" -ge 2 ] || { echo "words_guard: --table needs a file" >&2; exit 2; }
      table="$2"; shift 2 ;;
    --) shift; while [ "$#" -gt 0 ]; do paths+=("$1"); shift; done ;;
    -*) echo "words_guard: unknown option $1" >&2; exit 2 ;;
    *) paths+=("$1"); shift ;;
  esac
done

top=$(git rev-parse --show-toplevel 2>/dev/null) || top=""
if [ "${#paths[@]}" -eq 0 ]; then
  [ -n "$top" ] || { echo "words_guard: run inside a git repo, or name the paths" >&2; exit 2; }
  cd "$top"
  while IFS= read -r f; do [ -e "$f" ] && paths+=("$f"); done < <(git ls-files -co --exclude-standard)
fi
[ -f "$table" ] || { echo "words_guard: no table at $table" >&2; exit 2; }
# The package's own table, when the repository has one and it is not this table.
tables="$table"
if [ -n "$top" ] && [ -f "$top/tool/words.tsv" ]; then
  this="$(cd "$(dirname "$table")" && pwd -P)/$(basename "$table")"
  pkg="$(cd "$top/tool" && pwd -P)/words.tsv"
  [ "$this" = "$pkg" ] || tables="$tables"$'\n'"$pkg"
fi
# An empty list means the check read nothing: refused.
[ "${#paths[@]}" -gt 0 ] || { echo "words_guard: cannot run: no file to check" >&2; exit 2; }
# Every named path must be a readable file or folder: a typo or one quoted
# argument holding two paths must be refused, never treated as an empty file.
for p in "${paths[@]}"; do
  if [ ! -e "$p" ]; then
    echo "words_guard: no such path: $p" >&2
    exit 2
  fi
  if [ ! -r "$p" ]; then
    echo "words_guard: cannot read $p" >&2
    exit 2
  fi
  if [ ! -f "$p" ] && [ ! -d "$p" ]; then
    echo "words_guard: not a file or folder: $p" >&2
    exit 2
  fi
done

WORDS_TABLES="$tables" perl -e '
  use strict;
  use warnings;
  my @tables = split /\n/, $ENV{WORDS_TABLES};
  my @rows;
  my %owner;
  my $bad = 0;
  foreach my $table (@tables) {
    open(my $t, "<", $table) or do { print STDERR "words_guard: cannot read $table\n"; exit 2 };
    while (my $row = <$t>) {
      chomp $row;
      $row =~ s/\r$//;
      next if $row =~ /^\s*$/ || $row =~ /^\s*#/;
      my @c = split /\t/, $row, -1;
      if (@c != 2 || $c[0] eq "" || $c[1] eq "") {
        print STDERR "words_guard: $table:$.: a row needs two tab-separated columns\n";
        $bad = 1;
        next;
      }
      my $re = eval { qr/$c[0]/i };
      if (!defined $re) {
        print STDERR "words_guard: $table:$.: invalid expression: $c[0]\n";
        $bad = 1;
        next;
      }
      if (exists $owner{$c[0]} && $owner{$c[0]} ne $table) {
        print STDERR "words_guard: the pattern $c[0] is in both $owner{$c[0]} and $table\n";
        $bad = 1;
        next;
      }
      $owner{$c[0]} = $table;
      push @rows, [$re, $c[1]];
    }
    close $t;
  }
  exit 2 if $bad;

  my $hits = 0;
  FILE: foreach my $path (@ARGV) {
    my $base = $path;
    $base =~ s{.*/}{};
    next if $base =~ /^CHANGELOG.*\.md$/;
    next if $base =~ /^words_guard_test\.sh$/;
    next if $path =~ m{(^|/)(vendor|third_party|\.dart_tool)/};
    next if $path =~ m{(^|/)tool/words\.tsv$};
    my $kind;
    my $yaml = ($base =~ /\.ya?ml$/);
    my $shell = ($base =~ /\.sh$/);
    my $block = -1;
    if ($base =~ /\.md$/) { $kind = "md" }
    elsif ($base eq "Makefile" || $base =~ /\.(mk|sh|yml|yaml|py)$/) { $kind = "hash" }
    elsif ($base =~ /\.dart$/) { $kind = "slash" }
    else { next }
    next unless -f $path;
    open(my $fh, "<", $path) or do { print STDERR "words_guard: cannot read $path\n"; exit 2 };
    while (my $line = <$fh>) {
      chomp $line;
      next if $line =~ /words-ok:\s*\S/;
      my $text = $line;
      if ($kind ne "md") {
        my $at = index($line, $kind eq "hash" ? "#" : "//");
        if ($yaml) {
          my $ind = length($line) - length($line =~ s/^\s+//r);
          if ($block >= 0) {
            if ($line =~ /^\s*$/ || $ind > $block) { $at = 0 } else { $block = -1 }
          }
          if ($block < 0 && $line =~ /^(\s*(?:-\s+)?)(?:description|name):\s*(.*)$/) {
            my ($pre, $val) = ($1, $2);
            $block = ($val =~ /^[>|][-+]?\s*(?:#.*)?$/) ? length($pre) : -1;
            my $vs = length($line) - length($val);
            $at = $vs if $at < 0 || $vs < $at;
          }
        }
        if ($shell) {
          my $m = index($line, "::error::");
          foreach my $w ("::warning::", "::notice::") {
            my $i = index($line, $w);
            $m = $i if $i >= 0 && ($m < 0 || $i < $m);
          }
          $at = $m if $m >= 0 && ($at < 0 || $m < $at);
        }
        next if $at < 0;
        $text = substr($line, $at);
      }
      foreach my $r (@rows) {
        while ($text =~ /$r->[0]/g) {
          print "$path:$.: \"$&\": say $r->[1]\n";
          $hits++;
        }
      }
    }
    close $fh;
  }
  exit($hits ? 1 : 0);
' -- "${paths[@]}"
