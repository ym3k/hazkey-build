#!/bin/bash
# DockerパイプラインでHazkeyのパッケージをビルドし、packages/ に置く。
# ビルドするのは、各submoduleで今チェックアウトしている内容 (未コミットの変更を含む)。
set -euo pipefail

usage() {
    cat <<USAGE
使い方: $0 [--rebuild-image] <community|hazkey>

  community  コミュニティ版 (hazkey-community/ でチェックアウト中のブランチ)
  hazkey     本家版 (hazkey/ でチェックアウト中の内容)

  --rebuild-image  先にDockerイメージを作り直す (ホストでpacman -Syuした後に使う)

コミュニティ版の機能は、ブランチで切り替える:
  main                    追加機能なし
  feature/emacs-client    Emacs拡張
  direct-input-mode-icon  Emacs拡張 + fcitx5のDirect入力

  例: git -C hazkey-community switch direct-input-mode-icon
      $0 community
USAGE
}

die() { echo "エラー: $*" >&2; exit 1; }

# サブモジュールが、チェックアウト中のブランチの記録と一致しているか確かめる。
# ブランチを切り替えても、サブモジュールは自動では切り替わらない。
check_submodules() {
    local stale
    stale=$(git -C hazkey-community submodule status | grep '^[-+U]' || true)
    [ -z "$stale" ] || die "サブモジュールがブランチと合っていません:
$stale
次を実行してください:
git -C hazkey-community submodule update --init --recursive"
}

# バージョン、ブランチ名、コミットからpkgverを作る (「-」や「/」は使えない)。
community_pkgver() {
    local version branch dirty=""
    version=$(sed -n 's/^project(hazkey VERSION \([0-9.]*\).*/\1/p' hazkey-community/CMakeLists.txt)
    [ -n "$version" ] || die "CMakeLists.txtからバージョンを読み取れません"
    branch=$(git -C hazkey-community branch --show-current)
    [ -z "$(git -C hazkey-community status --porcelain --untracked-files=no)" ] || dirty=_dirty
    echo "${version}_${branch:+${branch//[^A-Za-z0-9.]/_}_}$(git -C hazkey-community rev-parse --short=7 HEAD)$dirty"
}

run_makepkg() {
    local service="$1" pattern="$2" tty=() files
    [ -t 0 ] && [ -t 1 ] || tty=(-T)
    docker compose run --rm "${tty[@]}" "$service" makepkg -f --noconfirm
    files=$(compgen -G "packages/$pattern") || die "packages/${pattern}が見つかりません"
    echo
    echo "完成しました。インストールするには:"
    echo "  sudo pacman -U $(xargs -d '\n' ls -t <<<"$files" | sed -n 1p)"
}

main() {
    cd "$(dirname "${BASH_SOURCE[0]}")"
    local arg target="" rebuild_image=0
    for arg in "$@"; do
        case "$arg" in
            --rebuild-image) rebuild_image=1 ;;
            -h|--help) usage; exit ;;
            community|hazkey) target="$arg" ;;
            *) usage >&2; exit 1 ;;
        esac
    done
    [ -n "$target" ] || { usage >&2; exit 1; }

    if [ "$target" = community ]; then
        [ -e hazkey-community/.git ] ||
            die "先に git submodule update --init --recursive を実行してください"
        check_submodules
        HAZKEY_PKGVER=$(community_pkgver)
        export HAZKEY_PKGVER
        echo "==> community: $HAZKEY_PKGVER"
    fi
    if [ "$rebuild_image" -eq 1 ] || ! docker image inspect hazkey-dev >/dev/null 2>&1; then
        docker compose build dev
    fi
    mkdir -p packages

    case "$target" in
        community) run_makepkg community-pkgbuild "fcitx5-hazkey-community-$HAZKEY_PKGVER-*.pkg.tar.zst" ;;
        hazkey)    run_makepkg pkgbuild 'fcitx5-hazkey-[0-9]*.pkg.tar.zst' ;;
    esac
}

# sourceしたときは関数の定義だけを行う
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
