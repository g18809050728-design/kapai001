# 账号服务开发与运维

2026-12-11 公网账号故障已恢复：服务器重启后磁盘空间不足导致 MySQL 启动失败，账号会话返回 503。原数据库已恢复，清理可下载缓存并将数据库失败重试改为 10 秒间隔、不限重试窗口。真实登录、会话、云存档读取与权限检查通过；数据库和当前 Web／API 版本保持。[原因、实测与边界](../artifacts/verification/login-recovery-20261211/README.md)

Windows 开发、当前 Linux 服务启动、数据库实查与管理员创建入口见[程序启动指南](../docs/程序启动指南.md)。

当前服务器的 screen 后台运行、API 接管、更新及恢复步骤见 [screen 部署与长期运行指南](../docs/screen部署指南.md)。

公网 `https://47.93.245.237/` 已发布 `20261210-weekly-feedback`。账号 API `kapai-api-prod.service` 监听回环 18445，联机 API `kapai-api-coop-prod.service` 监听回环 18446；两者使用 `/opt/kapai-api/releases/20261210-weekly-feedback`，连接 `kapai_prod`，迁移 `0012_coop_room_name`。联机规则包位于同版 `rules/`；新开局使用结束行动能力 2，旧局保持能力 1。生产配置仍位于 `/etc/kapai001/prod-app.env` 与 `/etc/kapai001/prod-api.env`。[本批实测、限制与兼容回滚](../artifacts/verification/weekly-feedback-20261210/README.md)

本服务由 FastAPI、SQLAlchemy、PyMySQL 和 Alembic 组成。单人规则照常在 Godot 执行。MySQL 负责账号、会话、对局摘要、统计、云同步副本和玩家反馈。[实施计划](../docs/plans/2026-11-21-account-cloud-save-plan.md)

## 开发数据库

可以用 Windows 本机 MySQL，也可以在 Linux 使用独立的开发库。建库用 InnoDB、`utf8mb4`。给迁移账号授予本库 DDL/DML，给应用账号授予本库 `SELECT, INSERT, UPDATE, DELETE`。数据库通过本机端口或 socket 连接。复用 [环境样例](config.env.example)，在运行进程的环境中设置实际凭据。Linux socket 用 `KAPAI_DB_SOCKET`，优先于 TCP。开发库、内测与公网的连接凭据分别注入。

```sh
python3.11 -m venv .venv
.venv/bin/pip install -r server/requirements.txt
.venv/bin/alembic -c server/alembic.ini upgrade head
```

迁移 `0004_direct_signup` 将账号启用与邮箱验证分开，已有验证邮箱的账号继续可用。应用就绪入口核对迁移版本。开发机也可以用 PowerShell 调用对应的虚拟环境解释器并用 `$env:` 设置环境。启动时使用应用凭据，从 `server/` 运行 `uvicorn kapai.main:api`，生产通过反向代理暴露同站点的 `/api/v1/`。就绪入口 `/internal/ready` 和存活入口 `/internal/live` 仅供内网或本机检查。

迁移 `0005_feedback` 新建反馈与截图表。登录玩家从「问题反馈」提交文字、发布版本和最多三张静态 PNG、JPEG 或 WebP，每张最多 2 MiB。服务端将截图重新编码为 WebP，反馈与截图一并保存。管理员通过「反馈管理」按类型查看；列表、详情和图片读取均复查当前管理员角色，详情读取记录在管理员审计表。删除账号时一并删除其反馈和截图。

迁移 `0006_admin_workspace` 新增反馈处理和统计修正表，不回填旧反馈。反馈管理支持关键词、类型、状态和排序；管理员可改处理状态、记备注，或可恢复地归档，不改原文和截图。管理统计按北京时间检索对局；可人工补录、修正和可恢复地移出统计。对局原始行和玩家历史均不被改写，补录不增加独立账号，账号数和游客数仍按原始数据统计。管理 API 逐次核对当前管理员角色；写操作经由审计表记录。

迁移 `0007_admin_data` 新增昵称操作历史。现有管理员可在反馈管理或管理统计打开「数据库维护」，按昵称、登录名或编号查找普通玩家，确认后修改显示昵称或撤回上一笔；登录名、密码、邮箱、权限、会话和存档不在维护范围。反馈、概览和对局明细都可按已查询的条件导出 XLSX，导出审计入库，最多 5000 数据行，不包含截图文件、凭据或邮箱。

管理统计概览和 XLSX 展示独立活跃账号、新增启用账号、独立游客浏览器、每日事件、开局漏斗与结局。每日事件按北京时间记录日期统计，对局漏斗及结局按开局日归组。对局明细可按角色、难度和结局筛选。详见[统计口径](../docs/plans/2026-11-27-player-run-statistics.md)。

迁移 `0008_player_directory` 新增最后登录时间和角色授予原因。管理统计默认到玩家管理，可按创建、最后登录和角色筛选，打开资料可查看该账号的原始对局。现有管理员可从玩家资料提升普通玩家，权限记录显示操作者、目标、原因与时间。受提升的账号重新登录后获得现行管理员权限。[工作台口径](../docs/plans/2026-11-27-player-admin-workspace.md)

迁移 `0009_match_details` 为玩家对局增加可选结算详情。账号只能从 `GET /me/matches` 与 `GET /me/matches/{match_id}` 读取自己的战绩。牌组、饰品、路线与结算摘要一起保存，旧摘要兼容，账号删除仍经现有外键清理记录。

## 本机内测

本环境提供 [systemd 配置](deploy/kapai-api-stage.service) 和 [同源 Nginx 配置](deploy/kapai-stage.nginx.conf)。MySQL，API 和 Nginx 内测入口分别使用项目独立 socket、回环 18444 和回环 HTTPS 18443。可用 SSH 隧道在有桌面的设备上查看。

```sh
ssh -L 18443:127.0.0.1:18443 user@your-server
```

浏览器打开 `https://localhost:18443/`。信任服务器管理员交付的内测证书后验证。Web 端先确认登录，之后开放玩法入口。`KAPAI_REGISTRATION=1` 开放用户名和密码注册，无需 SMTP。已有验证邮箱的账号可按原流程重置密码，内测邮件写入 `/var/lib/kapai-account-stage/`，生产邮件使用独立 SMTP 主机、STARTTLS 和发件人。`KAPAI_ACCOUNTS`、`KAPAI_ADMIN`、`KAPAI_CLOUD` 控制对应账号功能。管理员同时拥有开发者权限，正式站及内测均可使用测试房间和文本编辑器，不再使用独立团队工具开关。

Web 构建通过 `KAPAI_BUILD_VERSION=版本 sh tools/export_web.sh <目录>` 标记统计版本。用独立版本目录做构建和验证。发布时把 Nginx 路由指向新版本和独立生产 API，回滚时可切回已验证的构建并关闭对应功能，保留 MySQL 行和本地进度。

## 管理员、备份与保留

用应用账号环境从 `server/` 执行 `python -m kapai.manage admin-create 管理员邮箱`，也可附加 `--username 用户名`。密码由私有终端输入。管理员使用邮箱或用户名加密码登录。用 `python -m kapai.manage admin-revoke 管理员邮箱` 撤销角色和现有会话。角色操作和受权统计访问写审计表。

使用受保护的客户端配置文件和 `mysqldump --single-transaction --no-tablespaces` 备份，再将备份恢复到独立库，核对迁移版本、表、数据和外键。部署时为生产安排加密备份存储与轮转，本地阶段使用空库和测试数据演练。每日 `python -m kapai.manage prune` 处理过期会话、令牌、90 天事件和 30 天幂等回执。对局表保留首战、结算等里程碑用于长期统计。每份云快照限 4 MiB。云版本保留当前与上一份，终局历史另外保留摘要。删账号会清理账号云档和单人对局历史。

正式库的迁移 SQL、恢复步骤和只读分析查询见 [数据库迁移与分析](../sql/README.md)。

运行内测 API 集成测试时安装 `httpx`，将开发库应用凭据加载到环境，从项目根目录执行 `PYTHONPATH=server python server/tests/integration.py`。测试使用临时邮件目录和随机测试账号。

## 合作模式隔离验证

候选环境用 `KAPAI_COOP=1` 开放合作 API，用 `KAPAI_COOP_CREATE=1` 开放创建邀请房。联机服务的规则包包含当前正式内容，开发时可用 `KAPAI_COOP_PROJECT` 指向完成 Godot 导入的检出，用 `KAPAI_COOP_GODOT` 指向 4.7.2 的 Linux 引擎。关闭创建开关后，已有房间仍可恢复。

`KAPAI_COOP_WORKERS` 控制每个 API 进程启动的规则进程上限，默认 1。不同房间可并行提交，同一房间继续按 MySQL 行锁和命令序号提交。房间以 ID 分配到规则进程。调整进程数后，访问原房时由数据库检查点和已确认命令恢复。每个活跃规则进程各加载一份正式内容，进程数须按预发布容量与资源实测选择。 [联机容量记录](../artifacts/verification/online-coop-g8-optimization/README.md)

隔离 MySQL 执行 `alembic -c server/alembic.ini upgrade head`。当前联机迁移为 `0012_coop_room_name`。`PYTHONPATH=server python server/tests/coop_integration.py` 使用 `kapai_coop_verify` 独立测试库和候选环境配置。该测试创建真实登录账号，并核对会话握手、数据库命令、恢复、房间目录和密码权限。[联机实施计划](../docs/plans/2026-12-05-online-coop-implementation.md#7-阶段执行)


2026-12-11 账号规则调整（UIR-106）：注册、重置和首次设密支持 6–128 字符密码；用户名允许 2–24 个 Unicode 文字、数字、组合符和下划线，首位为文字或数字，按 NFC 与小写规范化。迁移 `0013_unicode_usernames` 将唯一用户名列扩为 utf8mb4_bin；不修改旧账号、密码哈希、角色或会话。见[设计与验证](../docs/plans/2026-12-11-battle-return-signup.md)。管理员 CLI 仍保留原 12 字符要求。

生产状态 2026-12-11：两项 API 均使用 `/opt/kapai-api/releases/20261211-battle-return-signup`，迁移 `0013_unicode_usernames`，旧规则包字节保持。Web `20261211-battle-return-signup`；先前状态为历史记录。验证与回滚：[/opt/kapai001/artifacts/verification/battle-return-signup-20261211/README.md](/opt/kapai001/artifacts/verification/battle-return-signup-20261211/README.md)。
