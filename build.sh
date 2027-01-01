#!/bin/bash
# DockerパイプラインでHazkeyのパッケージをビルドし、packages/ に置く。
#
# hazkey-communityの各構成は、ブランチの組み合わせとしてvariant_branchesに
# 定義する。ソースはgitのオブジェクトから .build/<構成>/ に組み立てるため、
# hazkey-community/ でどのブランチをチェックアウトしていても結果は同じで、
# チェックアウトやブランチは変更しない。
set -euo pipefail

usage() {
    cat <<USAGE
使い方: $0 [オプション] <構成>...

構成 (複数可):
  community               コミュニティ版 (mainブランチ)
  community-emacs         community + hazkey.el (WSLなど、無変換キーを送れない環境向け)
  community-emacs-direct  community-emacs + fcitx5のDirect入力 (Linux実機向け)
  hazkey                  本家版 (hazkey/ のチェックアウトをそのままビルド)

オプション:
  --fetch          先にhazkey-communityのoriginをfetchする
  --dirty          hazkey-communityの未コミットの変更も含める (動作確認用)
  --rebuild-image  先にDockerイメージを作り直す (ホストでpacman -Syuした後に使う)
  -h, --help       この説明を表示する
USAGE
}

# 構成が合わせるブランチ (1つまたは2つ)
variant_branches() {
    case "$1" in
        community)              echo "main" ;;
        community-emacs)        echo "feature/emacs-client" ;;
        community-emacs-direct) echo "feature/emacs-client direct-input-mode-icon" ;;
    esac
}

die() { echo "エラー: $*" >&2; exit 1; }

cgit() { git -C hazkey-community "$@"; }

# ブランチのコミットをCOMMITに、その出所をORIGINに入れる。
# 手元のブランチがoriginより古いだけならoriginを、未pushのコミットがあれば手元を使う。
resolve() {
    local branch="$1" here there
    here=$(cgit rev-parse --verify --quiet "refs/heads/$branch^{commit}" || true)
    there=$(cgit rev-parse --verify --quiet "refs/remotes/origin/$branch^{commit}" || true)
    [ -n "$here$there" ] ||
        die "hazkey-communityに${branch}がありません。--fetchを付けて実行してください"
    if [ -z "$there" ] || { [ -n "$here" ] && [ "$here" != "$there" ] &&
            cgit merge-base --is-ancestor "$there" "$here"; }; then
        COMMIT=$here ORIGIN="$branch (手元、未push)"
    elif [ -z "$here" ] || cgit merge-base --is-ancestor "$here" "$there"; then
        COMMIT=$there ORIGIN="origin/$branch"
    else
        die "${branch}が手元とoriginで分岐しています。どちらかに揃えてください"
    fi
}

# 未コミットの変更 (未追跡のファイルを含む) を載せた一時的なコミットを出力する。
# 別のindexを使うので、実際のindexやブランチは変わらない。
snapshot_worktree() (
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    export GIT_INDEX_FILE="$tmp/index"
    export GIT_AUTHOR_NAME=build.sh GIT_AUTHOR_EMAIL=build@localhost
    export GIT_COMMITTER_NAME=build.sh GIT_COMMITTER_EMAIL=build@localhost
    cgit read-tree HEAD
    cgit add -A
    tree=$(cgit write-tree)
    cgit commit-tree "$tree" -p HEAD -m "build.sh snapshot"
)

# 構成のソースを .build/<構成>/ に組み立て、SOURCEとPKGVERを設定する。
prepare_source() {
    local variant="$1" branch current changes tree version meta path sha merged
    local commits=() ids="" suffix=""
    current=$(cgit branch --show-current)
    changes=$(cgit status --porcelain)
    for branch in $(variant_branches "$variant"); do
        resolve "$branch"
        ids+="_${COMMIT:0:7}"
        if [ "$branch" = "$current" ] && [ -n "$changes" ]; then
            if [ "$DIRTY" -eq 1 ]; then
                [ "$COMMIT" = "$(cgit rev-parse HEAD)" ] ||
                    die "${branch}がoriginより古いので、先にpullしてください"
                COMMIT=$(snapshot_worktree)
                ORIGIN+=" + 未コミットの変更"
                suffix=_dirty
            else
                echo "注意: ${branch}の未コミットの変更は含めません (含めるには--dirty)"
            fi
        fi
        echo "    ${ids: -7}  $ORIGIN"
        commits+=("$COMMIT")
    done
    if [ "$DIRTY" -eq 1 ] && [ -z "$suffix" ]; then
        echo "注意: この構成のブランチに未コミットの変更がないため、--dirtyの効果はありません"
    fi

    if [ "${#commits[@]}" -eq 1 ]; then
        tree=$(cgit rev-parse "${commits[0]}^{tree}")
    else
        merged=$(cgit merge-tree --write-tree "${commits[@]}") ||
            die "ブランチを合わせられません:"$'\n'"$merged"
        tree=${merged%%$'\n'*}
    fi

    # このファイルがないとENABLE_EMACSは無視され、hazkey.elが黙って抜け落ちる
    [ "$variant" = community ] ||
        cgit cat-file -e "$tree:emacs/CMakeLists.txt" 2>/dev/null ||
        die "ソースにemacs/CMakeLists.txtがなく、hazkey.elをパッケージに含められません"
    version=$(cgit show "$tree:CMakeLists.txt" |
        sed -n 's/^project(hazkey VERSION \([0-9.]*\).*/\1/p')
    [ -n "$version" ] || die "CMakeLists.txtからバージョンを読み取れません"

    SOURCE="$PWD/.build/$variant"
    rm -rf "$SOURCE"
    mkdir -p "$SOURCE"
    cgit archive --format=tar "$tree" | tar -x -C "$SOURCE"
    while IFS=$'\t' read -r meta path; do
        [[ $meta == 160000* ]] || continue
        sha=${meta##* }
        [ -e "hazkey-community/$path/.git" ] &&
            git -C "hazkey-community/$path" cat-file -e "$sha^{commit}" 2>/dev/null ||
            die "サブモジュール${path}に${sha:0:7}がありません。次を実行してください:
git submodule update --init --recursive"
        mkdir -p "$SOURCE/$path"
        git -C "hazkey-community/$path" archive --format=tar "$sha" | tar -x -C "$SOURCE/$path"
    done < <(cgit ls-tree -r "$tree")

    # パッケージ名と重なるcommunityは省く。pkgverには「-」を使えない
    variant=${variant#community}
    PKGVER="${version}${variant//-/_}${ids}${suffix}"
}

# makepkgを実行し、できたパッケージをBUILTに加える。
run_makepkg() {
    local service="$1" pattern="$2" tty=() files
    [ -t 0 ] && [ -t 1 ] || tty=(-T)
    docker compose run --rm "${tty[@]}" "$service" makepkg -f --noconfirm
    files=$(compgen -G "packages/$pattern") || die "packages/${pattern}が見つかりません"
    BUILT+=("$(xargs -d '\n' ls -t <<<"$files" | sed -n 1p)")
}

build() {
    echo "==> $1"
    if [ "$1" = hazkey ]; then
        run_makepkg pkgbuild 'fcitx5-hazkey-[0-9]*.pkg.tar.zst'
        return
    fi
    prepare_source "$1"
    echo "    pkgver=$PKGVER"
    HAZKEY_COMMUNITY_SRC="$SOURCE" HAZKEY_PKGVER="$PKGVER" \
        run_makepkg community-pkgbuild "fcitx5-hazkey-community-$PKGVER-*.pkg.tar.zst"
}

main() {
    cd "$(dirname "${BASH_SOURCE[0]}")"
    local arg fetch=0 rebuild_image=0 targets=()
    DIRTY=0 BUILT=()
    for arg in "$@"; do
        case "$arg" in
            --fetch) fetch=1 ;;
            --dirty) DIRTY=1 ;;
            --rebuild-image) rebuild_image=1 ;;
            -h|--help) usage; exit ;;
            community|community-emacs|community-emacs-direct|hazkey) targets+=("$arg") ;;
            *) usage >&2; exit 1 ;;
        esac
    done
    [ "${#targets[@]}" -gt 0 ] || { usage >&2; exit 1; }

    [ -e hazkey-community/.git ] ||
        die "先に git submodule update --init --recursive を実行してください"
    if [ "$fetch" -eq 1 ]; then
        cgit fetch origin
    fi
    if [ "$rebuild_image" -eq 1 ] || ! docker image inspect hazkey-dev >/dev/null 2>&1; then
        docker compose build dev
    fi
    mkdir -p packages

    for arg in "${targets[@]}"; do
        build "$arg"
    done
    echo
    echo "完成しました。インストールするには:"
    printf '  sudo pacman -U %s\n' "${BUILT[@]}"
}

# sourceしたときは関数の定義だけを行う
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
