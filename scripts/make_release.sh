#!/bin/bash
# 生成放到发布页的完整安装包：工程文件 + Clash Verge 安装包 + 许可证。只生成文件，不上传、不打标签、不推送。
#
# 前置条件：
#   - Apple 芯片的 Mac，能访问 github.com；在本工程的 git 工作区里运行；
#   - 标签已经打好，并且它的提交已推送到 origin 的 main；
#   - packages/ 里有 Clash 离线包（没有就先运行 bash install.sh --update-package）。
# 用法见 -h。由维护者手工运行，安装时用不到。
set -Eeuo pipefail

usage() {
  cat <<'USAGE'
生成完整安装包 ai-toolkit-macos-arm64.zip 和它的校验值文件 .sha256

用法：
  bash scripts/make_release.sh 标签 [输出目录]

示例：
  bash scripts/make_release.sh v0.3.0             放到工程的 dist/
  bash scripts/make_release.sh v0.3.0 ~/Desktop   放到指定目录

工程文件取自标签，不是当前目录，所以没提交的改动和没跟踪的文件不会进包。
离线包用 packages/ 里版本最高的那个，按它自己的版本核对官方校验值和签名。
输出目录里已有同名文件时不覆盖，先自己移走。

退出码：0 成功，1 某一步没有通过，2 参数错误。
USAGE
}
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  ''|-*) echo '缺少标签，用法见 -h' >&2; exit 2 ;;
esac
if [ $# -gt 2 ]; then echo '参数太多，用法见 -h' >&2; exit 2; fi

TAG="$1"
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT_DIR="${2:-$ROOT/dist}"
NAME=ai-toolkit-macos-arm64.zip
# 下面几个是被加载的文件要用的，这里不提供对应选项
PKG_DIR="${AI_TOOLKIT_PACKAGES:-$ROOT/packages}"
# shellcheck disable=SC2034
DRY_RUN=0 ASSUME_YES=1 CLASH_URL='' ONLY=''
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"
# shellcheck source=lib/download.sh
. "$ROOT/lib/download.sh"
# shellcheck source=platforms/macos-arm64.sh
. "$ROOT/platforms/macos-arm64.sh"
cleanup() { trap - ERR; set +e; download_cleanup; platform_cleanup; }
trap cleanup EXIT

step "核对标签 ${TAG}"
for f in "$OUT_DIR/$NAME" "$OUT_DIR/$NAME.sha256"; do
  if [ -e "$f" ]; then die "${f} 已经存在，不覆盖。请先移走"; fi
done
commit=$(git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG^{commit}") || die "没有标签 ${TAG}"
git -C "$ROOT" fetch -q origin main || die '取不到 origin 的 main'
git -C "$ROOT" merge-base --is-ancestor "$commit" FETCH_HEAD || die "标签 ${TAG} 的提交不在 origin 的 main 上，先推送再打包"
pass "提交 ${commit} 在 origin/main 上"

step '核对 Clash 离线包'
find_offline
if [ -z "$SRC_AT" ]; then die "${PKG_DIR} 里没有离线包，先运行 bash install.sh --update-package"; fi
dmg="$SRC_AT"; ver="$SRC_VER"
# 按离线包自己的版本查，不是最新版：官方随时会发新版，两者可能对不上
read -r _ _ sha <<EOT
$(release_asset "$REPO" "tags/v$ver" "^Clash\\.Verge_${ver//./\\.}_aarch64\\.dmg\$")
EOT
if [ -z "$sha" ]; then die "查不到 Clash Verge ${ver} 的官方校验值，不打包"; fi
if [ "$(shasum -a 256 "$dmg" | cut -d' ' -f1)" != "$sha" ]; then die "离线包 ${ver} 的校验值与官方公布的不一致，不打包"; fi
pass "${ver} 校验值与官方一致"
CLASH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/ai-toolkit.XXXXXX")
open_dmg "$dmg"
# 内核是另一个项目的程序，许可证要求说明源码在哪，所以记下具体版本
mac="$CLASH_MNT/Clash Verge.app/Contents/MacOS"
core=$("$mac/verge-mihomo" -v | sed -nE '1s/^Mihomo Meta (v[0-9.]+) .*/\1/p')
alpha=$("$mac/verge-mihomo-alpha" -v | sed -nE '1s/^Mihomo Meta alpha-([0-9a-f]+) .*/\1/p')
if [ -z "$core" ] || [ -z "$alpha" ]; then die '读不出随包内核的版本，写不了来源说明'; fi

step '放入文件'
top="$CLASH_TMP/out/ai-toolkit"; lic="$top/packages/licenses"
mkdir -p "$top"
git -C "$ROOT" archive "$commit" | tar -x -C "$top"
mkdir -p "$lic"
cp "$dmg" "$top/packages/"
raw=https://raw.githubusercontent.com
# 参数：仓库、标签、存成什么名字
get_license() {
  curl -fsSL -m 30 --retry 3 --proto '=https' "$raw/$1/$2/LICENSE" -o "$lic/$3" || die "取不到 $1 的许可证"
  grep -q 'GNU GENERAL PUBLIC LICENSE' "$lic/$3" || die "$1 的许可证不是预期的 GPL，请先看一遍再决定怎么写说明"
}
get_license "$REPO" "v$ver" clash-verge-rev.txt
get_license MetaCubeX/mihomo "$core" mihomo.txt
cat > "$top/packages/NOTICE.txt" <<EOT
ai-toolkit ${TAG} (${commit})

This directory contains an unmodified third-party installer. It is not covered by ai-toolkit's MIT license.
本目录附带第三方安装包，原样未改，不适用 ai-toolkit 的 MIT 许可证。

Clash.Verge_${ver}_aarch64.dmg
  SHA-256  ${sha}
  License  GPL-3.0, see licenses/clash-verge-rev.txt
  Source   https://github.com/${REPO}/tree/v${ver}
  Includes https://github.com/clash-verge-rev/clash-verge-service-ipc (GPL-3.0)
  Includes mihomo, GPL-3.0, see licenses/mihomo.txt
    https://github.com/MetaCubeX/mihomo/tree/${core}
    https://github.com/MetaCubeX/mihomo/tree/${alpha}
EOT

step '打包并核对内容'
(cd "$CLASH_TMP/out" && /usr/bin/zip -q -r -X "$CLASH_TMP/$NAME" ai-toolkit)
list=$(/usr/bin/unzip -Z1 "$CLASH_TMP/$NAME")
# 导出的 Clash 配置含节点凭据，绝不能进包；tests 里那份是虚构的
bad=$(printf '%s\n' "$list" | grep -E '(^|/)(clash-config|\.git|out)/' | grep -v '^ai-toolkit/tests/e2e/clash-config/' || true)
if [ -n "$bad" ]; then die "包里有不该出现的文件：${bad}"; fi
if [ "$(printf '%s\n' "$list" | grep -c '\.dmg$')" != 1 ]; then die '包里应当只有一个 Clash 安装包'; fi
mkdir -p "$OUT_DIR"
mv -n "$CLASH_TMP/$NAME" "$OUT_DIR/$NAME"
(cd "$OUT_DIR" && shasum -a 256 "$NAME" > "$NAME.sha256")
ok "$(human "$(file_size "$OUT_DIR/$NAME")")，$(printf '%s\n' "$list" | grep -vc '/$') 个文件：${OUT_DIR}/${NAME}"
say "SHA-256：$(cut -d' ' -f1 "$OUT_DIR/$NAME.sha256")"
say '接下来由你决定是否上传到发布页。'
