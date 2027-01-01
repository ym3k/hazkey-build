# HAZKEY build environment

Docker-based build environment for [hazkey](https://github.com/7ka-Hiira/hazkey)
(original) and [hazkey-community](https://github.com/presire/hazkey-community)
(community fork), an fcitx5 Japanese input method. Everything builds inside an
Arch Linux container; built packages land in `packages/` on the host.

(日本語: [README.ja.md](README.ja.md))

## Layout

- `hazkey/`, `hazkey-community/` -- git submodules, the actual source trees.
  Each is its own git repository (own remotes, branches, history).
- `Dockerfile`, `compose.yaml` -- the shared Arch Linux build image.
- `pkg/PKGBUILD` -- packages `hazkey/` as `fcitx5-hazkey`.
- `pkg-community/PKGBUILD` -- packages `hazkey-community/` as
  `fcitx5-hazkey-community` (installs under separate names so both can
  coexist on the same system).
- `packages/` -- build output (`.pkg.tar.zst`), gitignored.
- `build.sh` -- convenience wrapper around the Docker build pipeline.

## Prerequisites

- Docker with `docker compose`.
- A fresh clone needs the submodules checked out:
  `git submodule update --init --recursive`

## Building a package

```
./build.sh community                   # community fork
./build.sh hazkey                      # original (fcitx5-hazkey)
./build.sh --rebuild-image community   # also rebuild the Docker image first
```

This builds what is checked out in the submodule, including uncommitted
changes. Choose the community fork's features by switching branches in
`hazkey-community/`:

| Branch | Emacs client | fcitx5 Direct Input | For |
|:---|:---:|:---:|:---|
| `main` | - | - | no additions |
| `feature/emacs-client` | yes | - | WSL and others that can't send Muhenkan |
| `direct-input-mode-icon` | yes | yes | native Linux |

```
git -C hazkey-community switch direct-input-mode-icon
git -C hazkey-community pull
git -C hazkey-community submodule update --init --recursive
./build.sh community
```

All branches use the same package name, so `pacman -U` switches between them.
`pacman -Q fcitx5-hazkey-community` shows the branch and commit installed.

Change the Emacs client on `feature/emacs-client`, then merge that into
`direct-input-mode-icon`.

Resulting packages appear under `packages/`. Install them yourself, e.g.:

```
sudo pacman -U packages/<file name printed by build.sh>
```

**Rebuild the Docker image after `pacman -Syu` on the host** (`--rebuild-image`
above, or `docker compose build dev`). The build image pins its own package
versions at build time; if the host's `protobuf`/`qt6-base`/etc. move on
without the image following, builds can fail or produce packages with
dependency versions pacman can't satisfy.

## Protobuf is vendored, not system-installed

Both packages statically link a vendored build of protobuf v21.12 (built from
source in the Dockerfile, installed to `/opt/protobuf-static` inside the
image; the PKGBUILDs point `find_package(Protobuf)` at it via `-D` flags and
`PKG_CONFIG_PATH`, with no changes to either source tree's own CMake files).
This avoids a recurring problem: dynamically linking Arch's `protobuf`
package makes makepkg pin an exact `libprotobuf-lite.so=<version>` runtime
dependency, which breaks the moment the host's protobuf version moves ahead
of the Docker image's.

v21.12 is the last protobuf release before Abseil became a mandatory
dependency, keeping the vendored build simple.

## Manual / iterative development

For faster edit-compile-test cycles without a full package rebuild:

```
docker compose run --rm dev bash             # or community-dev
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

Since protobuf is no longer a system package in this image (see above), a
plain `cmake -B build` here will fail at `find_package(Protobuf REQUIRED)`.
Point it at the image's vendored build the same way `pkg-community/PKGBUILD`'s
`build()` does:

```
PKG_CONFIG_PATH=/opt/protobuf-static/lib/pkgconfig \
    cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DProtobuf_INCLUDE_DIR=/opt/protobuf-static/include \
        -DProtobuf_LIBRARY=/opt/protobuf-static/lib/libprotobuf.a \
        -DProtobuf_LITE_LIBRARY=/opt/protobuf-static/lib/libprotobuf-lite.a \
        -DProtobuf_PROTOC_EXECUTABLE=/opt/protobuf-static/bin/protoc
cmake --build build
```
