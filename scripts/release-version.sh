#!/usr/bin/env bash
# The version a release tag builds: checks that the tag is v<APP_VERSION> from brand.env, or a
# release candidate v<APP_VERSION>-rc<N>, and prints MARKETING_VERSION=<version> for $GITHUB_ENV
# (docs/releasing.md).
#
#   scripts/release-version.sh v1.0.0
#   scripts/release-version.sh v1.0.0-rc1
#
# A candidate carries the version it is a candidate for (1.0.0, never "1.0.0-rc1": Apple takes
# digits and dots only), so the build that passes the check is the one submitted. A tag that does
# not match fails the release before anything is built: the version on main is the one testers
# had in the beta app, and the live app must not ship another.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:?usage: release-version.sh v<version>[-rc<n>]}"
version="$(sed -n 's/^APP_VERSION="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$here/brand.env")"

if [[ ! "$tag" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)(-rc[1-9][0-9]*)?$ ]]; then
    echo "release-version.sh: tag $tag is not v<major>.<minor>.<patch> or v<major>.<minor>.<patch>-rc<n>" >&2
    exit 1
fi
if [[ "${BASH_REMATCH[1]}" != "$version" ]]; then
    echo "release-version.sh: tag $tag does not match APP_VERSION=$version in brand.env" >&2
    exit 1
fi
echo "MARKETING_VERSION=$version"
