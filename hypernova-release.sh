#!/bin/bash
#
# Hypernova release helper for koha-plugin-patron-emailer-KK-fork.
#
# Computes the next version from the latest v* tag, renames the CHANGELOG
# [Unreleased] section to the new version, tags the release and leaves the
# pushing to you - GitHub Actions (.github/workflows/main.yml) then builds
# the .kpz and publishes the release automatically.
#
# Usage:
#   ./hypernova-release.sh [--push] [--build] [--major|--minor]
#
#     --push    also push the branch and the new tag to origin
#     --build   also build the .kpz locally for a preview (same steps as CI)
#     --major   bump the major version instead of the patch version
#     --minor   bump the minor version instead of the patch version
#
# Examples:
#   ./hypernova-release.sh              # tag v0.0.3 locally, push yourself
#   ./hypernova-release.sh --push       # tag and push in one go
#   ./hypernova-release.sh --minor      # 0.0.3 -> 0.1.0

set -euo pipefail

REPO_ROOT="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$REPO_ROOT"

PUSH=0
BUILD=0
BUMP="patch"

for arg in "$@"; do
    case "$arg" in
        --push)  PUSH=1 ;;
        --build) BUILD=1 ;;
        --major) BUMP="major" ;;
        --minor) BUMP="minor" ;;
        -h|--help)
            sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (see --help)" >&2
            exit 1
            ;;
    esac
done

if [ -n "$(git status --porcelain | grep -v '^??')" ]; then
    echo "ERROR: the working tree has uncommitted changes - commit or stash them first:" >&2
    git status --short | grep -v '^??' >&2
    exit 1
fi

# --- Next version from the latest v* tag ------------------------------------
LATEST="$(git tag --list 'v*' --sort=-v:refname | head -n 1)"
LATEST="${LATEST#v}"
[ -z "$LATEST" ] && LATEST="0.0.0"

IFS='.' read -r MAJOR MINOR PATCH <<< "$LATEST"
case "$BUMP" in
    major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
    minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
    patch) PATCH=$((PATCH + 1)) ;;
esac
VERSION="${MAJOR}.${MINOR}.${PATCH}"
TODAY="$(date +%F)"

echo "Latest release: v$LATEST"
echo "New version:    v$VERSION"

# --- Rename the CHANGELOG [Unreleased] section, if any -----------------------
RELEASE_COMMIT=0
if grep -q '^## \[Unreleased\]' CHANGELOG.md; then
    sed -i "0,/^## \[Unreleased\]/s//## [$VERSION] - $TODAY/" CHANGELOG.md
    git add CHANGELOG.md
    git commit -q -m "Release v$VERSION"
    RELEASE_COMMIT=1
    echo "CHANGELOG: [Unreleased] -> [$VERSION] (committed)"
else
    echo "CHANGELOG: no [Unreleased] section, nothing to rename"
fi

# --- Tag ---------------------------------------------------------------------
git tag "v$VERSION"
echo "Tagged:         v$VERSION"

# --- Optional local build (same steps as the CI workflow) --------------------
if [ "$BUILD" = 1 ]; then
    PLUGIN_DIR="Koha/Plugin/Fi/NatLib/PatronEmailer"
    PLUGIN_MODULE="Koha/Plugin/Fi/NatLib/PatronEmailer.pm"
    FILENAME="koha-plugin-patronemailer-${VERSION}.kpz"

    mkdir dist
    cp -r Koha dist/.
    sed -i -e "s/^our \$VERSION = \".*\"; #PLACEHOLDER\$/our \$VERSION = \"${VERSION}\"; #PLACEHOLDER/" \
           -e "s/^our \$DATE_UPDATED = \".*\"; #PLACEHOLDER\$/our \$DATE_UPDATED = \"${TODAY}\"; #PLACEHOLDER/" \
           "dist/${PLUGIN_MODULE}"
    cp CHANGELOG.md README.md "dist/${PLUGIN_DIR}/"
    ( cd dist && zip -qr "../${FILENAME}" ./Koha )
    rm -rf dist
    echo "Local build:    ${FILENAME}"
fi

# --- Push --------------------------------------------------------------------
if [ "$PUSH" = 1 ]; then
    if [ "$RELEASE_COMMIT" = 1 ]; then
        git push origin HEAD
    fi
    git push origin "v$VERSION"
    echo "Pushed. GitHub Actions will build and publish the release:"
    echo "  https://github.com/${GITHUB_REPOSITORY:-Hypernova-Oy/koha-plugin-patron-emailer-KK-fork}/actions"
else
    BRANCH="$(git rev-parse --abbrev-ref HEAD)"
    echo
    echo "Next steps (GitHub Actions will build the .kpz once the tag is pushed):"
    if [ "$RELEASE_COMMIT" = 1 ]; then
        echo "  git push origin ${BRANCH}"
    fi
    echo "  git push origin v${VERSION}"
    echo "Or rerun this script with --push to do it for you."
fi
