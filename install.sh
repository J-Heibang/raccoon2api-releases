#!/usr/bin/env bash
# 小浣熊 2API 一键安装 / 升级脚本
#
# 用法：
#   curl -fsSL https://raw.githubusercontent.com/J-Heibang/raccoon2api-releases/main/install.sh | bash
#   RACCOON_DIR="$HOME/raccoon" PORT=9799 INSTALL_VERSION=v0.18.22 bash install.sh
#   RACCOON_PKG=./raccoon-ubuntu22.04-x86_64-v0.18.22.tar.gz bash install.sh
#
# 环境变量：
#   RACCOON_DIR         安装根目录，默认 $HOME/raccoon
#   PORT                正式服务端口，默认 9799，供启动提示使用
#   REPO                GitHub 仓库，默认 J-Heibang/raccoon2api-releases
#   INSTALL_VERSION     GitHub Release tag，默认 latest
#   RACCOON_PKG         本地安装包路径，设置后跳过在线下载
#   RACCOON_PKG_SHA256  本地安装包的 SHA-256，可选
#   SKIP_START          设为 1 时只安装，跳过启动和形态检查
#   SMOKE_PORT          指定启动验证端口，默认自动选择

set -euo pipefail

RACCOON_DIR="${RACCOON_DIR:-$HOME/raccoon}"
PORT="${PORT:-9799}"
REPO="${REPO:-J-Heibang/raccoon2api-releases}"
INSTALL_VERSION="${INSTALL_VERSION:-latest}"
SKIP_START="${SKIP_START:-0}"
VERSION_PATTERN='v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?'
PACKAGE_EXTENSION='(tar\.gz|tgz|tar\.zst|tzst)'

say()  { printf '  %s\n' "$*"; }
ok()   { printf '  [OK] %s\n' "$*"; }
warn() { printf '  [!!] %s\n' "$*" >&2; }
die()  { printf '\n  错误：%s\n\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "缺少命令：$1"; }

valid_port() {
  [[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] && (( "$1" <= 65535 ))
}

port_busy() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    [[ -n "$(ss -H -ltn "sport = :$port" 2>/dev/null)" ]]
  else
    (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null
  fi
}

free_port() {
  local candidate attempt
  if command -v python3 >/dev/null 2>&1; then
    candidate="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')" || return 1
    if [[ "$candidate" != "$PORT" ]] && ! port_busy "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  fi
  for ((attempt = 0; attempt < 40; attempt++)); do
    candidate=$((20000 + RANDOM))
    if [[ "$candidate" != "$PORT" ]] && ! port_busy "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

parse_release() {
  local json="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as release_file:
    release = json.load(release_file)
tag = release["tag_name"]
prefix = f"raccoon-ubuntu22.04-x86_64-{tag}"
assets = {asset["name"]: asset for asset in release["assets"]}
asset = next((assets[prefix + ext] for ext in (".tar.gz", ".tgz", ".tar.zst", ".tzst")
              if prefix + ext in assets), {})
print(tag)
print(asset.get("name") or "")
print(asset.get("browser_download_url") or "")
print(asset.get("digest") or "")
PY
  else
    jq -r '
      .tag_name as $tag
      | ("raccoon-ubuntu22.04-x86_64-" + $tag) as $prefix
      | (.assets | INDEX(.name)) as $assets
      | ([ ".tar.gz", ".tgz", ".tar.zst", ".tzst" ]
          | map($assets[$prefix + .]) | map(select(. != null)) | first // {}) as $asset
      | $tag, ($asset.name // ""), ($asset.browser_download_url // ""), ($asset.digest // "")
    ' "$json"
  fi
}

download_release() {
  local url="$1" destination="$2" attempt
  local progress=(--silent --show-error)
  local protocol=()
  if [[ -t 2 ]]; then
    progress=(--progress-bar --show-error)
  fi
  for attempt in 1 2 3; do
    if (( attempt == 2 )); then
      protocol=(--http1.1)
    else
      protocol=()
    fi
    if curl --fail --location "${protocol[@]}" "${progress[@]}" --connect-timeout 10 \
        --speed-limit 1024 --speed-time 45 --max-time 1800 --continue-at - \
        "$url" -o "$destination"; then
      return 0
    fi
    if (( attempt < 3 )); then
      warn "下载中断，将尝试继续下载（第 $((attempt + 1))/3 次）"
      sleep 2
    fi
  done
  return 1
}

stop_smoke() {
  if [[ -n "$SMOKE_PID" ]]; then
    kill -TERM -- "-$SMOKE_PID" 2>/dev/null || true
    wait "$SMOKE_PID" 2>/dev/null || true
    SMOKE_PID=
  fi
}

cleanup() {
  stop_smoke
  [[ -z "$LINK_STAGE" ]] || rm -rf -- "$LINK_STAGE"
  [[ -z "$STAGE" ]] || rm -rf -- "$STAGE"
  rm -rf -- "$TMP"
}

printf '\n小浣熊 2API 安装脚本\n--------------------------------------------\n'
[[ "$(uname -s)" = Linux ]] || die "仅支持 Linux"
case "$(uname -m)" in
  x86_64|amd64) say "架构：x86_64" ;;
  *) die "暂不支持该架构：$(uname -m)（当前仅 x86_64）" ;;
esac
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  say "系统：${PRETTY_NAME:-unknown}"
fi

need tar
need flock
valid_port "$PORT" || die "PORT 必须是 1 到 65535 之间的十进制端口号"
[[ "$SKIP_START" = 0 || "$SKIP_START" = 1 ]] || die "SKIP_START 只接受 0 或 1"
if [[ "$SKIP_START" = 0 ]]; then
  need curl
  need setsid
  if [[ -n "${SMOKE_PORT:-}" ]]; then
    valid_port "$SMOKE_PORT" || die "SMOKE_PORT 必须是 1 到 65535 之间的十进制端口号"
    [[ "$SMOKE_PORT" != "$PORT" ]] || die "SMOKE_PORT 必须与正式服务端口 PORT 不同"
  fi
fi

mkdir -p -- "$RACCOON_DIR"
RACCOON_DIR="$(cd -- "$RACCOON_DIR" && pwd -P)"
RELEASES="$RACCOON_DIR/releases"
CURRENT="$RACCOON_DIR/current"
DATA="$RACCOON_DIR/data"
say "安装根：$RACCOON_DIR"

exec 9<"$RACCOON_DIR"
flock -n 9 || die "同一安装目录已有安装脚本在运行，请稍后重试"
if [[ -e "$CURRENT" && ! -L "$CURRENT" ]]; then
  die "current 已存在且不是软链：$CURRENT"
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/raccoon-install.XXXXXX")"
TMP="$(cd -- "$TMP" && pwd -P)"
STAGE=
LINK_STAGE=
SMOKE_PID=
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 准备本地包或从 GitHub 下载指定平台的附件。
EXPECT_SHA=
if [[ -n "${RACCOON_PKG:-}" ]]; then
  [[ -f "$RACCOON_PKG" ]] || die "指定的安装包不存在：$RACCOON_PKG"
  PKG_NAME="$(basename -- "$RACCOON_PKG")"
  PKG="$TMP/$PKG_NAME"
  cp -- "$RACCOON_PKG" "$PKG"
  VERSION=
  if [[ "$PKG_NAME" =~ (^|[-_])($VERSION_PATTERN)\.$PACKAGE_EXTENSION$ ]]; then
    VERSION="${BASH_REMATCH[2]}"
  fi
  EXPECT_SHA="${RACCOON_PKG_SHA256:-}"
  say "本地安装包：$PKG_NAME"
else
  need curl
  if ! command -v python3 >/dev/null 2>&1 && ! command -v jq >/dev/null 2>&1; then
    die "在线安装需要 python3 或 jq 解析 Release 信息。也可用 RACCOON_PKG 安装本地包"
  fi
  if [[ "$INSTALL_VERSION" = latest ]]; then
    RELEASE_URL="https://api.github.com/repos/$REPO/releases/latest"
  else
    [[ "$INSTALL_VERSION" =~ ^$VERSION_PATTERN$ ]] || die "无效的版本标签：$INSTALL_VERSION"
    RELEASE_URL="https://api.github.com/repos/$REPO/releases/tags/$INSTALL_VERSION"
  fi
  say "查询发布信息：$REPO（$INSTALL_VERSION）"
  JSON="$TMP/release.json"
  curl -fsSL --connect-timeout 10 --max-time 30 -H 'Accept: application/vnd.github+json' \
       "$RELEASE_URL" -o "$JSON" || die "无法获取 Release 信息，请检查网络、仓库及版本标签"
  RELEASE="$(parse_release "$JSON")" || die "无法解析 Release 信息"
  mapfile -t METADATA <<< "$RELEASE"
  VERSION="${METADATA[0]:-}"
  PKG_NAME="${METADATA[1]:-}"
  ASSET_URL="${METADATA[2]:-}"
  DIGEST="${METADATA[3]:-}"
  [[ "$VERSION" =~ ^$VERSION_PATTERN$ ]] || die "Release 版本标签格式无效"
  [[ -n "$PKG_NAME" && "$ASSET_URL" = https://* ]] \
    || die "Release $VERSION 缺少 Ubuntu 22.04 x86_64 安装包"
  if [[ -n "$DIGEST" ]]; then
    [[ "$DIGEST" = sha256:* ]] || die "Release 安装包的校验格式无效"
    EXPECT_SHA="${DIGEST#sha256:}"
    [[ -n "$EXPECT_SHA" ]] || die "Release 安装包的 SHA-256 为空"
  fi
  PKG="$TMP/$PKG_NAME"
  say "下载：$PKG_NAME"
  download_release "$ASSET_URL" "$PKG" || die "下载失败，可改用 RACCOON_PKG 安装本地包"
fi

if [[ -n "$EXPECT_SHA" || -z "$VERSION" ]]; then
  need sha256sum
  ACTUAL_SHA="$(sha256sum < "$PKG")"
  ACTUAL_SHA="${ACTUAL_SHA%% *}"
fi
if [[ -n "$EXPECT_SHA" ]]; then
  [[ "$EXPECT_SHA" =~ ^[0-9A-Fa-f]{64}$ ]] || die "SHA-256 必须是 64 位十六进制字符"
  [[ "$ACTUAL_SHA" = "${EXPECT_SHA,,}" ]] || die "安装包 SHA-256 校验失败"
  ok "SHA-256 校验通过"
else
  warn "未提供 SHA-256 校验值"
fi
VERSION="${VERSION:-offline-${ACTUAL_SHA:0:12}}"
VERSION_DIR="$RELEASES/$VERSION"

# 在 releases 同一文件系统内解压，验证完才发布版本目录和软链。
mkdir -p -- "$RELEASES"
STAGE="$(mktemp -d "$RELEASES/.install.XXXXXX")"
CANDIDATE="$STAGE/package"
mkdir -- "$CANDIDATE"
case "$PKG_NAME" in
  *.tar.zst|*.tzst) need zstd; TAR_FLAG=--zstd ;;
  *.tar.gz|*.tgz) TAR_FLAG=-z ;;
  *) die "安装包须为 .tar.gz、.tgz、.tar.zst 或 .tzst" ;;
esac
tar "$TAR_FLAG" -xf "$PKG" -C "$CANDIDATE" --no-same-owner --no-same-permissions \
  || die "解压失败，请检查安装包是否完整"
[[ -f "$CANDIDATE/raccoon_server" && ! -L "$CANDIDATE/raccoon_server" ]] \
  || die "解压后找不到入口 raccoon_server"
chmod +x -- "$CANDIDATE/raccoon_server"
if [[ -f "$CANDIDATE/raccoon_server.bin" && ! -L "$CANDIDATE/raccoon_server.bin" ]]; then
  chmod +x -- "$CANDIDATE/raccoon_server.bin"
elif [[ ! -d "$CANDIDATE/user" ]]; then
  die "包里缺少 raccoon_server.bin，且无目录版所需的 user/"
fi

if [[ -e "$VERSION_DIR" || -L "$VERSION_DIR" ]]; then
  need diff
  if [[ ! -d "$VERSION_DIR" || -L "$VERSION_DIR" || ! -x "$VERSION_DIR/raccoon_server" ]] \
    || [[ -f "$CANDIDATE/raccoon_server.bin" && ! -x "$VERSION_DIR/raccoon_server.bin" ]] \
    || ! diff -qr --no-dereference -- "$VERSION_DIR" "$CANDIDATE" >/dev/null; then
    die "已存在同名版本，内容不同或入口不可执行：$VERSION_DIR。请使用新版本标签，或备份旧目录后重试"
  fi
  CANDIDATE="$VERSION_DIR"
  ok "安装包与现有版本一致，复用 $VERSION_DIR"
fi

if [[ "$SKIP_START" = 1 ]]; then
  warn "SKIP_START=1，跳过启动验证和部署形态自检"
else
  if [[ -n "${SMOKE_PORT:-}" ]]; then
    SMOKE="$SMOKE_PORT"
  else
    SMOKE="$(free_port)" || die "未找到空闲的验证端口，可用 SMOKE_PORT 手动指定"
  fi
  if port_busy "$SMOKE"; then
    die "启动验证端口 $SMOKE 已被占用"
  fi
  say "启动验证（127.0.0.1:$SMOKE，使用临时数据和缓存）"
  SMOKE_DATA="$TMP/data"
  SMOKE_CACHE="$TMP/cache"
  LOG="$TMP/smoke.log"
  mkdir -- "$SMOKE_DATA" "$SMOKE_CACHE"
  printf '{"update_auto_check":false}\n' > "$SMOKE_DATA/settings.json"
  set +m
  (
    cd -- "$TMP"
    export RACCOON_DATA="$SMOKE_DATA" XDG_CACHE_HOME="$SMOKE_CACHE"
    exec setsid "$CANDIDATE/raccoon_server" --host 127.0.0.1 --port "$SMOKE" 9<&-
  ) >"$LOG" 2>&1 &
  SMOKE_PID=$!
  HEALTHY=0
  for ((attempt = 0; attempt < 30; attempt++)); do
    sleep 1
    kill -0 "$SMOKE_PID" 2>/dev/null || break
    if HEALTH="$(curl --noproxy '*' -fsS -m 2 "http://127.0.0.1:$SMOKE/health" 2>/dev/null)" \
      && [[ "$HEALTH" =~ \"ok\"[[:space:]]*:[[:space:]]*true[[:space:]]*[,}] ]] \
      && [[ "$(curl --noproxy '*' -fsS -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$SMOKE/login" 2>/dev/null)" = 200 ]] \
      && kill -0 "$SMOKE_PID" 2>/dev/null; then
      HEALTHY=1
      break
    fi
  done
  stop_smoke
  if [[ "$HEALTHY" != 1 ]]; then
    sed '/新 Key/d' "$LOG" | tail -n 15 >&2
    die "启动验证失败，current 未切换"
  fi
  ok "启动验证通过（/health 正常，/login 返回 200）"
fi

mkdir -p -- "$DATA"
if [[ "$(realpath -- "$DATA")/" = "$(realpath -- "$RELEASES")/"* ]]; then
  die "data/ 位于 releases/ 内，请先将数据迁到版本目录之外"
fi
LINK_STAGE="$(mktemp -d "$RACCOON_DIR/.install-link.XXXXXX")"
ln -s -- "releases/$VERSION" "$LINK_STAGE/current"
if [[ "$CANDIDATE" != "$VERSION_DIR" ]]; then
  mv -T -- "$CANDIDATE" "$VERSION_DIR"
fi
mv -Tf -- "$LINK_STAGE/current" "$CURRENT"
ok "current -> releases/$VERSION"

if [[ "$SKIP_START" = 0 ]]; then
  if (cd -- "$RACCOON_DIR" && RACCOON_DATA="$SMOKE_DATA" XDG_CACHE_HOME="$SMOKE_CACHE" \
      "$CURRENT/raccoon_server" --deploy-check) >"$TMP/deploy-check.log" 2>&1; then
    ok "部署形态自检通过"
  else
    warn "部署形态自检未通过，旧版也可能不支持 --deploy-check："
    sed 's/^/    /' "$TMP/deploy-check.log" >&2
  fi
fi

if port_busy "$PORT"; then
  warn "正式服务端口 $PORT 已被占用。若是现有服务，请通过守护重启完成升级"
fi

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
if [[ -e "$CACHE_DIR" && ( ! -d "$CACHE_DIR" || ! -w "$CACHE_DIR" ) ]]; then
  warn "运行缓存目录不可写：$CACHE_DIR。启动时请设置一个可写的 XDG_CACHE_HOME"
fi

printf -v START_COMMAND '%q --host 0.0.0.0 --port %s' "$CURRENT/raccoon_server" "$PORT"
printf -v START_DIR '%q' "$RACCOON_DIR"
cat <<EOF

--------------------------------------------
安装完成

  版本：$VERSION
  安装根：$RACCOON_DIR
  数据目录：$DATA
  启动后访问：http://<服务器IP>:$PORT/
  首次登录默认密码： admin（登录后请修改）

启动命令（守护进程的工作目录设为安装根）：
  $START_COMMAND

终端前台启动：
  cd $START_DIR && $START_COMMAND

升级后请重启现有守护进程，新进程会从 current 加载已安装版本。

EOF
