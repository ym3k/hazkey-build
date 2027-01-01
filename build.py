#!/usr/bin/env python3
"""DockerパイプラインでHazkeyのパッケージをビルドする。

hazkey-communityの各構成は、ブランチの組み合わせとして下のVARIANTSに定義する。
ソースはgitのオブジェクトから .build/<構成>/ に組み立てるため、
hazkey-community/ でどのブランチをチェックアウトしていても結果は同じで、
チェックアウトやブランチは変更しない。
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
COMMUNITY = ROOT / "hazkey-community"
PACKAGES = ROOT / "packages"
IMAGE = "hazkey-dev"

# 構成名: (説明, 合わせるブランチ (1つまたは2つ))
VARIANTS = {
    "emacs": (
        "community + hazkey.el (WSLなど、無変換キーを送れない環境向け)",
        ["feature/emacs-client"],
    ),
    "emacs-direct": (
        "community + hazkey.el + fcitx5のDirect入力 (Linux実機向け)",
        ["feature/emacs-client", "direct-input-mode-icon"],
    ),
}
TARGETS = [*VARIANTS, "hazkey"]


def die(message):
    sys.exit(f"エラー: {message}")


def git(*args, cwd=COMMUNITY, env=None, check=True):
    result = subprocess.run(["git", *args], cwd=cwd, text=True, capture_output=True,
                            env={**os.environ, **(env or {})})
    if check and result.returncode != 0:
        die(f"git {' '.join(args)} ({cwd}):\n{result.stdout}{result.stderr}")
    return result


def resolve(branch):
    """ブランチのコミットを返す。

    手元のブランチがoriginより古いだけのときはoriginを使い、
    未pushのコミットがあるときは手元を使う。
    """
    def commit(ref):
        return git("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}",
                   check=False).stdout.strip()

    local, remote = commit(f"refs/heads/{branch}"), commit(f"refs/remotes/origin/{branch}")
    if not (local or remote):
        die(f"hazkey-communityに{branch}がありません。--fetchを付けて実行してください")

    def contains(new, old):
        return git("merge-base", "--is-ancestor", old, new, check=False).returncode == 0

    if not remote or (local and local != remote and contains(local, remote)):
        return local, f"{branch} (手元、未push)"
    if local and not contains(remote, local):
        die(f"{branch}が手元とoriginで分岐しています。どちらかに揃えてください")
    return remote, f"origin/{branch}"


def snapshot_worktree():
    """未コミットの変更 (未追跡のファイルを含む) を載せた一時的なコミットを返す。

    別のindexを使うので、実際のindexやブランチは変わらない。
    """
    with tempfile.TemporaryDirectory() as tmp:
        env = {"GIT_INDEX_FILE": f"{tmp}/index",
               **{f"GIT_{role}_{key}": value for role in ("AUTHOR", "COMMITTER")
                  for key, value in (("NAME", "build.py"), ("EMAIL", "build@localhost"))}}
        git("read-tree", "HEAD", env=env)
        git("add", "-A", env=env)
        tree = git("write-tree", env=env).stdout.strip()
        return git("commit-tree", tree, "-p", "HEAD", "-m", "build.py snapshot",
                   env=env).stdout.strip()


def extract(repo, tree, dest):
    dest.mkdir(parents=True, exist_ok=True)
    archive = subprocess.Popen(["git", "archive", "--format=tar", tree],
                               cwd=repo, stdout=subprocess.PIPE)
    tar = subprocess.run(["tar", "-x", "-C", str(dest)], stdin=archive.stdout)
    archive.stdout.close()
    if archive.wait() != 0 or tar.returncode != 0:
        die(f"{repo}の{tree}を展開できませんでした")


def prepare_source(variant, dirty):
    """構成のソースを組み立て、(ディレクトリ, pkgver) を返す。"""
    branches = VARIANTS[variant][1]
    current = git("branch", "--show-current").stdout.strip()
    has_changes = bool(git("status", "--porcelain").stdout.strip())
    commits, ids, used_dirty = [], [], False
    for branch in branches:
        commit, source = resolve(branch)
        ids.append(commit[:7])
        if branch == current and has_changes:
            if dirty:
                if commit != git("rev-parse", "HEAD").stdout.strip():
                    die(f"{branch}がoriginより古いので、先にpullしてください")
                commit, used_dirty = snapshot_worktree(), True
                source += " + 未コミットの変更"
            else:
                print(f"注意: {branch}の未コミットの変更は含めません (含めるには--dirty)")
        print(f"    {ids[-1]}  {source}")
        commits.append(commit)
    if dirty and not used_dirty:
        print("注意: この構成のブランチに未コミットの変更がないため、--dirtyの効果はありません")

    if len(commits) == 1:
        tree = git("rev-parse", f"{commits[0]}^{{tree}}").stdout.strip()
    else:
        merged = git("merge-tree", "--write-tree", *commits, check=False)
        if merged.returncode != 0:
            die(f"ブランチを合わせられません:\n{merged.stdout}{merged.stderr}")
        tree = merged.stdout.split()[0]

    # このファイルがないとENABLE_EMACSは無視され、hazkey.elが黙って抜け落ちる
    if git("cat-file", "-e", f"{tree}:emacs/CMakeLists.txt", check=False).returncode != 0:
        die("ソースにemacs/CMakeLists.txtがなく、hazkey.elをパッケージに含められません。\n"
            "未コミットの場合は、コミットするか--dirtyを付けてください")
    version = re.search(r"^project\(hazkey VERSION ([0-9.]+)",
                        git("show", f"{tree}:CMakeLists.txt").stdout, re.M)
    if not version:
        die("CMakeLists.txtからバージョンを読み取れません")

    dest = ROOT / ".build" / variant
    if dest.exists():
        shutil.rmtree(dest)
    extract(COMMUNITY, tree, dest)
    for line in git("ls-tree", "-r", tree).stdout.splitlines():
        meta, path = line.split("\t", 1)
        mode, _, sha = meta.split()
        if mode != "160000":
            continue
        repo = COMMUNITY / path
        if (not (repo / ".git").exists()
                or git("cat-file", "-e", f"{sha}^{{commit}}", cwd=repo, check=False).returncode):
            die(f"サブモジュール{path}に{sha[:7]}がありません。次を実行してください:\n"
                "git submodule update --init --recursive")
        extract(repo, sha, dest / path)

    # pkgverには「-」を使えない
    pkgver = "_".join([version[1], variant.replace("-", "_"), *ids,
                       *(["dirty"] if used_dirty else [])])
    return dest, pkgver


def compose(*args, env=None):
    result = subprocess.run(["docker", "compose", *args], cwd=ROOT,
                            env={**os.environ, **(env or {})})
    if result.returncode != 0:
        die(f"docker compose {args[0]}が失敗しました")


def makepkg(service, pattern, env=None):
    no_tty = [] if sys.stdin.isatty() and sys.stdout.isatty() else ["-T"]
    compose("run", "--rm", *no_tty, service, "makepkg", "-f", "--noconfirm", env=env)
    built = sorted(PACKAGES.glob(pattern), key=lambda p: p.stat().st_mtime)
    if not built:
        die(f"packages/{pattern}が見つかりません")
    return built[-1]


def build(target, dirty):
    print(f"==> {target}", flush=True)
    if target == "hazkey":
        return makepkg("pkgbuild", "fcitx5-hazkey-[0-9]*.pkg.tar.zst")
    source, pkgver = prepare_source(target, dirty)
    print(f"    pkgver={pkgver}", flush=True)
    return makepkg("community-pkgbuild", f"fcitx5-hazkey-community-{pkgver}-*.pkg.tar.zst",
                   env={"HAZKEY_COMMUNITY_SRC": str(source), "HAZKEY_PKGVER": pkgver})


def main():
    lines = [f"  {name:<14}{text}" for name, (text, _) in VARIANTS.items()]
    lines.append(f"  {'hazkey':<14}本家版 (hazkey/ のチェックアウトをそのままビルド)")
    parser = argparse.ArgumentParser(
        description="Hazkeyのパッケージをビルドし、packages/に置く。",
        epilog="構成:\n" + "\n".join(lines),
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("targets", nargs="+", choices=TARGETS, metavar="構成",
                        help="ビルドする構成 (複数可)")
    parser.add_argument("--fetch", action="store_true",
                        help="先にhazkey-communityのoriginをfetchする")
    parser.add_argument("--dirty", action="store_true",
                        help="hazkey-communityの未コミットの変更も含める (動作確認用)")
    parser.add_argument("--rebuild-image", action="store_true",
                        help="先にDockerイメージを作り直す (ホストでpacman -Syuした後に使う)")
    args = parser.parse_args()

    if not (COMMUNITY / ".git").exists():
        die("先に git submodule update --init --recursive を実行してください")
    if args.fetch:
        git("fetch", "origin")
    if args.rebuild_image or subprocess.run(["docker", "image", "inspect", IMAGE],
                                            capture_output=True).returncode != 0:
        compose("build", "dev")
    PACKAGES.mkdir(exist_ok=True)

    built = [build(target, args.dirty) for target in dict.fromkeys(args.targets)]
    print("\n完成しました。インストールするには:")
    for package in built:
        print(f"  sudo pacman -U {package.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
