#!/usr/bin/env bash
# Tests: tool/ci/release.sh
# Proves stamp_version offline on a throwaway package: it writes the released
# version into a README's dependency lines, bare ones included, and leaves
# every other line that names the package alone, a mapping key with children
# above all. And --stamp-tree and --discover stamp one tree.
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
  other_demo_pkg:
  demo_pkg_extra: ^0.0.0
```

```yaml
dependencies:
  demo_pkg:
  other: ^1.0.0
  demo_pkg: # then import 'package:demo_pkg/language.dart'
```

```yaml
dependencies:
  demo_pkg:
```

```yaml
dependencies:
  demo_pkg:

    git:
      url: https://example.invalid/demo_pkg.git
  demo_pkg:
    # a comment before the child
    path: ../demo_pkg
  demo_pkg:
    hosted: https://example.invalid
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
targets:
  $default:
    builders:
      demo_pkg:builder:
        options: {}
```
README

# release.sh finds its own folder from $0, so the sourcing shell is named it.
(
  cd "$dir"
  GITHUB_REPOSITORY=whuppi/demo_pkg bash -c 'source "$0" --help > /dev/null && stamp_version 2.0.0-dev.1 > /dev/null' "$here/tool/ci/release.sh"
)

want='```yaml
dependencies:
  demo_pkg: ^2.0.0-dev.1
  demo_pkg: ^2.0.0-dev.1   # pinned
  demo_pkg: 2.0.0-dev.1  # exact version
  demo_pkg: ^2.0.0-dev.1
  other_demo_pkg: X.Y.Z
  other_demo_pkg:
  demo_pkg_extra: ^0.0.0
```

```yaml
dependencies:
  demo_pkg: ^2.0.0-dev.1
  other: ^1.0.0
  demo_pkg: ^2.0.0-dev.1 # then import '\''package:demo_pkg/language.dart'\''
```

```yaml
dependencies:
  demo_pkg: ^2.0.0-dev.1
```

```yaml
dependencies:
  demo_pkg:

    git:
      url: https://example.invalid/demo_pkg.git
  demo_pkg:
    # a comment before the child
    path: ../demo_pkg
  demo_pkg:
    hosted: https://example.invalid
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
targets:
  $default:
    builders:
      demo_pkg:builder:
        options: {}
```'
if [ "$(cat "$dir/README.md")" != "$want" ]; then
  diff <(printf '%s\n' "$want") "$dir/README.md" >&2 || true
  fail "README stamp"
fi
ok "dependency lines are stamped, a bare one too; a key with children is left alone"
# --stamp-tree stamps what --discover tags: the version, the README, a submodule as
# raw source, and the package's own hook. A stub gh makes the release.
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
mkdir -p "$dir/bin" "$dir/two/vendor/engine" "$dir/two/tool/ci"
printf '#!/usr/bin/env bash\n[ "$2" != view ]\n' > "$dir/bin/gh"
chmod +x "$dir/bin/gh"
git init -q --bare "$dir/origin"
(
  cd "$dir/two"
  git init -q
  git remote add origin "$dir/origin"
  printf 'name: demo_pkg\nversion: 0.0.0\n' > pubspec.yaml
  printf '  demo_pkg: ^0.0.0\n' > README.md
  printf '# Changelog\n\n## 2.0.0-dev.0\n\n- Added a thing\n' > CHANGELOG.pre.md
  printf '[submodule "engine"]\n\tpath = vendor/engine\n\turl = https://example.invalid/engine.git\n' > .gitmodules
  echo 'gitdir: nowhere' > vendor/engine/.git
  echo 'source' > vendor/engine/lib.rs
  printf 'release_stamp_tree() { echo "$1" > stamped.txt; }\n' > tool/ci/release_hooks.sh
  git add pubspec.yaml README.md CHANGELOG.pre.md .gitmodules tool
  git commit -q -m start
)
cp -R "$dir/two" "$dir/three"
export GITHUB_REPOSITORY=whuppi/demo_pkg
(cd "$dir/two" && PATH="$dir/bin:$PATH" BRANCH=dev bash "$here/tool/ci/release.sh" --discover) > "$dir/discover" 2>&1 || fail "--discover: $(cat "$dir/discover")"
(cd "$dir/three" && bash "$here/tool/ci/release.sh" --stamp-tree v2.0.0-dev.0 && git add -A && git commit -q -m stamped) > "$dir/stamp" 2>&1 || fail "--stamp-tree: $(cat "$dir/stamp")"
[ "$(git -C "$dir/two" rev-parse 'HEAD^{tree}')" = "$(git -C "$dir/three" rev-parse 'HEAD^{tree}')" ] \
  || fail "the two trees differ: $(diff <(git -C "$dir/two" ls-tree -r HEAD) <(git -C "$dir/three" ls-tree -r HEAD))"
[ "$(git -C "$dir/three" show HEAD:stamped.txt)" = v2.0.0-dev.0 ] || fail "the hook did not run"
git -C "$dir/three" show HEAD:vendor/engine/lib.rs > /dev/null || fail "the submodule is no raw source"
grep -Fx 'version: 2.0.0-dev.0' "$dir/three/pubspec.yaml" > /dev/null || fail "the version is not stamped"
ok "--stamp-tree leaves the tree that --discover tags"
[ -z "$(git -C "$dir/origin" for-each-ref)" ] || fail "a ref was left on the remote: $(git -C "$dir/origin" for-each-ref)"

echo "release_stamp_test: all cases pass"
