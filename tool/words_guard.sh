#!/usr/bin/env bash
# Words check: every consumer says one word per thing, and tool/words.tsv lists the
# words that were retired and what to write instead. This guard fails a file
# that uses one again.
#   words_guard.sh [--repo <name>] [--table <file>] [path...]
# The repository name defaults to the basename of the git top level; the table
# to words.tsv beside this script. With no path it takes `git ls-files`.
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
# A table row is: pattern, say, except, separated by tabs. The pattern is a
# regular expression read by perl (a superset of the extended syntax), matched
# case-insensitively. Output: <file>:<line>: "<matched text>": say <say>.
# Exit 0 for no hit, 1 for any hit, 2 for a bad table or bad usage.
# Stamped from whuppi/ci; edit it there.
set -euo pipefail

repo=""
table="$(cd "$(dirname "$0")" && pwd)/words.tsv"
paths=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo)
      [ "$#" -ge 2 ] || { echo "words_guard: --repo needs a name" >&2; exit 2; }
      repo="$2"; shift 2 ;;
    --table)
      [ "$#" -ge 2 ] || { echo "words_guard: --table needs a file" >&2; exit 2; }
      table="$2"; shift 2 ;;
    --) shift; while [ "$#" -gt 0 ]; do paths+=("$1"); shift; done ;;
    -*) echo "words_guard: unknown option $1" >&2; exit 2 ;;
    *) paths+=("$1"); shift ;;
  esac
done

if [ -z "$repo" ] || [ "${#paths[@]}" -eq 0 ]; then
  top=$(git rev-parse --show-toplevel 2>/dev/null) || top=""
  [ -z "$repo" ] && repo=${top##*/}
  if [ "${#paths[@]}" -eq 0 ]; then
    [ -n "$top" ] || { echo "words_guard: run inside a git repo, or name the paths" >&2; exit 2; }
    cd "$top"
    while IFS= read -r f; do paths+=("$f"); done < <(git ls-files)
  fi
fi
[ -f "$table" ] || { echo "words_guard: no table at $table" >&2; exit 2; }
# An empty list: nothing to check.
[ "${#paths[@]}" -gt 0 ] || exit 0

WORDS_TABLE="$table" WORDS_REPO="$repo" perl -e '
  use strict;
  use warnings;
  my ($table, $repo) = ($ENV{WORDS_TABLE}, $ENV{WORDS_REPO});

  open(my $t, "<", $table) or do { print STDERR "words_guard: cannot read $table\n"; exit 2 };
  my @rows;
  my $bad = 0;
  while (my $row = <$t>) {
    chomp $row;
    $row =~ s/\r$//;
    next if $row =~ /^\s*$/ || $row =~ /^\s*#/;
    my @c = split /\t/, $row, -1;
    if (@c != 3 || $c[0] eq "" || $c[1] eq "" || $c[2] eq "") {
      print STDERR "words_guard: $table:$.: a row needs three tab-separated columns\n";
      $bad = 1;
      next;
    }
    my $re = eval { qr/$c[0]/i };
    if (!defined $re) {
      print STDERR "words_guard: $table:$.: invalid expression: $c[0]\n";
      $bad = 1;
      next;
    }
    my %skip = map { my $n = $_; $n =~ s/^\s+|\s+$//g; ($n => 1) } split /,/, $c[2];
    push @rows, [$re, $c[1]] unless $skip{$repo};
  }
  close $t;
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
    open(my $fh, "<", $path) or next;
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
