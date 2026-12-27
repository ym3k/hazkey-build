# 目的
hazkey を改良する
- fcitx5-mozc のように、Direct 入力を行う
- 無変換で direct 入力、ひらがなキーで 日本語入力開始
# 作業場所の構成
- ソースは `hazkey/`（git リポジトリ）。git 操作は必ず `git -C hazkey ...` で行う
- Dockerfile / compose.yaml などの開発環境は HAZKEY/ 直下に置く。hazkey/ の中には置かない
- ビルドとテストは Docker 内で行う（例：`docker compose run --rm dev ...`）

# ビルド環境
- archlinux のコンテナ内でビルドし、ホストに成果物のパッケージをおく。
- https://aur.archlinux.org/packages/fcitx5-hazkey のPKGBUILDでパッケージにする

