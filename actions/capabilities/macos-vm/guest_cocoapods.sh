#!/usr/bin/env bash
# Installs CocoaPods in the guest, with a Ruby of its own, since the system's Ruby 2.6 is
# too old for the gems CocoaPods needs today.
#
# The Ruby is Homebrew's portable build, a pinned release checked by its sha256. The gem
# cocoapods is installed at a pinned version; the gems it needs come at the newest version
# that fits, from rubygems.org.
#
# Usage: guest_cocoapods.sh <folder>
#   prints nothing the caller reads; the programs are in <folder>/bin and <folder>/gems/bin
set -euo pipefail

ruby_version=3.4.5
cocoapods_version=1.17.0

here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "${1:?usage: guest_cocoapods.sh <folder>}"
folder="$(cd "$1" && pwd)"
case "$(uname -m)" in
  arm64) build=arm64_big_sur sha=20fa657858e44a4b39171d6e4111f8a9716eb62a78ebbd1491d94f90bb7b830a ;;
  *) build=el_capitan sha=0c78b38f22fb9b42df6918db00e6f5a80d5b35164f910ffe4c89159326ae98cf ;;
esac
bash "$here/../../../tool/fetch_verified.sh" \
  "https://github.com/Homebrew/homebrew-portable-ruby/releases/download/$ruby_version/portable-ruby-$ruby_version.$build.bottle.tar.gz" \
  "$sha" "$folder/ruby.tar.gz"
# The archive holds portable-ruby/<version>/ and in it bin/ and lib/.
tar -xzf "$folder/ruby.tar.gz" -C "$folder" --strip-components 2
rm -f "$folder/ruby.tar.gz"

export PATH="$folder/gems/bin:$folder/bin:$PATH" GEM_HOME="$folder/gems" GEM_PATH="$folder/gems" LANG=en_US.UTF-8
gem install cocoapods --version "$cocoapods_version" --no-document
pod --version
