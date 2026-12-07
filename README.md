# 小浣熊 2API · 发布版

小浣熊 2API 的**预编译发布包**（Nuitka 单文件）。下载解压即可运行，**无需安装 Python、无需编译**。

> 本仓库只放编译产物，源码不公开。

---

## 一、运行环境

| 项 | 要求 |
|---|---|
| 系统 | **Ubuntu 22 / 24 / 26** （x86_64）；Debian 12+ 亦可 |
| 架构 | x86_64（arm64 需单独构建） |
| 内存 | ≥ 1 GB（推荐 2 GB） |
| 磁盘 | ≥ 500 MB（含数据目录） |
| 依赖 | 发布包内置 Python 运行时和其他依赖，运行程序无需安装 Python。在线安装脚本使用 `curl` 以及 `python3` 或 `jq` |
| 端口 | 默认 **9799** |
| 权限 | 解压和手动启动可用普通用户。一键启动需要 systemd，可使用有免密 sudo 权限的账号，或可常驻的用户级 systemd |
| 不支持 | Ubuntu 20.04（glibc 2.31）、Alpine（musl）、arm64、Windows / macOS |

> **单文件形态的一个前提**：首次启动会把内置资源自解压到 `~/.cache/raccoon2api`（只解一次，之后复用）。
> 所以**运行用户的家目录必须可写**；家目录只读（例如 systemd 里写了 `ProtectHome=read-only`）时，请加环境变量
> `XDG_CACHE_HOME=/你的安装根/.cache`，否则起不来。

---

## 二、安装与启动

### 一键安装（install.sh）

下面三种方式任选一种。默认安装到 `$HOME/raccoon`，工作目录里会保留下载的 `install.sh`，方便下次升级。

```bash
# 在线安装最新正式 Release
curl -fsSLo install.sh https://raw.githubusercontent.com/J-Heibang/raccoon2api-releases/main/install.sh && bash install.sh

# 离线安装：把 install.sh 和安装包上传到同一目录，再在该目录执行
RACCOON_PKG=./raccoon-ubuntu22.04-x86_64-v0.18.22.tar.gz bash install.sh

# 在线安装指定版本：先把 install.sh 下载到当前目录
RACCOON_DIR="$HOME/raccoon" PORT=9799 INSTALL_VERSION=v0.18.22 bash install.sh
```

脚本会检查运行环境，默认查询 GitHub 最新正式 Release。安装包先在本机临时端口通过启动验证，再切换 `current` 并通过 systemd 启动正式面板。看到「正式面板已启动」后，可访问 `http://<服务器IP>:9799/`。退出 SSH 或重启服务器后，systemd 会继续管理服务。首次登录时请修改默认密码 `admin`。

重跑安装脚本会更新并重启它管理的服务，保留现有 `data/`。如果已有其他守护进程占用目标端口，可用 `SKIP_START=1` 更新文件，再由原守护重启服务。下方第 1 至 4 步适用于手动安装。

| 变量 | 用途 |
|---|---|
| `RACCOON_DIR` | 安装根，默认 `$HOME/raccoon` |
| `PORT` | 正式面板监听 `0.0.0.0`，默认端口 `9799` |
| `REPO` | GitHub 发布仓库，默认 `J-Heibang/raccoon2api-releases` |
| `INSTALL_VERSION` | 在线安装的 Release 标签，默认 `latest` |
| `RACCOON_PKG` | 本地包路径。请保留原文件名以使用标签作为版本目录名 |
| `RACCOON_PKG_SHA256` | 本地包的可选 SHA-256，取 `sha256.txt` 第一列。在线包在 GitHub 提供摘要时会自动校验 |
| `SKIP_START=1` | 只安装，跳过启动验证和部署形态自检，也跳过正式服务的启动或重启 |
| `SMOKE_PORT` | 指定临时验证端口，默认自动选取，须与 `PORT` 不同 |

> 全程其实只有三件事：**把包放进版本目录 → 建 `current` 软链 → 在守护里填一条命令**。
> 版本号、安装根、数据目录都**不用你算**：程序会从启动路径自己认。

### 第 1 步 · 上传安装包

把 `raccoon-ubuntu22.04-x86_64-v0.18.22.tar.gz` 上传到服务器任意目录（例如 `/root/`）。

安装根（下面用 `/www/wwwroot/raccoon` 举例，换成你自己的）就是存放 `current/`、`releases/`、`data/` 的那一层。

### 第 2 步 · 解压到版本目录 + 建软链（只改一行路径）

```bash
cd "/www/wwwroot/raccoon"                                      # ← 只改这一行：换成你的安装根
PKG="/root/raccoon-ubuntu22.04-x86_64-v0.18.22.tar.gz"          # ← 安装包在你上传的位置

VER="$(printf '%s' "$PKG" | sed -n 's/.*-v\([0-9][0-9.]*\)\.tar\.gz$/\1/p')"
echo "准备安装 v$VER"

mkdir -p "releases/v$VER" data && \
tar -xzf "$PKG" -C "releases/v$VER" && \
ln -sfn "releases/v$VER" current && \
readlink -f current && ls -l "current/"
```

期望输出：

```
/www/wwwroot/raccoon/releases/v0.18.22
current/ 里两个文件：raccoon_server（148 字节）、raccoon_server.bin（约 8 MB）
```

- `current` 是**唯一的软链**，守护命令永远指向它；升级只是把它指到新版本目录；
- `data/` 与版本解耦，升级不动它；
- 已有 `current` 指向旧版本时，`ln -sfn` 会更新软链指向。

### 第 3 步 · 配守护（二选一，**不要两个都开**）

#### 3.1 宝塔「进程守护管理器」

软件商店 → 进程守护管理器 → 添加守护进程：

| 字段 | 填 | 说明 |
|---|---|---|
| 名称 | `raccoon2api` | 任意，建议与 systemd 单元名一致 |
| 运行目录 | `/www/wwwroot/raccoon` | **安装根**，不是 `releases/v0.18.22` 里面 |
| 启动用户 | 该目录属主（`www` 或 `root`） | 需要对安装根可写（切软链） |
| 进程数量 | `1` | 多开没意义，还会抢端口 |
| 启动优先级 | `999`（默认） | 不用改 |
| **启动命令** | `/www/wwwroot/raccoon/current/raccoon_server --host 0.0.0.0 --port 9799` | **唯一必须写对的一项** |
| 环境变量 | 不用填 | 数据自动落 `<安装根>/data`；家目录不可写时才加 `XDG_CACHE_HOME` |

**四条禁止**（都会导致「起来了又退」或「升级不生效」）：

| 写法 | 后果 |
|---|---|
| `nohup … &` / `setsid …` | 主进程立刻转后台退出，守护判「已停止」反复拉起 |
| `releases/v0.18.22/raccoon_server …` | 升级切了软链，跑的还是旧版本，面板提示 `no-symlink` 并拦住更新 |
| `./raccoon_server`（目录里只有 `current/` 时） | 文件不存在，直接退出；写绝对路径或 `./current/raccoon_server` |
| 同时留着 systemd 的 `raccoon2api` | 两个守护抢 9799，后起的报 `Errno 98` |

> 查询状态用 `supervisorctl status 'raccoon2api:*'`（宝塔的进程名带 `_00` 后缀，写裸名会报 `no such process`）。

#### 3.2 systemd

```bash
sudo tee /etc/systemd/system/raccoon2api.service >/dev/null <<'UNIT'
[Unit]
Description=Raccoon 2API Gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/www/wwwroot/raccoon
ExecStart=/www/wwwroot/raccoon/current/raccoon_server --host 0.0.0.0 --port 9799
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable --now raccoon2api
systemctl status raccoon2api --no-pager
```

- `ExecStart` 必须走 `current/raccoon_server`；
- **`Restart=always` 不能省**：面板「安装并重启」在 systemd 下是「进程自己退出，等 systemd 拉起」，写成 `on-failure` 会停住。

### 第 4 步 · 验收（四条命令）

```bash
ps -eo pid,cmd | grep [r]accoon_server     # 会看到两条：启动器 + 子进程（onefile 正常，不是重复启动）
curl -s http://127.0.0.1:9799/health       # {"ok":true,"version":"0.18.22",…}
ss -ltn | grep 9799                        # 0.0.0.0:9799

./current/raccoon_server --deploy-check    # 形态体检：0=标准布局，1=需要处理
```

`--deploy-check` 输出示例：

```
raccoon2api 0.18.22 · 部署形态体检
  形态       standard（自动更新可用）
  安装根     /www/wwwroot/raccoon
  当前版本   /www/wwwroot/raccoon/releases/v0.18.22
  运行程序   /www/wwwroot/raccoon/releases/v0.18.22/raccoon_server.bin
  数据目录   /www/wwwroot/raccoon/data
  守护方式   命令行（无守护）          ← 手动跑检查时没有守护父进程，属正常
  启动命令   /www/wwwroot/raccoon/current/raccoon_server --host 0.0.0.0 --port 9799
  结论       OK，面板自动更新可用
```

然后打开 `http://<服务器IP>:9799/` → 跳 `/login` → 默认面板密码 **`admin`**（登录后立刻在「设置」里改掉）。

> 浏览器访问不了先查两处：`ss -ltn | grep 9799` 是否是 `0.0.0.0:9799`；云安全组/防火墙是否放行 9799。

---

## 三、启动与参数

### 3.1 参数与环境变量

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--host` | **`0.0.0.0`** | 监听地址；只给本机用可写 `127.0.0.1` |
| `--port` | **`9799`** | 监听端口 |
| `--data` | `<安装根>/data` | 数据目录（一般不用写） |
| `--quiet` | 关 | 关闭逐请求访问日志 |
| `--version` | — | 打印版本号后退出 |
| `--deploy-check` | — | 只做部署形态体检并打印结论 |

| 环境变量 | 作用 |
|---|---|
| `RACCOON_DATA` | 数据目录（优先级：`--data` > 环境变量 > 自动推导） |
| `RACCOON_QUIET` | `1` = 关闭访问日志 |
| `XDG_CACHE_HOME` | 单文件自解压缓存位置（家目录只读时必须设） |

> `host` / `port` 没有环境变量，用命令行参数或面板「设置」改。

### 3.2 常见启动方式

```bash
cd /www/wwwroot/raccoon

./current/raccoon_server                       # 全默认（0.0.0.0:9799，数据在 ./data）
./current/raccoon_server --port 9800           # 换端口
./current/raccoon_server --host 127.0.0.1      # 只允许本机（配 Nginx 反代时用）
./current/raccoon_server --data /www/data/rc   # 数据放别处
./current/raccoon_server --quiet               # 安静模式
./current/raccoon_server --version             # → raccoon2api 0.18.22
./current/raccoon_server --deploy-check        # 形态体检
```

### 3.3 目录结构

```
/www/wwwroot/raccoon/
├─ current -> releases/v0.18.22/      # 唯一软链，守护命令永远指它
├─ releases/
│   ├─ v0.18.4/                      # 旧版本，留着回滚
│   └─ v0.18.22/
└─ data/                             # 账号、Key、日志、会话、设置（升级不参与）
    └─ update/                       # 面板更新的下载缓存与状态（运行时生成）
```

包内结构（`releases/v0.18.22/`）：

```
raccoon_server        148 字节   启动入口（包装脚本）
raccoon_server.bin    约 8 MB    真正的程序（前端 user/ 已内嵌）
```

---

## 四、升级与回滚

**方式一：面板自动更新（推荐）**

左侧边栏「检查更新」→「下载新版」→「安装并重启」；新版本起不来会自动回滚到上一版。

**方式二：命令行**

```bash
bash install.sh                        # 装最新版
INSTALL_VERSION=v0.18.22 bash install.sh
```

**方式三：手动替换（包名、版本号都自动识别）**

```bash
cd /www/wwwroot/raccoon                                          # ← 只改这一行

PKG="$(ls -1t raccoon-ubuntu22.04-x86_64-v*.tar.gz | head -1)"   # 目录里最新的包
VER="$(printf '%s' "$PKG" | sed -n 's/.*-v\([0-9][0-9.]*\)\.tar\.gz$/\1/p')"
echo "升级到 v$VER"

mkdir -p "releases/v$VER" && \
tar -xzf "$PKG" -C "releases/v$VER" && \
ln -sfn "releases/v$VER" current && \
readlink -f current
```

安装脚本管理的服务会在升级后自动重启。使用其他守护时，切换版本后在原守护里重启。

**回滚（自动找比当前低一档的版本）**

```bash
cd /www/wwwroot/raccoon
ls -1d releases/v*                                              # 看清有哪些版本

CUR="$(basename "$(readlink -f current)")"
PREV="$(ls -1d releases/v* | sort -V | awk -v c="releases/$CUR" '$0==c{exit} {p=$0} END{if(p!="")print p}')"
if [ -n "$PREV" ]; then
  ln -sfn "$PREV" current && readlink -f current
else
  echo "当前 $CUR 已是最旧，没有可回滚的版本"
fi
```

想直接指定版本就单独跑 `ln -sfn releases/v0.18.4 current`。`data/` 全程不参与。

---

## 五、部署形态自检（防呆）

启动横幅与面板会显示当前形态；`--deploy-check` 可随时复核。

| 形态 | 含义 | 自动更新 |
|---|---|---|
| `standard` | 走 `current` 软链启动、目录可写 | ✅ 可用 |
| `flat` | 解压到哪就在哪跑，没有 `releases/current` | ⚠️ 不可用，给修复命令 |
| `no-symlink` | 有 `releases/`，但启动路径没走 `current` | ⚠️ 不可用（更新了版本不变） |
| `readonly` | 安装目录不可写 | ⚠️ 不可用（切软链会失败） |
| `data-in-release` | `data/` 在 `releases/` 里面 | ⛔ 阻止更新（换版本会丢数据） |
| `dev` | 源码运行（`python raccoon_server.py`） | — 不提示；发布包部署才走自动更新 |

形态异常时：面板顶部出提示条（可收起、命令可复制），提供「一键修正」——建 `releases/v<当前版本>/`、把正在运行的程序搬进去、切 `current` 软链（**不动数据、不重启**）。修正后仍需把守护里的启动命令改成 `current/raccoon_server` 并重启一次。

---

## 六、常见问题

| 现象 | 原因 / 处理 |
|---|---|
| `GLIBC_2.xx not found` | 系统太旧（如 Ubuntu 20.04），换 22.04+ |
| `OSError: [Errno 98] Address already in use` | 端口被占：`ss -ltnp \| grep 9799`，停掉旧进程或 `--port` 换端口 |
| 外网访问不了 | ① 启动横幅是否 `0.0.0.0`；② 云安全组；③ 本机防火墙 |
| 守护里反复「已停止」 | 启动命令写错路径（没走 `current/raccoon_server`）、或加了 `nohup`/`&` |
| `ps` 看到两个 `raccoon_server.bin` | **正常**：单文件形态是启动器 + 子进程 |
| `supervisorctl status raccoon2api` 报 `no such process` | 用 `status 'raccoon2api:*'`（进程名带 `_00` 后缀） |
| 启动即退，报缓存目录不可写 | 设 `XDG_CACHE_HOME=<安装根>/.cache`，或让运行用户家目录可写 |
| 启动报 `No such file: user/index.html` | 自解压缓存没生成（见上一条），或包不完整，重新解压 |
| 忘记面板密码 | 停服务后编辑 `data/settings.json` 的 `panel_password_hash` 清空，或删掉该字段恢复默认 `admin` |
| 升级后版本没变 | 启动命令写死了 `releases/vX/…`；改成 `current/raccoon_server`（`--deploy-check` 会提示） |
| 首次启动没看到 API Key | 看启动日志（`journalctl -u raccoon2api` 或宝塔守护的 out.log），里面有一行 `新 Key …` |



## 七、发布约定

| 规则 | 说明 |
|---|---|
| 目录名 | `小浣熊发布版/v<主>.<次>.<修订>/`，与程序 `__version__` 一致 |
| 版本目录内容 | 安装包 + `manifest.json`（可选）+ `sha256.txt` + `RELEASE_NOTES.md` |
| GitHub Release | tag = `v<版本>`，附件 = 安装包（客户端按 `releases/latest` 自动识别，**无需 manifest**） |
| 历史版本 | 只增不改，出问题发新版本 |
| 禁止 | 不放源码、不放 `data/`、不放密钥 |
