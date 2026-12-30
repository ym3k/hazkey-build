FROM archlinux:latest

ARG BUILD_UID=1000

# Dependencies per hazkey/README.md + the fcitx5-hazkey AUR PKGBUILD
# (depends: fcitx5>=5.0.4, qt6-base, libprotobuf-lite.so /
#  makedepends: cmake, ninja, swift-language, vulkan-headers, shaderc, git),
# plus hazkey-community/docs/build.md's extra deps for its bundled llama.cpp's
# Vulkan backend (spirv-headers) and Qt/GL/xkbcommon headers it also needs
# (libglvnd, mesa, libxkbcommon -- Arch doesn't split headers into -devel
# packages the way build.md's Fedora/Debian instructions assume).
# protobuf itself is NOT installed here: see the vendored static build below.
RUN pacman -Syu --noconfirm --needed \
        base-devel \
        git \
        sudo \
        cmake \
        ninja \
        curl \
        fcitx5 \
        qt6-base \
        qt6-tools \
        qt6-declarative \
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

# protobufは、Archの公式パッケージ(動的リンク)へは依存させず、ソースから
# 静的ビルドして/opt/protobuf-staticへインストールする。
# 動的リンクすると、makepkgがlibprotobuf-lite.so=<version>のように正確な
# sonameバージョンをパッケージの依存関係へ自動で埋め込む。そのため、この
# Dockerイメージのprotobufがホストの`pacman -Syu`に追従していないと、
# ビルド成果物がインストールできなくなる (このプロジェクトでこれまで複数回
# 発生)。fcitx5-mozc-ut等と同様に、protobuf自体をソースから静的リンクして
# このクラスの不具合そのものを無くす (pkg-community/PKGBUILDから参照する)。
# v21.12は、protobufがAbseilを必須依存にする直前の最後のリリース系列
# (v22.0以降はAbseilへの依存が必須になり、静的ビルドの手間が大きく増える)。
# proto3 optional (3.15以降で安定) とLITE_RUNTIMEはどちらも問題なく使える。
RUN curl -fsSL -o /tmp/protobuf.tar.gz \
        https://github.com/protocolbuffers/protobuf/releases/download/v21.12/protobuf-cpp-3.21.12.tar.gz \
    && echo "4eab9b524aa5913c6fffb20b2a8abf5ef7f95a80bc0701f3a6dbb4c607f73460  /tmp/protobuf.tar.gz" | sha256sum -c - \
    && mkdir -p /tmp/protobuf-build \
    && tar -xzf /tmp/protobuf.tar.gz -C /tmp/protobuf-build --strip-components=1 \
    && cmake -S /tmp/protobuf-build -B /tmp/protobuf-build/build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/protobuf-static \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -Dprotobuf_BUILD_SHARED_LIBS=OFF \
        -Dprotobuf_BUILD_TESTS=OFF \
        -Dprotobuf_BUILD_EXAMPLES=OFF \
        -Dprotobuf_BUILD_CONFORMANCE=OFF \
        -Dprotobuf_INSTALL=ON \
        -Dprotobuf_WITH_ZLIB=OFF \
    && cmake --build /tmp/protobuf-build/build \
    && cmake --install /tmp/protobuf-build/build \
    && rm -rf /tmp/protobuf.tar.gz /tmp/protobuf-build

# makepkg refuses to run as root, so build as an unprivileged user matching the
# host UID (so files written to the bind-mounted source tree stay host-owned).
RUN useradd -m -u ${BUILD_UID} -G wheel builder \
    && echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder

USER builder
WORKDIR /home/builder

# TEMPORARY diagnostic for a swift-bin extraction failure seen on another
# machine -- remove once the root cause is found.
RUN echo "--- /usr/lib/swift diagnostic ---" \
    && (ls -la /usr/lib/ | grep -i swift || echo "(no /usr/lib/swift* entry)") \
    && (stat /usr/lib/swift 2>&1 || true) \
    && (file /usr/lib/swift 2>&1 || true)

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
