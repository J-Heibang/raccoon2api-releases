# 小浣熊 2API · 发布版

小浣熊 2API 的**预编译发布包**（Nuitka 单文件）。下载解压即可运行，**无需安装 Python、无需编译**。

> 本仓库只放编译产物，源码不公开。

---

## 一、运行环境

| 项 | 要求 |
|---|---|
| 系统 | **Ubuntu 22.04 / 24.04**（x86_64）；Debian 12+ 亦可 |
| 架构 | x86_64（arm64 需单独构建） |
| 内存 | ≥ 1 GB（推荐 2 GB） |
| 磁盘 | ≥ 500 MB（含数据目录） |
| 依赖 | 已自带（Python 运行时、OpenSSL、zlib 等），**无需 apt 安装任何东西** |
| 端口 | 默认 **9799** |
| 权限 | **普通用户即可**，不需要 root、不需要 sudo |
| 不支持 | Ubuntu 20.04（glibc 2.31）、Alpine（musl）、arm64、Windows / macOS |

> 首次启动会把内置资源自解压到 `~/.cache/raccoon2api`（只解一次，之后复用；约 1–2 秒）。

---

## 二、快速开始（3 分钟教程）

```bash
# ① 建目录并解压（版本号按你下载的改）
mkdir -p ~/raccoon/releases/v0.18.2
curl -fL -o /tmp/rc.tar.gz \
  https://github.com/J-Heibang/raccoon2api-releases/releases/download/v0.18.2/raccoon-ubuntu22.04-x86_64-v0.18.2.tar.gz
tar -xzf /tmp/rc.tar.gz -C ~/raccoon/releases/v0.18.2

# ② 建软链 + 数据目录
ln -sfn ~/raccoon/releases/v0.18.2 ~/raccoon/current
mkdir -p ~/raccoon/data

# ③ 启动（默认监听 0.0.0.0:9799，不需要 --host）
cd ~/raccoon && ./current/raccoon_server

# ④ 另开一个终端验证
curl -s http://127.0.0.1:9799/health
```

看到类似输出即成功：

```
raccoon2api 0.18.2
  面板   http://0.0.0.0:9799/
  API    http://0.0.0.0:9799/v1
         （对外访问请用 http://<服务器IP>:9799/，需放行安全组/防火墙）
  数据   /home/ubuntu/raccoon/data
  上游   未接入（未添加账号）
  部署   标准（current -> v0.18.2）
  更新   可用：面板「检查更新」可自动升级
```

浏览器打开 `http://<服务器IP>:9799/` → 自动跳 `/login` → 默认面板密码 **`admin`**（登录后立刻在「设置」里改掉）。

> 访问不了先看两处：`ss -ltn | grep 9799` 是否是 `0.0.0.0:9799`；云安全组/防火墙是否放行 9799。

---

## 三、一键安装（推荐）

```bash
curl -fsSL https://raw.githubusercontent.com/J-Heibang/raccoon2api-releases/main/install.sh | bash
```

自定义目录 / 端口 / 版本：

```bash
RACCOON_DIR="$HOME/raccoon" PORT=9799 INSTALL_VERSION=v0.18.2 bash install.sh
```

离线安装（包已在本地）：

```bash
RACCOON_PKG=./raccoon-ubuntu22.04-x86_64-v0.18.2.tar.gz bash install.sh
```

脚本做的事：检查系统与架构 → 从最新 Release 下载 → sha256 校验 → 解压到 `releases/v<版本>/` → 切 `current` 软链 → 建 `data/` → **用随机空闲端口冒烟启动验证**（不占用你的业务端口）。

---

## 四、启动与参数

### 4.1 默认参数

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--host` | **`0.0.0.0`** | 监听地址。默认对外可访问；只给本机用可写 `127.0.0.1` |
| `--port` | **`9799`** | 监听端口 |
| `--data` | `./data`（相对当前目录） | 数据目录：账号、Key、日志、会话、设置都在这里 |
| `--quiet` | 关 | 关闭逐请求访问日志（只保留启动横幅） |
| `--version` | — | 只打印版本号后退出，不启动服务 |

环境变量：

| 变量 | 作用 | 示例 |
|---|---|---|
| `RACCOON_DATA` | 数据目录（等价 `--data`，优先级：`--data` > 环境变量 > `./data`） | `RACCOON_DATA=/data/rc` |
| `RACCOON_QUIET` | `1` = 关闭访问日志（等价 `--quiet`） | `RACCOON_QUIET=1` |

> 注意：`host` / `port` **没有**环境变量，用命令行参数或面板「设置」改。

### 4.2 常见启动方式

```bash
# 全部默认（0.0.0.0:9799，数据在 ./data）
cd ~/raccoon && ./current/raccoon_server

# 换端口
./current/raccoon_server --port 9800

# 只允许本机访问（配 Nginx 反代时常用）
./current/raccoon_server --host 127.0.0.1 --port 9799

# 数据放在别处（推荐：数据与版本分离，升级不丢）
./current/raccoon_server --data /www/data/raccoon
# 或
RACCOON_DATA=/www/data/raccoon ./current/raccoon_server

# 安静模式（生产 + journald 收集日志时用）
./current/raccoon_server --quiet

# 只看版本
./current/raccoon_server --version      # → raccoon2api 0.18.2
```

### 4.3 后台常驻

**方式 A：nohup（临时）**

```bash
cd ~/raccoon
setsid nohup ./current/raccoon_server --port 9799 > data/server.log 2>&1 &
echo $! > data/server.pid

# 停
kill "$(cat data/server.pid)"
# 看日志
tail -f data/server.log
```

**方式 B：systemd（推荐，开机自启 + 崩溃自愈）**

```bash
sudo tee /etc/systemd/system/raccoon2api.service >/dev/null <<'UNIT'
[Unit]
Description=Raccoon 2API Gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/home/ubuntu/raccoon
ExecStart=/home/ubuntu/raccoon/current/raccoon_server --port 9799
Environment=RACCOON_DATA=/home/ubuntu/raccoon/data
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable --now raccoon2api
sudo systemctl status raccoon2api --no-pager
```

> **路径必须写 `current/raccoon_server`**（不要写死 `releases/v0.18.2/…`），否则面板更新切软链不生效。

常用：`systemctl restart raccoon2api`、`journalctl -u raccoon2api -f`。

**方式 C：宝塔「进程守护管理器」**

| 字段 | 填 |
|---|---|
| 运行目录 | `/www/wwwroot/raccoon` |
| 启动用户 | 该目录属主（如 `www` 或 `root`） |
| 启动命令 | `/www/wwwroot/raccoon/current/raccoon_server --port 9799` |
| 进程数 | `1` |

环境变量里加 `RACCOON_DATA=/www/wwwroot/raccoon/data`（或用默认 `./data`）。

> **systemd 和宝塔守护二选一**，两个同时开会抢 9799 端口。

### 4.4 目录结构

```
~/raccoon/
├─ current -> releases/v0.18.2/     # 当前版本（软链，升级只换它）
├─ releases/
│   ├─ v0.18.1/
│   └─ v0.18.2/
├─ data/                            # 账号、Key、日志、会话、设置
└─ update/                          # 面板更新的下载缓存（运行时生成）
```

包内结构（`releases/v0.18.2/`）：

```
raccoon_server        148 字节   启动入口（包装脚本）
raccoon_server.bin    约 8 MB    真正的程序（前端已内嵌）
```

---

## 五、升级与回滚

**方式一：面板自动更新（推荐）**

左侧边栏「检查更新」→「下载新版」→「安装并重启」；新版本起不来会自动回滚到上一版。

**方式二：命令行**

```bash
bash install.sh                        # 装最新版
# 或指定版本
INSTALL_VERSION=v0.18.3 bash install.sh
```

**方式三：手动替换（目录替换）**

```bash
mkdir -p ~/raccoon/releases/v0.18.3
tar -xzf raccoon-...-v0.18.3.tar.gz -C ~/raccoon/releases/v0.18.3
ln -sfn ~/raccoon/releases/v0.18.3 ~/raccoon/current
sudo systemctl restart raccoon2api      # 或宝塔里点重启
```

**回滚**

```bash
ln -sfn ~/raccoon/releases/v0.18.2 ~/raccoon/current
sudo systemctl restart raccoon2api
```

更新机制细节见 [`07-更新机制.md`](./07-更新机制.md)。

---

## 六、部署形态自检（防呆）

程序启动时会自检部署形态，并在面板顶部给提示；**提示只在有问题时出现，可收起，不影响面板其他操作**。

| 形态 | 含义 | 自动更新 |
|---|---|---|
| `standard` | 走 `current` 软链启动、目录可写 | ✅ 可用 |
| `flat` | 解压到哪就在哪跑，没有 `releases/current` | ⚠️ 不可用，给修复命令 |
| `no-symlink` | 有 `releases/`，但启动路径没走 `current` | ⚠️ 不可用（更新了版本不变） |
| `readonly` | 安装目录不可写 | ⚠️ 不可用（切软链会失败） |
| `data-in-release` | `data/` 在 `releases/` 里面 | ⛔ 阻止更新（换版本会丢数据） |
| `dev` | 源码运行（`python raccoon_server.py`） | — 不提示；发布包部署才走自动更新 |

### 提示是通用的（不猜你的部署方式）

面板顶部会把**三种常见启动方式全都列出来**，你按自己实际的部署选一条照做即可：

| 方式 | 提示里给出的操作 |
|---|---|
| **systemd 服务** | `sed` 改 `ExecStart` → `systemctl daemon-reload` → `systemctl restart` → `is-active` + `curl /health` 检查 |
| **宝塔进程守护 / Supervisor** | 「软件商店 → 进程守护管理器 → 编辑本进程 → 改启动命令」+ 完整启动命令 + `ps` 确认命令 |
| **命令行（无守护）** | `pkill -f raccoon_server; setsid nohup …` 常驻命令 |

所有命令都带**复制按钮**，路径按你的实际部署自动生成；形态有问题时会先给修复命令，再给上面三种重启方式。

**两种修法**：

1. 面板顶部提示条 →「一键修正」：自动建 `releases/v<当前版本>/`、把正在运行的程序搬进去、切 `current` 软链（**不动数据、不重启**），完成后把给出的启动命令复制到守护配置里重启一次；
2. 手动照提示里的命令执行（可直接复制）。

> 硬前提：**守护进程的启动命令必须指向 `current/raccoon_server`**，写死 `releases/v0.18.2/raccoon_server` 会让切软链失效。

---

## 七、常见问题

| 现象 | 原因 / 处理 |
|---|---|
| `GLIBC_2.xx not found` | 系统太旧（如 Ubuntu 20.04），需换 22.04+ |
| `OSError: [Errno 98] Address already in use` | 端口被占：`ss -ltnp \| grep 9799`，停掉旧进程或 `--port` 换端口 |
| 外网访问不了 | ① 启动横幅是否 `0.0.0.0`（不是则加 `--host 0.0.0.0`）；② 云安全组；③ 本机防火墙 |
| 关掉终端就停了 | 没用守护：见 4.3 的 nohup / systemd / 宝塔守护 |
| 忘记面板密码 | 停服务后编辑 `data/settings.json` 的 `panel_password_hash` 清空，或删掉该字段恢复默认 `admin` |
| 升级后版本没变 | 启动命令写死了 `releases/vX/…`；改成 `current/raccoon_server`（面板会提示） |
| 解压后提示找不到 `user/index.html` | 解压不完整，重新解压到 `releases/v<版本>/` |

---

## 八、维护者入口

| 文档 / 脚本 | 用途 |
|---|---|
| [`构建说明.md`](./构建说明.md) | 构建机要求、一条命令构建、脚本内部流程、五个已知坑 |
| [`build.sh`](./build.sh) | 一条命令产出 `v<版本>/`（包 + sha256 + manifest + notes） |
| [`发版检查清单.md`](./发版检查清单.md) | 发版前逐条打勾（代码 → 构建 → 自检 → 发布 → 验证 → 回滚） |
| [`07-更新机制.md`](./07-更新机制.md) | 客户端更新/回滚的真实行为 |

## 九、发布约定

| 规则 | 说明 |
|---|---|
| 目录名 | `小浣熊发布版/v<主>.<次>.<修订>/`，与程序 `__version__` 一致 |
| 版本目录内容 | 安装包 + `manifest.json`（可选）+ `sha256.txt` + `RELEASE_NOTES.md` |
| GitHub Release | tag = `v<版本>`，附件 = 安装包（客户端按 `releases/latest` 自动识别，**无需 manifest**） |
| 历史版本 | 只增不改，出问题发新版本 |
| 禁止 | 不放源码、不放 `data/`、不放密钥 |
