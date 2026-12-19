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
#   PORT                首次默认 9799，升级默认沿用已托管的端口
#   REPO                GitHub 仓库，默认 J-Heibang/raccoon2api-releases
#   INSTALL_VERSION     GitHub Release tag，默认 latest
#   RACCOON_PKG         本地安装包路径，设置后跳过在线下载
#   RACCOON_PKG_SHA256  本地安装包的 SHA-256，可选
#   SKIP_START          设为 1 时只安装，不启动或重启正式服务
#   SMOKE_PORT          指定启动验证端口，默认自动选择

set -euo pipefail

RACCOON_DIR="${RACCOON_DIR:-$HOME/raccoon}"
REQUESTED_PORT="${PORT:-}"
PORT="${REQUESTED_PORT:-9799}"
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
print(asset.get("url") or "")
print(asset.get("size") or 0)
PY
  else
    jq -r '
      .tag_name as $tag
      | ("raccoon-ubuntu22.04-x86_64-" + $tag) as $prefix
      | (.assets | INDEX(.name)) as $assets
      | ([ ".tar.gz", ".tgz", ".tar.zst", ".tzst" ]
          | map($assets[$prefix + .]) | map(select(. != null)) | first // {}) as $asset
      | $tag, ($asset.name // ""), ($asset.browser_download_url // ""), ($asset.digest // ""),
        ($asset.url // ""), ($asset.size // 0)
    ' "$json"
  fi
}

# 仅复用与本次 GitHub 摘要完全相同的包，安装前仍会再次校验临时副本。
reuse_release() {
  local dir="$PWD" path sha
  if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)" || return 1
  fi
  for path in "$dir/$PKG_NAME" "$dir/$VERSION/$PKG_NAME" "$PWD/$PKG_NAME"; do
    [[ -f "$path" && -r "$path" ]] || continue
    sha="$(sha256sum < "$path")" || continue
    if [[ "${sha%% *}" == "${EXPECT_SHA,,}" ]]; then
      cp -- "$path" "$PKG" || return 1
      ok "复用与 GitHub 摘要一致的本地安装包：$path"
      return 0
    fi
  done
  return 1
}

download_release() {
  local direct="$1" api="$2" destination="$3" size="$4" attempt url received
  local progress=(--silent --show-error)
  if [[ -s "$destination" ]]; then
    say "继续下载上次中断的安装包（已下载 $(stat -c %s -- "$destination") 字节）"
  fi
  local options=()
  if [[ -t 2 ]]; then
    progress=(--progress-bar --show-error)
  fi
  for attempt in 1 2 3; do
    url="$direct"
    options=()
    # 只切换 GitHub 官方入口。第二次尝试直链并兼容 HTTP/1.1。
    if [[ "$attempt" != 2 && "$api" == https://api.github.com/* ]]; then
      url="$api"
      options=(-H 'Accept: application/octet-stream')
    elif [[ "$attempt" == 2 ]]; then
      options=(--http1.1)
    fi
    if curl --fail --location --proto '=https' "${options[@]}" "${progress[@]}" \
        --connect-timeout 10 --speed-limit 512 --speed-time 35 --max-time 1800 \
        --continue-at - --output "$destination" "$url"; then
      received="$(stat -c %s -- "$destination")"
      if (( received > 0 && (size == 0 || received == size) )); then
        return 0
      fi
      warn "下载大小异常（收到 $received 字节，预期 $size 字节）"
      rm -f -- "$destination"
    elif [[ $? == 33 ]]; then
      # 当前端点不支持续传，不能让余下的尝试反复发送同一条 Range。
      rm -f -- "$destination"
    fi
    if (( attempt < 3 )); then
      warn "下载中断，将切换 GitHub 下载方式重试（第 $((attempt + 1))/3 次）"
      sleep 2
    fi
  done
  return 1
}

panel_ready() {
  local port="$1" health actual
  local version_re='"version"[[:space:]]*:[[:space:]]*"([^"]+)"'
  health="$(curl --noproxy '*' -fsS -m 2 "http://127.0.0.1:$port/health" 2>/dev/null)" || return 1
  [[ "$health" =~ \"ok\"[[:space:]]*:[[:space:]]*true[[:space:]]*[,}] ]] || return 1
  if [[ "$VERSION" == v* ]]; then
    [[ "$health" =~ $version_re ]] || return 1
    actual="${BASH_REMATCH[1]}"
    if [[ "v${actual#v}" != "$VERSION" ]]; then
      warn "运行版本与安装包不符：期望 $VERSION，实际 $actual"
      return 2
    fi
  fi
  [[ "$(curl --noproxy '*' -fsS -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/login" 2>/dev/null)" = 200 ]]
}

prepare_service() {
  local hash user_config system_unit user_unit service_user=
  local root_path exec_path target
  local admin=()
  need systemctl
  need sha256sum

  hash="$(printf '%s' "$RACCOON_DIR" | sha256sum)"
  SERVICE="raccoon2api-${hash:0:12}.service"
  user_config="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  system_unit="/etc/systemd/system/$SERVICE"
  user_unit="$user_config/$SERVICE"
  if (( EUID != 0 )) && command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    admin=(sudo -n)
  fi

  if [[ -e "$system_unit" || -L "$system_unit" ]] \
    || { [[ ! -e "$user_unit" && ! -L "$user_unit" ]] && (( EUID == 0 || ${#admin[@]} > 0 )); }; then
    if (( EUID != 0 && ${#admin[@]} == 0 )); then
      die "升级现有系统服务需要 sudo 权限。只更新文件可用 SKIP_START=1"
    fi
    systemctl show -p Version --value >/dev/null 2>&1 \
      || die "当前系统的 systemd 不可用。只安装文件可用 SKIP_START=1"
    SERVICE_FILE="$system_unit"
    SERVICE_CTL=("${admin[@]}" systemctl)
    SERVICE_ADMIN=("${admin[@]}")
    JOURNAL=("${admin[@]}" journalctl -u)
    SERVICE_MODE=system
    service_user="User=$(id -un)"
    target=multi-user.target
  else
    systemctl --user show-environment >/dev/null 2>&1 \
      || die "无法连接用户 systemd。请以有 sudo 权限的账户运行，或用 SKIP_START=1 只安装"
    need loginctl
    SERVICE_FILE="$user_unit"
    SERVICE_CTL=(systemctl --user)
    SERVICE_ADMIN=()
    JOURNAL=(journalctl --user-unit)
    SERVICE_MODE=user
    target=default.target
  fi

  if [[ -e "$SERVICE_FILE" || -L "$SERVICE_FILE" ]]; then
    [[ -f "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] \
      && grep -qxF '# Managed by Raccoon 2API install.sh' "$SERVICE_FILE" \
      || die "发现已有服务文件 $SERVICE_FILE，请用原有方式管理"
    cp -- "$SERVICE_FILE" "$TMP/previous.service"
    if [[ -z "$REQUESTED_PORT" ]]; then
      PORT="$(sed -n 's/^# Port=//p' "$TMP/previous.service")"
      valid_port "$PORT" || die "无法识别原服务端口，请用 PORT 指定端口"
      say "沿用原服务端口：$PORT"
    fi
    if "${SERVICE_CTL[@]}" is-active --quiet "$SERVICE"; then
      SERVICE_WAS_ACTIVE=1
    fi
  fi
  if [[ "$PORT" == "${SMOKE_PORT:-}" ]]; then
    die "SMOKE_PORT 必须与正式服务端口 PORT 不同"
  fi
  check_service_port

  [[ "$RACCOON_DIR" != *$'\n'* && "$RACCOON_DIR" != *$'\r'* && "$RACCOON_DIR" != *$'\t'* ]] \
    || die "自动启动要求安装路径不含换行、回车或制表符"
  root_path="${RACCOON_DIR//%/%%}"
  exec_path="${root_path//\\/\\\\}"
  exec_path="${exec_path//\"/\\\"}"
  cat >"$TMP/panel.service" <<EOF
# Managed by Raccoon 2API install.sh
# Port=$PORT
[Unit]
Description=Raccoon 2API panel
After=network.target

[Service]
Type=simple
$service_user
WorkingDirectory=$root_path
Environment="XDG_CACHE_HOME=$exec_path/.cache"
ExecStart=:"$exec_path/current/raccoon_server" --host 0.0.0.0 --port $PORT
Restart=always
RestartSec=3
TimeoutStopSec=15
UMask=0077

[Install]
WantedBy=$target
EOF
}

check_service_port() {
  if port_busy "$PORT"; then
    if [[ "$SERVICE_WAS_ACTIVE" != 1 ]] || ! grep -qxF "# Port=$PORT" "$TMP/previous.service"; then
      die "端口 $PORT 已被占用。可改用 PORT 指定空闲端口，或用 SKIP_START=1 继续使用已有守护"
    fi
  fi
}

start_panel() {
  local attempt
  if [[ "$SERVICE_MODE" = user ]]; then
    mkdir -p -- "$(dirname -- "$SERVICE_FILE")" || return 1
  fi
  "${SERVICE_ADMIN[@]}" install -m 644 -- "$TMP/panel.service" "$SERVICE_FILE" || return 1
  SERVICE_CHANGED=1
  "${SERVICE_CTL[@]}" daemon-reload \
    && "${SERVICE_CTL[@]}" restart "$SERVICE" || return 1
  for ((attempt = 0; attempt < 30; attempt++)); do
    if "${SERVICE_CTL[@]}" is-active --quiet "$SERVICE" && panel_ready "$PORT"; then
      "${SERVICE_CTL[@]}" enable "$SERVICE" || return 1
      if [[ "$SERVICE_MODE" = user ]] \
        && [[ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != yes ]]; then
        loginctl --no-ask-password enable-linger "$(id -un)" || return 1
      fi
      return 0
    elif [[ $? == 2 ]]; then
      return 1
    fi
    sleep 1
  done
  return 1
}

rollback_install() {
  local link
  if [[ "$SERVICE_CHANGED" = 1 ]]; then
    "${SERVICE_CTL[@]}" stop "$SERVICE" 2>/dev/null || true
  fi
  link="$(readlink -- "$CURRENT" || true)"
  if [[ "$link" = "$NEXT_LINK" ]]; then
    if [[ -n "$PREVIOUS_LINK" ]]; then
      ln -s -- "$PREVIOUS_LINK" "$LINK_STAGE/previous" \
        && mv -Tf -- "$LINK_STAGE/previous" "$CURRENT" || return 1
    else
      rm -- "$CURRENT" || return 1
    fi
  elif [[ "$link" != "$PREVIOUS_LINK" || ( -e "$CURRENT" && ! -L "$CURRENT" ) ]]; then
    warn "current 已有其他改动，请检查当前指向"
    return 1
  fi
  if [[ "$SERVICE_CHANGED" != 1 ]]; then
    return 0
  fi
  if [[ -f "$TMP/previous.service" ]]; then
    "${SERVICE_ADMIN[@]}" install -m 644 -- "$TMP/previous.service" "$SERVICE_FILE" || return 1
  else
    "${SERVICE_CTL[@]}" disable "$SERVICE" 2>/dev/null || true
    "${SERVICE_ADMIN[@]}" rm -f -- "$SERVICE_FILE" || return 1
  fi
  "${SERVICE_CTL[@]}" daemon-reload || return 1
  if [[ "$SERVICE_WAS_ACTIVE" = 1 ]]; then
    "${SERVICE_CTL[@]}" reset-failed "$SERVICE" 2>/dev/null || true
    "${SERVICE_CTL[@]}" start "$SERVICE" || return 1
  fi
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
  if [[ -n "$PARTIAL" && -s "$PKG" && ! -L "$PKG" ]] \
    && (( $(stat -c %s -- "$PKG") < ASSET_SIZE )); then
    if mv -Tf -- "$PKG" "$PARTIAL"; then
      warn "已保留未完成的下载，重新执行安装命令可续传"
    fi
  fi
  if [[ "$ROLLBACK" = 1 ]]; then
    warn "正在恢复安装前的软链和服务配置"
    rollback_install || warn "自动恢复失败，请检查 $CURRENT 和 $SERVICE"
  fi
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
GLIBC="$(getconf GNU_LIBC_VERSION 2>/dev/null)" || die "需要 glibc 2.35 或更新版本"
if [[ "$GLIBC" =~ ^glibc[[:space:]]+([0-9]+)\.([0-9]+)$ ]]; then
  (( BASH_REMATCH[1] > 2 || (BASH_REMATCH[1] == 2 && BASH_REMATCH[2] >= 35) )) \
    || die "当前为 $GLIBC，安装包需要 glibc 2.35 或更新版本"
else
  die "无法确认 glibc 版本：$GLIBC"
fi
valid_port "$PORT" || die "PORT 必须是 1 到 65535 之间的十进制端口号"
[[ "$SKIP_START" = 0 || "$SKIP_START" = 1 ]] || die "SKIP_START 只接受 0 或 1"
if [[ "$SKIP_START" = 0 ]]; then
  need curl
  need setsid
  if [[ -n "${SMOKE_PORT:-}" ]]; then
    valid_port "$SMOKE_PORT" || die "SMOKE_PORT 必须是 1 到 65535 之间的十进制端口号"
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
PARTIAL=
ROLLBACK=0
SERVICE_CHANGED=0
SERVICE_WAS_ACTIVE=0
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ "$SKIP_START" = 0 ]]; then
  prepare_service
fi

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
  curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 10 --max-time 30 -H 'Accept: application/vnd.github+json' \
       "$RELEASE_URL" -o "$JSON" || die "无法获取 Release 信息，请检查网络、仓库及版本标签"
  RELEASE="$(parse_release "$JSON")" || die "无法解析 Release 信息"
  mapfile -t METADATA <<< "$RELEASE"
  VERSION="${METADATA[0]:-}"
  PKG_NAME="${METADATA[1]:-}"
  ASSET_URL="${METADATA[2]:-}"
  DIGEST="${METADATA[3]:-}"
  ASSET_API="${METADATA[4]:-}"
  ASSET_SIZE="${METADATA[5]:-0}"
  [[ "$ASSET_SIZE" =~ ^(0|[1-9][0-9]*)$ ]] || die "Release 安装包大小无效"
  [[ "$INSTALL_VERSION" = latest || "$VERSION" = "$INSTALL_VERSION" ]] || die "返回的 Release 标签与指定版本不符"
  [[ "$VERSION" =~ ^$VERSION_PATTERN$ ]] || die "Release 版本标签格式无效"
  [[ -n "$PKG_NAME" && "$ASSET_URL" = https://* ]] \
    || die "Release $VERSION 缺少 Ubuntu 22.04 x86_64 安装包"
  if [[ -n "$DIGEST" ]]; then
    [[ "$DIGEST" = sha256:* ]] || die "Release 安装包的校验格式无效"
    EXPECT_SHA="${DIGEST#sha256:}"
    [[ "$EXPECT_SHA" =~ ^[0-9A-Fa-f]{64}$ ]] || die "Release 安装包的 SHA-256 无效"
    need sha256sum
  fi
  PKG="$TMP/$PKG_NAME"
  if [[ -n "$EXPECT_SHA" && "$ASSET_SIZE" != 0 ]]; then
    PARTIAL="$RACCOON_DIR/.install-${EXPECT_SHA,,}.part"
    for stale in "$RACCOON_DIR"/.install-*.part; do
      [[ "${stale##*/}" =~ ^\.install-[a-f0-9]{64}\.part$ && -f "$stale" && ! -L "$stale" ]] || continue
      if [[ "$stale" = "$PARTIAL" ]]; then
        mv -T -- "$stale" "$PKG"
      else
        rm -- "$stale"
      fi
    done
  fi
  if [[ -z "$EXPECT_SHA" ]] || ! reuse_release; then
    say "下载：$PKG_NAME"
    download_release "$ASSET_URL" "$ASSET_API" "$PKG" "$ASSET_SIZE" || die "下载失败，可改用 RACCOON_PKG 安装本地包"
  fi
  PARTIAL=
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
  warn "SKIP_START=1，跳过启动验证、部署形态自检和正式启动"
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
    if panel_ready "$SMOKE" && kill -0 "$SMOKE_PID" 2>/dev/null; then
      HEALTHY=1
      break
    elif [[ $? == 2 ]]; then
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
NEXT_LINK="releases/$VERSION"
PREVIOUS_LINK="$(readlink -- "$CURRENT" || true)"
ln -s -- "$NEXT_LINK" "$LINK_STAGE/current"
if [[ "$CANDIDATE" != "$VERSION_DIR" ]]; then
  mv -T -- "$CANDIDATE" "$VERSION_DIR"
fi
if [[ "$SKIP_START" = 0 ]]; then
  check_service_port
  ROLLBACK=1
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
  say "启动正式面板（0.0.0.0:$PORT）"
  if ! start_panel; then
    printf -v LOG_COMMAND '%q ' "${JOURNAL[@]}" "$SERVICE" -n 30
    warn "查看启动日志：$LOG_COMMAND"
    die "正式面板启动或服务配置失败"
  fi
  ROLLBACK=0
  ok "正式面板已启动，访问 http://<服务器IP>:$PORT/"
  printf -v LOG_COMMAND '%q ' "${JOURNAL[@]}" "$SERVICE" -n 30
  say "服务：$SERVICE"
  say "查看日志：$LOG_COMMAND"
  say "首次登录默认密码：admin（登录后请修改）"
fi

if [[ "$SKIP_START" = 1 ]]; then
  printf '  手动启动：%q --host 0.0.0.0 --port %s\n' "$CURRENT/raccoon_server" "$PORT"
fi
cat <<EOF

--------------------------------------------
安装完成

  版本：$VERSION
  安装根：$RACCOON_DIR
  数据目录：$DATA

EOF
