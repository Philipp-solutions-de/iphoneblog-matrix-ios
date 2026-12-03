#!/usr/bin/env bash
# The bundle id of the app the scripts test: from App/Generated/brand.env when configure.sh ran,
# else from the profile IPHONEBLOG_APP names (beta when unset). CI's test shards only take the
# build job's products and never run configure.sh, so the generated file is not there.
#
#   id="$(scripts/bundle-id.sh)"
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
file="$here/App/Generated/brand.env"
[[ -f "$file" ]] || file="$here/brand/${IPHONEBLOG_APP:-beta}.env"
id="$(sed -n 's/^BUNDLE_ID="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$file")"
[[ -n "$id" ]] || { echo "bundle-id.sh: no BUNDLE_ID in $file" >&2; exit 1; }
echo "$id"
