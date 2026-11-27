#!/usr/bin/env bash
# 小浣熊 2API 一键安装 / 升级脚本
#
# 用法：
#   curl -fsSL https://raw.githubusercontent.com/J-Heibang/raccoon2api-releases/main/install.sh | bash
#   RACCOON_DIR=$HOME/raccoon PORT=9799 bash install.sh
#   RACCOON_PKG=./raccoon-ubuntu22.04-x86_64-v0.18.5.tar.gz bash install.sh   # 离线安装
#
# 环境变量：
#   RACCOON_DIR      安装根目录        默认 $HOME/raccoon（会自动转成绝对路径）
#   PORT             面板端口          默认 9799（只用于提示，安装不占这个端口）
#   REPO             GitHub 仓库       默认 J-Heibang/raccoon2api-releases
#   INSTALL_VERSION  指定版本(tag)     默认 latest
#   RACCOON_PKG      本地安装包路径    设置后不联网下载
#   RACCOON_PKG_SHA256  本地包的 sha256（可选，填了就校验）
#   SKIP_START       设为 1 只安装不启动验证
#   SMOKE_PORT       冒烟验证用的端口  默认随机空闲端口
#
# 装完的目录结构（升级只换 current 软链，data/ 不参与）：
#   $RACCOON_DIR/current -> releases/v<版本>/
#   $RACCOON_DIR/releases/v<版本>/{raccoon_server, raccoon_server.bin}
#   $RACCOON_DIR/data/

set -euo pipefail

RACCOON_DIR="${RACCOON_DIR:-$HOME/raccoon}"
PORT="${PORT:-9799}"
REPO="${REPO:-J-Heibang/raccoon2api-releases}"
INSTALL_VERSION="${INSTALL_VERSION:-latest}"
SKIP_START="${SKIP_START:-0}"

say()  { printf '  %s\n' "$*"; }
ok()   { printf '  [OK] %s\n' "$*"; }
warn() { printf '  [!!] %s\n' "$*"; }
die()  { printf '\n  错误：%s\n\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "缺少命令：$1"; }

echo
echo "小浣熊 2API 安装脚本"
echo "--------------------------------------------"

# ---------- 1. 环境检查 ----------
[ "$(uname -s)" = "Linux" ] || die "仅支持 Linux（当前：$(uname -s)）"
case "$(uname -m)" in
  x86_64|amd64) ARCH="x86_64" ;;
  *) die "暂不支持该架构：$(uname -m)（当前仅 x86_64）" ;;
esac

need tar
need curl

if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  say "系统：${PRETTY_NAME:-unknown}"
fi
say "架构：$ARCH"

# 安装根统一转绝对路径：脚本后面会 cd 进去，相对路径会算错
mkdir -p "$RACCOON_DIR"
RACCOON_DIR="$(cd "$RACCOON_DIR" && pwd -P)"
say "安装根：$RACCOON_DIR"

# 单文件形态首次启动要解压到 ~/.cache（或 XDG_CACHE_HOME），不可写会直接起不来
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
if mkdir -p "$CACHE_DIR" 2>/dev/null && [ -w "$CACHE_DIR" ]; then
  ok "缓存目录可写：$CACHE_DIR（单文件首次启动在这里自解压）"
else
  warn "缓存目录不可写：$CACHE_DIR —— 单文件版会起不来"
  warn "解决：export XDG_CACHE_HOME=$RACCOON_DIR/.cache 后重跑，或在守护里加这个环境变量"
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/raccoon-install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# 从 GitHub Release JSON 里取 tag / tar.gz 地址 / sha256
# 取一个空闲端口（启动验证用，绝不占用用户的目标端口）
free_port() {
  if [ -n "${SMOKE_PORT:-}" ]; then
    printf '%s' "$SMOKE_PORT"
    return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY' 2>/dev/null && return 0
import socket
sock = socket.socket()
sock.bind(("127.0.0.1", 0))
print(sock.getsockname()[1])
sock.close()
PY
  fi
  local candidate
  for candidate in $(seq 31800 31999); do
    if ! (exec 3<>"/dev/tcp/127.0.0.1/$candidate") 2>/dev/null; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  printf '%s' "31999"
}

port_busy() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$port\$"
  elif command -v netstat >/dev/null 2>&1; then
    netstat -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$port\$"
  else
    (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null
  fi
}

parse_release() {
  local json="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
tag = (data.get("tag_name") or "").strip()
asset = next((a for a in data.get("assets") or []
              if str(a.get("name", "")).lower().endswith((".tar.gz", ".tar.zst", ".tgz"))), None)
print(tag)
print(asset.get("browser_download_url") if asset else "")
digest = (asset or {}).get("digest") or ""
print(digest.split(":", 1)[-1] if digest else "")
PY
  else
    # 无 python3 时的最小解析：按 asset 对象逐个匹配
    sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$json" | head -1
    tr -d '\n' < "$json" \
      | grep -o '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*"' \
      | sed -n 's/.*"\(https[^"]*\.\(tar\.gz\|tar\.zst\|tgz\)\)"/\1/p' | head -1
    tr -d '\n' < "$json" \
      | grep -o '"digest"[[:space:]]*:[[:space:]]*"sha256:[0-9a-f]*"' \
      | sed -n 's/.*sha256:\([0-9a-f]*\)"/\1/p' | head -1
  fi
}

# ---------- 2. 准备安装包 ----------
PKG=""
VERSION=""
EXPECT_SHA=""

if [ -n "${RACCOON_PKG:-}" ]; then
  [ -f "$RACCOON_PKG" ] || die "指定的安装包不存在：$RACCOON_PKG"
  PKG="$TMP/$(basename "$RACCOON_PKG")"
  cp -f "$RACCOON_PKG" "$PKG"
  VER_NUM="$(basename "$RACCOON_PKG" | grep -o 'v[0-9][0-9.]*[0-9]' | head -1)"
  VERSION="${VER_NUM:-offline-$(date +%Y%m%d%H%M)}"
  EXPECT_SHA="${RACCOON_PKG_SHA256:-}"
  say "本地安装包：$(basename "$RACCOON_PKG")"
else
  if [ "$INSTALL_VERSION" = "latest" ]; then
    RELEASE_URL="https://api.github.com/repos/$REPO/releases/latest"
  else
    RELEASE_URL="https://api.github.com/repos/$REPO/releases/tags/$INSTALL_VERSION"
  fi
  say "查询发布信息：$REPO（$INSTALL_VERSION）"
  JSON="$TMP/release.json"
  curl -fsSL --max-time 30 -H 'Accept: application/vnd.github+json' \
       "$RELEASE_URL" -o "$JSON" || die "获取发布信息失败（网络或仓库不可达）"

  { read -r VERSION; read -r ASSET_URL; read -r EXPECT_SHA; } < <(parse_release "$JSON")
  [ -n "${VERSION:-}" ] || die "无法解析版本号"
  [ -n "${ASSET_URL:-}" ] || die "该 Release 里没有 .tar.gz 安装包"

  PKG="$TMP/$(basename "$ASSET_URL")"
  say "版本：$VERSION"
  say "下载：$(basename "$ASSET_URL")"
  curl -fL --max-time 600 "$ASSET_URL" -o "$PKG" || die "下载失败"
fi

if [ -n "${EXPECT_SHA:-}" ]; then
  ACTUAL_SHA="$(sha256sum "$PKG" | awk '{print $1}')"
  [ "$ACTUAL_SHA" = "$EXPECT_SHA" ] \
    && ok "sha256 校验通过" \
    || die "sha256 校验失败（期望 $EXPECT_SHA，实际 $ACTUAL_SHA）"
else
  warn "未提供 sha256，跳过校验（Release 资产带 digest 时会自动校验）"
fi

VERSION_DIR="$RACCOON_DIR/releases/$VERSION"

# ---------- 3. 解压 ----------
mkdir -p "$RACCOON_DIR/releases" "$RACCOON_DIR/data"

if [ -d "$VERSION_DIR" ]; then
  warn "版本目录已存在，覆盖：$VERSION_DIR"
  rm -rf "$VERSION_DIR"
fi
mkdir -p "$VERSION_DIR"

case "$PKG" in
  *.tar.zst|*.tzst) need zstd; TAR_FLAGS="--zstd" ;;
  *)                TAR_FLAGS="-z" ;;
esac
tar -xf "$PKG" -C "$VERSION_DIR" $TAR_FLAGS || die "解压失败（包可能损坏）"
chmod +x "$VERSION_DIR/raccoon_server" "$VERSION_DIR/raccoon_server.bin" 2>/dev/null || true
[ -x "$VERSION_DIR/raccoon_server" ] || die "解压后找不到入口 raccoon_server（包不完整）"
# 单文件形态：入口是 148 字节包装脚本，真正程序是同目录的 raccoon_server.bin
if [ ! -f "$VERSION_DIR/raccoon_server.bin" ]; then
  warn "包里没有 raccoon_server.bin —— 若是旧的多文件形态，请确认 user/ 等依赖也解压出来了"
fi
ok "已解压到 $VERSION_DIR"

# ---------- 4. 切换软链（原子） ----------
ln -sfn "$VERSION_DIR" "$RACCOON_DIR/current.tmp"
mv -Tf "$RACCOON_DIR/current.tmp" "$RACCOON_DIR/current"
ok "current -> releases/$VERSION"

# ---------- 5. 启动验证 ----------
if [ "$SKIP_START" = "1" ]; then
  warn "按 SKIP_START=1 跳过启动验证"
else
  # 用临时空闲端口验证，避免与已在运行的服务/目标端口冲突
  SMOKE="$(free_port)"
  say "启动验证（127.0.0.1:$SMOKE，临时端口，不影响 $PORT）"
  cd "$RACCOON_DIR"
  LOG="$RACCOON_DIR/data/install-smoke.log"
  RACCOON_DATA="$RACCOON_DIR/data" "$RACCOON_DIR/current/raccoon_server" \
      --host 127.0.0.1 --port "$SMOKE" >"$LOG" 2>&1 &
  SMOKE_PID=$!
  HEALTH=""
  for _ in $(seq 1 20); do
    sleep 1
    kill -0 "$SMOKE_PID" 2>/dev/null || break
    HEALTH="$(curl -fsS -m 3 "http://127.0.0.1:$SMOKE/health" 2>/dev/null || true)"
    [ -n "$HEALTH" ] && break
  done
  kill "$SMOKE_PID" 2>/dev/null || true
  wait "$SMOKE_PID" 2>/dev/null || true

  if printf '%s' "$HEALTH" | grep -q '"ok":true'; then
    ok "启动验证通过（$(printf '%s' "$HEALTH" | cut -c1-90)…）"
  else
    warn "启动验证未通过（端口 $SMOKE）"
    tail -n 15 "$LOG" 2>/dev/null || true
    die "安装未完成：版本已就位；可手动启动排查：cd $RACCOON_DIR && ./current/raccoon_server --port $PORT"
  fi
fi

# 目标端口占用提示（只提示，不阻断安装）
if port_busy "$PORT"; then
  warn "端口 $PORT 已被占用，直接启动会失败；可先停掉占用进程或改用 --port 其它端口"
  if command -v ss >/dev/null 2>&1; then
    ss -ltnp 2>/dev/null | grep -E "[:.]$PORT\$" | head -3 || true
  fi
fi

# ---------- 6. 部署形态自检（v0.18.4+ 才有 --deploy-check，老版本忽略） ----------
echo
say "部署形态自检："
cd "$RACCOON_DIR"
RACCOON_DATA="$RACCOON_DIR/data" "$RACCOON_DIR/current/raccoon_server" --deploy-check 2>&1 \
  | sed 's/^/    /' || warn "该版本不支持 --deploy-check（跳过，不影响安装）"

# ---------- 7. 完成 ----------
cat <<EOF

--------------------------------------------
安装完成

  版本：$VERSION
  安装根：$RACCOON_DIR
  数据目录：$RACCOON_DIR/data
  面板：http://<服务器IP>:$PORT/   默认密码 admin（登录后请立即修改）

启动命令（守护里就填这一条，路径必须走 current）：
  $RACCOON_DIR/current/raccoon_server --host 0.0.0.0 --port $PORT

  systemd：把上面这条写进 ExecStart（Restart=always），daemon-reload 后重启
  宝塔：  软件商店 → 进程守护管理器 → 启动命令填上面这条，运行目录填 $RACCOON_DIR，进程数 1
  手工：  cd $RACCOON_DIR && setsid nohup $RACCOON_DIR/current/raccoon_server --host 0.0.0.0 --port $PORT > data/server.log 2>&1 &

升级：重跑本脚本即可（只换 current 软链，data/ 不动；旧版本留在 releases/ 可回滚）
  ln -sfn "$RACCOON_DIR/releases/旧版本" "$RACCOON_DIR/current"   # 回滚

EOF
