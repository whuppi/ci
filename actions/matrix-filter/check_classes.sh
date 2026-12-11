#!/usr/bin/env bash
# Checks what matrix-filter decided on a real event for a row of class base.
#
# The matrix-filter job of self-check.yml runs the action on the event of the
# run, where the pull request's labels are what the runner hands over, and
# passes its two outputs here. A base row must run, and the run's classes begin
# with base and portability, which every event includes; a label or a schedule
# adds more after them. It fails with
# `::error::matrix-filter: <what was wanted and what was found>`.
#
# Env: MATRIX_FILTER_MATCH    the action's match output
#      MATRIX_FILTER_CLASSES  the action's classes output
#
# Usage: MATRIX_FILTER_MATCH=<true|false> MATRIX_FILTER_CLASSES=<classes> check_classes.sh
set -euo pipefail

die() {
  echo "::error::matrix-filter: $*" >&2
  exit 1
}

match="${MATRIX_FILTER_MATCH:-}"
classes="${MATRIX_FILTER_CLASSES:-}"
echo "classes: $classes"

[ "$match" = true ] || die "a base row must run (match true), the action said '$match'"
case "$classes" in
  "base portability" | "base portability "*) ;;
  *) die "the run's classes must begin with 'base portability', the action said '$classes'" ;;
esac
echo "matrix-filter: the base row runs, the classes begin with base and portability"
