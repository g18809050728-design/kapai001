# 正式数据库迁移与分析


2026-12-11 当前规则：用户名支持 2–24 个 Unicode 文字、数字及下划线，密码 6–128 字符；迁移 `0013_unicode_usernames`。旧规范与 SQL 快照保留历史含义。当前设计：[/opt/kapai001/docs/plans/2026-12-11-battle-return-signup.md](/opt/kapai001/docs/plans/2026-12-11-battle-return-signup.md)。

本包来自正式库 `kapai_prod`，快照时间为 2026-12-02 08:38:27 UTC。源库使用 MySQL 8.0.45、InnoDB、`utf8mb4_0900_ai_ci`，Alembic 版本为 `0009_match_details`。

| 文件 | 用途 |
| --- | --- |
| `01_schema.sql` | 17 张表的线上实际定义，含主键、唯一键、索引、外键、字段排序规则和默认值 |
| `02_data.sql` | 全量一致性快照，含 261 行、Alembic 版本记录和二进制云存档 |
| `03_analysis.sql` | 按北京时间汇总启用账号、每日活动、对局漏斗、结局及结算资源 |
| `SHA256SUMS` | 三个 SQL 文件的完整性校验值 |

Git 仓库包含 `01_schema.sql`、`03_analysis.sql` 和本文档。`02_data.sql`、校验值及压缩包保存在受限备份中。`02_data.sql` 含真实账号资料、认证字段、反馈和存档，文件权限为 `0600`。迁移传输时使用受控的加密渠道。服务端数据库账号和环境配置按目标环境配置。快照仅覆盖截至该时间的服务端 MySQL 数据，游客本地存档和还未同步的进度仍在各自设备中。实际切换时需要同步快照之后的线上写入。后续样例数据更新见 [导入与验证记录](../docs/plans/2026-12-02-seed-play-data.md)。

## 恢复到空库

在目标 MySQL 8.0 实例上使用有建库及导入权限的账号。以下示例假定该连接已保存为 MySQL 登录路径 `kapai-migration`。从受限备份解出快照并在解压目录执行。

```sh
sha256sum -c SHA256SUMS

mysql --login-path=kapai-migration -e \
  'CREATE DATABASE kapai_restore CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;'
mysql --login-path=kapai-migration --default-character-set=utf8mb4 kapai_restore < 01_schema.sql
mysql --login-path=kapai-migration --default-character-set=utf8mb4 kapai_restore < 02_data.sql
mysql --login-path=kapai-migration kapai_restore -e 'SELECT version_num FROM alembic_version;'
```

按顺序执行，任一步报错即停。导入文件使用命令行所选的库名。恢复后预期迁移版本为 `0009_match_details`。

## 查询与表关系

在恢复库上运行以下命令。`03_analysis.sql` 开头的两个日期默认取全量，填写 `YYYY-MM-DD` 可按北京时间设置首尾日期，含首尾两天。活跃账号按实际事件日去重，游客浏览器按现存日志去重。对局漏斗按开局日归组，纳入管理员统计调整。结算资源来自原始对局，旧战绩缺少的值保留为 `NULL`。

```sh
mysql --login-path=kapai-migration --default-character-set=utf8mb4 --batch kapai_restore < 03_analysis.sql
```

| 数据 | 主表与关联 |
| --- | --- |
| 账号与认证 | `users.user_id` 关联 `auth_sessions`、`auth_tokens`；`rate_limits` 保存限流状态 |
| 对局与统计 | `matches.match_id` 关联 `match_players`、`game_events`、`stats_adjustments`；`match_players.detail` 是结算详情 JSON，包含卡组、饰品、路线、精力与金钱 |
| 云存档 | `save_slots` 通过 `user_id`、`slot_key` 关联 `save_versions` 和 `save_receipts`；`save_versions.snapshot` 是二进制快照 |
| 反馈 | `player_feedback.feedback_id` 关联 `feedback_screenshots` 与 `feedback_triage` |
| 审计与版本 | `admin_audit_log`、`admin_nickname_changes`、`alembic_version` |

## 恢复验证

已在独立的 MySQL 8.0.45 实例恢复，重新导出的表结构和数据与原 SQL 逐字节一致。17 张表共 261 行，15 个外键均无孤立记录，分析查询执行通过。包内 `verification.log` 记录了恢复和校验结果。
