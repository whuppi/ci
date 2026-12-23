#!/usr/bin/env bash
# Tests: tool/ci/release.sh
# Proves stamp_version offline on a throwaway package: it moves a README's
# dependency lines to the released version and leaves every other line that
# names the package alone, a mapping key with children above all.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf 'name: demo_pkg\nversion: 0.0.0\n' > "$dir/pubspec.yaml"
cat > "$dir/README.md" <<'README'
```yaml
dependencies:
  demo_pkg: ^0.0.0
  demo_pkg: 1.2.3   # pinned
  demo_pkg: X.Y.Z  # exact version
  demo_pkg: ^X.Y.Z
  other_demo_pkg: X.Y.Z
  demo_pkg_extra: ^0.0.0
```

```yaml
hooks:
  user_defines:
    demo_pkg:
      keep: [render]
    demo_pkg: # trimmed build
      asyncify: true
    demo_pkg:builder:
      enabled: true
```
README

(
  cd "$dir"
  # release.sh finds its own folder from $0, so the sourcing shell is named it.
  GITHUB_REPOSITORY=whuppi/demo_pkg bash -c 'source "$0" --help > /dev/null && stamp_version 2.0.0-dev.1 > /dev/null' "$here/tool/ci/release.sh"
)

want='```yaml
dependencies:
  demo_pkg: ^2.0.0-dev.1
  demo_pkg: ^2.0.0-dev.1   # pinned
  demo_pkg: 2.0.0-dev.1  # exact version
  demo_pkg: ^2.0.0-dev.1
  other_demo_pkg: X.Y.Z
  demo_pkg_extra: ^0.0.0
```

```yaml
hooks:
  user_defines:
    demo_pkg:
      keep: [render]
    demo_pkg: # trimmed build
      asyncify: true
    demo_pkg:builder:
      enabled: true
```'
if [ "$(cat "$dir/README.md")" != "$want" ]; then
  diff <(printf '%s\n' "$want") "$dir/README.md" >&2 || true
  fail "README stamp"
fi
ok "only dependency lines, whose value is a version, are stamped"
echo "release_stamp_test: all cases pass"
