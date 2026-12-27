FROM archlinux:latest

ARG BUILD_UID=1000

# Dependencies per hazkey/README.md + the fcitx5-hazkey AUR PKGBUILD
# (depends: fcitx5>=5.0.4, qt6-base, libprotobuf-lite.so /
#  makedepends: cmake, ninja, swift-language, vulkan-headers, shaderc, git),
# plus hazkey-community/docs/build.md's extra deps for its bundled llama.cpp's
# Vulkan backend (spirv-headers) and Qt/GL/xkbcommon headers it also needs
# (libglvnd, mesa, libxkbcommon -- Arch doesn't split headers into -devel
# packages the way build.md's Fedora/Debian instructions assume).
RUN pacman -Syu --noconfirm --needed \
        base-devel \
        git \
        sudo \
        cmake \
        ninja \
        fcitx5 \
        qt6-base \
        qt6-tools \
        qt6-declarative \
        protobuf \
        gettext \
        vulkan-headers \
        vulkan-icd-loader \
        shaderc \
        spirv-headers \
        libxkbcommon \
        mesa \
        libglvnd \
        patchelf \
        util-linux-libs \
        libxml2-legacy \
        ncurses \
        librsvg \
    && pacman -Scc --noconfirm

# makepkg refuses to run as root, so build as an unprivileged user matching the
# host UID (so files written to the bind-mounted source tree stay host-owned).
RUN useradd -m -u ${BUILD_UID} -G wheel builder \
    && echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder

USER builder
WORKDIR /home/builder

# Swift >= 6.1 is required, but Arch's official `swift-language` AUR package only
# builds Swift 5.10 from source. swift-bin repackages the official swift.org
# toolchain for Arch instead, so use that to satisfy the version requirement.
RUN git clone https://aur.archlinux.org/swift-bin.git \
    && cd swift-bin \
    && makepkg -si --noconfirm \
    && cd .. \
    && rm -rf swift-bin

# Workaround for swiftlang/swift#81774 (build fails otherwise), per
# https://hazkey.hiira.dev/docs/install/archlinux
RUN sudo sed -i \
        -e '54s@^#if __has_include(<math.h>)@// #if __has_include(<math.h>)@' \
        -e '55s@^#include <math.h>@// #include <math.h>@' \
        -e '56s@^#endif@// #endif@' \
        /usr/lib/swift/usr/lib/swift_static/_FoundationCShims/_CStdlib.h \
    && grep -n 'math.h' /usr/lib/swift/usr/lib/swift_static/_FoundationCShims/_CStdlib.h

WORKDIR /workspace
