# HAZKEY ビルド環境

[hazkey](https://github.com/7ka-Hiira/hazkey) (本家) と
[hazkey-community](https://github.com/presire/hazkey-community) (コミュニティ版フォーク)
のための、Dockerベースのビルド環境。fcitx5向け日本語入力メソッド。
全てArch Linuxコンテナ内でビルドし、成果物のパッケージはホストの`packages/`に置かれる。

(English: [README.md](README.md))

## 構成

- `hazkey/`、`hazkey-community/` -- gitのsubmodule。実際のソースツリー。
  それぞれ独立したgitリポジトリ(別々のremote・ブランチ・履歴を持つ)。
- `Dockerfile`、`compose.yaml` -- 共有のArch Linuxビルドイメージ。
- `pkg/PKGBUILD` -- `hazkey/`を`fcitx5-hazkey`としてパッケージ化する。
- `pkg-community/PKGBUILD` -- `hazkey-community/`を`fcitx5-hazkey-community`
  としてパッケージ化する(両方が共存できるよう別名でインストールされる)。
- `packages/` -- ビルド成果物(`.pkg.tar.zst`)。gitignore対象。
- `build.sh` -- Dockerビルドパイプラインのラッパースクリプト。

## 前提条件

- Dockerと`docker compose`。
- 新規clone直後はsubmoduleのチェックアウトが必要:
  `git submodule update --init --recursive`

## パッケージのビルド

```
./build.sh community                   # コミュニティ版
./build.sh hazkey                      # 本家版 (fcitx5-hazkey)
./build.sh --rebuild-image community   # Dockerイメージも先に作り直す
```

ビルドされるのは、各submoduleで今チェックアウトしている内容 (未コミットの変更を含む)。
コミュニティ版の機能は、`hazkey-community/`のブランチで切り替える。

| ブランチ | Emacs拡張 | fcitx5のDirect入力 | 用途 |
|:---|:---:|:---:|:---|
| `main` | - | - | 追加機能なし |
| `feature/emacs-client` | あり | - | WSLなど、無変換キーを送れない環境 |
| `direct-input-mode-icon` | あり | あり | Linux実機 |

```
git -C hazkey-community switch direct-input-mode-icon
git -C hazkey-community pull
git -C hazkey-community submodule update --init --recursive
./build.sh community
```

どのブランチも同じパッケージ名なので、`pacman -U`でそのまま入れ替えられる。
今入っているものは、`pacman -Q fcitx5-hazkey-community`のバージョン
(ブランチ名とコミットを含む) で分かる。

Emacs拡張は`feature/emacs-client`で直し、`direct-input-mode-icon`へマージする。

成果物は`packages/`以下に生成される。インストールは自分で行うこと:

```
sudo pacman -U packages/<build.shが表示したファイル名>
```

**ホストで`pacman -Syu`した後は、Dockerイメージも必ず作り直すこと**
(上記の`--rebuild-image`、または`docker compose build dev`)。ビルドイメージは
ビルド時点のパッケージバージョンを固定しているため、ホスト側の
`protobuf`/`qt6-base`等がイメージに追従せず先に進んでしまうと、ビルドが
失敗したり、pacmanで解決できない依存バージョンのパッケージができてしまう。

## protobufはシステムパッケージではなく静的にベンダリングしている

両パッケージとも、ベンダリングしたprotobuf v21.12をソースから静的リンクして
いる(Dockerfile内でビルドし、イメージの`/opt/protobuf-static`へインストール
済み。各PKGBUILDが`-D`フラグと`PKG_CONFIG_PATH`で`find_package(Protobuf)`を
そこへ向けており、どちらのソースツリー自体のCMakeファイルも無改変)。

これは繰り返し発生していた問題への対応: Archの`protobuf`パッケージへ動的
リンクすると、makepkgが`libprotobuf-lite.so=<version>`のように正確な
sonameバージョンをランタイム依存関係へ自動で埋め込んでしまう。そのため、
ホスト側のprotobufバージョンがDockerイメージより先に進むと、途端に壊れて
いた。

v21.12は、protobufがAbseilを必須依存にする直前の最後のリリース系列で、
静的ビルドの手間がシンプルに済む。

## 手動・反復的な開発

パッケージを毎回フルビルドせず、編集→コンパイル→確認を素早く回したい場合:

```
docker compose run --rm dev bash             # またはcommunity-dev
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

このイメージではprotobufがもはやシステムパッケージではないため(上記参照)、
素の`cmake -B build`は`find_package(Protobuf REQUIRED)`で失敗する。
`pkg-community/PKGBUILD`の`build()`と同じ方法で、イメージ内のベンダリング
済みビルドを指定すること:

```
PKG_CONFIG_PATH=/opt/protobuf-static/lib/pkgconfig \
    cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DProtobuf_INCLUDE_DIR=/opt/protobuf-static/include \
        -DProtobuf_LIBRARY=/opt/protobuf-static/lib/libprotobuf.a \
        -DProtobuf_LITE_LIBRARY=/opt/protobuf-static/lib/libprotobuf-lite.a \
        -DProtobuf_PROTOC_EXECUTABLE=/opt/protobuf-static/bin/protoc
cmake --build build
```
