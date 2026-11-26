# 小浣熊 2API · 发布版

小浣熊 2API 的**预编译发布包**（Nuitka standalone）。下载解压即可运行，**无需安装 Python、无需编译**。

> 本仓库只放编译产物，源码不公开。

---

## 一、运行环境

| 项 | 要求 |
|---|---|
| 系统 | **Ubuntu 22.04 / 24.04**（x86_64）；Debian 12+ 亦可 |
| 架构 | x86_64（arm64 需单独构建） |
| 内存 | ≥ 1 GB（推荐 2 GB） |
| 磁盘 | ≥ 500 MB（含数据目录） |
| 依赖 | 已在包内自带（Python 运行时、OpenSSL、zlib 等），**无需 apt 安装任何东西** |
| 端口 | 默认 **9799**（可在启动参数里改） |
| 权限 | **普通用户即可**，不需要 root、不需要 sudo |
| 不支持 | Windows / macOS / Alpine（musl） |

> 因为链接的是构建机的 glibc（2.35），**Ubuntu 20.04（glibc 2.31）无法运行**；如必须支持，请在 20.04 容器内重新构建。

---

## 二、一键安装

```bash
curl -fsSL https://raw.githubusercontent.com/J-Heibang/raccoon2api-releases/main/install.sh | bash
```

自定义安装目录 / 端口 / 版本：

```bash
RACCOON_DIR="$HOME/raccoon" PORT=9799 INSTALL_VERSION=v0.18.1 \
  bash install.sh
```

脚本做的事：

1. 检查系统与架构；
2. 从本仓库最新 Release 下载 `*.tar.gz`；
3. 校验 sha256（Release 提供时）；
4. 解压到 `~/raccoon/releases/v<版本>/`；
5. 把 `~/raccoon/current` 软链指向该版本；
6. 建好 `~/raccoon/data`（**升级不会动它**）；
7. 冒烟启动一次，`/health` 返回 200 即安装成功。

`install.sh` 也可离线使用（把包下载到本地后）：

```bash
RACCOON_PKG=./raccoon-ubuntu22.04-x86_64-v0.18.1.tar.gz bash install.sh
```

---

## 三、手动安装

```bash
VERSION=v0.18.1
PKG=raccoon-ubuntu22.04-x86_64-v0.18.1.tar.gz
BASE=https://github.com/J-Heibang/raccoon2api-releases/releases/download/$VERSION

mkdir -p ~/raccoon/releases/$VERSION
curl -fL "$BASE/$PKG" -o /tmp/$PKG
tar -xzf /tmp/$PKG -C ~/raccoon/releases/$VERSION
ln -sfn ~/raccoon/releases/$VERSION ~/raccoon/current
mkdir -p ~/raccoon/data

cd ~/raccoon
./current/raccoon_server --host 0.0.0.0 --port 9799
```

首次启动后访问 `http://<服务器IP>:9799`，会跳到 `/login`，默认面板密码 **`admin`**（登录后请在「设置」里改掉）。

---

## 四、目录结构

```
~/raccoon/
├─ current -> releases/v0.18.1/     # 当前版本（软链，升级只换它）
├─ releases/
│   ├─ v0.18.1/                     # 解压后的产物
│   └─ v0.18.0/                     # 旧版本（可留作回滚）
├─ data/                            # 数据：账号、Key、日志、会话、设置
└─ update/                          # （可选）更新缓存
```

`releases/v0.18.1/` 内容：

```
raccoon_server          # 启动包装脚本（150 字节）
raccoon_server.bin      # 真正的可执行程序（约 13 MB）
user/                   # 面板前端静态资源
*.so / lib*.so.*        # 自带运行时依赖
```

---

## 五、常用启动方式

### 前台运行（调试）

```bash
cd ~/raccoon && ./current/raccoon_server --host 0.0.0.0 --port 9799
```

### 后台运行

```bash
cd ~/raccoon
nohup ./current/raccoon_server --host 0.0.0.0 --port 9799 > data/server.log 2>&1 &
echo $! > data/server.pid
```

停止：

```bash
kill "$(cat ~/raccoon/data/server.pid)"
```

### systemd 用户服务（推荐）

```bash
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/raccoon2api.service <<'EOF'
[Unit]
Description=Raccoon 2API Gateway
After=network-online.target

[Service]
Type=simple
WorkingDirectory=%h/raccoon
ExecStart=%h/raccoon/current/raccoon_server --host 0.0.0.0 --port 9799
Environment=RACCOON_DATA=%h/raccoon/data
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now raccoon2api
loginctl enable-linger "$USER"      # 退出登录后继续运行
```

查看日志：`journalctl --user -u raccoon2api -f`

### 环境变量

| 变量 | 作用 | 默认 |
|---|---|---|
| `RACCOON_DATA` | 数据目录 | `./data` |
| `RACCOON_HOST` | 监听地址 | `0.0.0.0` |
| `RACCOON_PORT` | 监听端口 | `9799` |

---

## 六、升级与回滚

**方式一：面板自动更新**（推荐）

左侧边栏 →「检查更新」→「下载新版」→「安装并重启」。失败会自动回滚到上一版。

**方式二：命令行**

```bash
# 升级
bash install.sh

# 回滚
ln -sfn ~/raccoon/releases/v0.18.0 ~/raccoon/current
systemctl --user restart raccoon2api
```

更新机制细节见 [`07-更新机制.md`](./07-更新机制.md)。

---

## 七、常见问题

| 现象 | 原因 / 处理 |
|---|---|
| `GLIBC_2.xx not found` | 系统太旧（如 Ubuntu 20.04），需换 22.04+ 或使用为其构建的包 |
| 端口被占用 | 换端口：`--port 10086`，或先停掉旧进程 |
| 页面打不开 | 检查防火墙 / 安全组是否放行 9799 |
| 忘记面板密码 | 停服务后编辑 `data/settings.json` 里的 `panel_password`，或删除该字段恢复默认 `admin` |
| 提示 “No such file: user/index.html” | 解压不完整，重新解压到 `releases/v<版本>/` |

---

## 八、发布约定（维护者）

| 规则 | 说明 |
|---|---|
| 目录名 | `小浣熊发布版/v<主>.<次>.<修订>/`，与程序 `__version__` 一致 |
| 版本目录内容 | 安装包 + `manifest.json`（可选）+ `sha256.txt` + `RELEASE_NOTES.md` |
| GitHub Release | tag = `v<版本>`，附件 = 安装包（客户端按 `releases/latest` 自动识别，**无需 manifest**） |
| 历史版本 | 只增不改，出问题发新版本 |
| 禁止 | 不放源码、不放 `data/`、不放密钥 |
