#!/bin/bash
# Build fcitx5-hazkey and/or fcitx5-hazkey-community via the Docker pipeline,
# without needing a Claude Code session. Run from anywhere; it cd's to its own
# directory first.
set -euo pipefail

usage() {
    cat <<EOF
Usage: $0 [--rebuild-image] <hazkey|community|both>

  --rebuild-image   Rebuild the shared Docker build image first. Do this
                     after running \`pacman -Syu\` on the host, so the image's
                     packages (including the vendored static protobuf) stay
                     in sync -- otherwise the build may fail or the built
                     package may fail to install (soname mismatches).

Builds the requested package(s) and prints the resulting .pkg.tar.zst path(s)
under packages/.
EOF
    exit 1
}

cd "$(dirname "$0")"

REBUILD_IMAGE=0
TARGET=""
for arg in "$@"; do
    case "$arg" in
        --rebuild-image) REBUILD_IMAGE=1 ;;
        hazkey|community|both) TARGET="$arg" ;;
        *) usage ;;
    esac
done
[ -n "$TARGET" ] || usage

if [ "$REBUILD_IMAGE" -eq 1 ]; then
    echo "==> Rebuilding Docker image (dev)..."
    docker compose build dev
fi

build_one() {
    local service="$1" pkgname="$2"
    echo "==> Building ${pkgname}..."
    docker compose run --rm "$service" bash -c "makepkg -f --noconfirm"
    echo "==> Done: $(ls -t "packages/${pkgname}"-*.pkg.tar.zst | head -1)"
}

case "$TARGET" in
    hazkey)    build_one pkgbuild fcitx5-hazkey ;;
    community) build_one community-pkgbuild fcitx5-hazkey-community ;;
    both)
        build_one pkgbuild fcitx5-hazkey
        build_one community-pkgbuild fcitx5-hazkey-community
        ;;
esac
