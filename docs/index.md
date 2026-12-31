# 《交大四年：DDL战争》文档索引与最终答辩 PPT 选材

从零准备答辩时，先读各节的**优先**材料，再按想讲的主题挑选案例。以下建议按文档能回答的问题划分，章节顺序可自由调整。

- **优先**（30 份）适合提炼正文、图表或演示内容，标注了可用的主题。
- **备选**（86 份）适合补充具体案例、制作附录或准备老师追问。
- **不用**（140 份）通常可以跳过，主要是早期方案、操作细节或生产文件。

**选材建议**　讲玩法，可以从「最后一点专注用来交作业还是缓解压力」切入。讲工程，可以画出一次出牌从预览、提交到断线恢复的过程。讲测试，可以用同一个缺陷的玩家反馈、复现步骤和修复前后结果做对照。

**引用时注意**　11 月冻结的验收用例、12 月 2 日运营快照和 12 月的联机实测各有范围。统计玩家时应排除样例和测试账号，展示测试结果时应区分计划与实际执行。联机规范第 5 节仍写 64 条日志，当前实现每累计 32 条日志尝试补写检查点，见 [/opt/kapai001/server/kapai/coop_store.py:15](../server/kapai/coop_store.py#L15)。

共收录 `docs/` 及其子目录下的 256 份文档与数据附件（截至 2026 年 12 月 25 日）。同名不同格式分别列出，索引自身、配图和 Godot 自动导入及忽略文件不计入。

## 选题、需求与项目管理

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| **优先** · 项目定位 | 说明目标玩家、校园卡牌玩法、四学年范围和后续联机扩展。 | [/opt/kapai001/docs/交大四年_DDL战争_项目计划书.md](交大四年_DDL战争_项目计划书.md) |
| **优先** · 设计动机 | 解释如何把写论文、分工和赶截止日期转化为不同的出牌决策。 | [/opt/kapai001/docs/交大四年_DDL战争_完整设计思路.md](交大四年_DDL战争_完整设计思路.md) |
| **优先** · 开场简介 | 提供面向新玩家的短介绍、玩法亮点和试玩入口。 | [/opt/kapai001/docs/交大四年_DDL战争_实训项目展示材料.md](交大四年_DDL战争_实训项目展示材料.md) |
| **优先** · 需求分析 | 列出 11 月 14 日冻结的 40 条需求及当时的已知偏差。 | [/opt/kapai001/docs/提交文档_20261114/01_需求规格说明书_冻结版.md](提交文档_20261114/01_需求规格说明书_冻结版.md) |
| **优先** · 需求追踪 | 把每条冻结需求对应到概要设计、详细设计、验收用例和阻塞项。 | [/opt/kapai001/docs/提交文档_20261114/需求_设计_测试追踪矩阵.csv](提交文档_20261114/需求_设计_测试追踪矩阵.csv) |
| 备选 · 范围演进 | 追踪单人及后续多人需求对应的契约、实现位置和验证进度。 | [/opt/kapai001/docs/G0需求追踪.md](G0需求追踪.md) |
| 备选 · 资料导航 | 汇总四学年原型的机制、各专题维护文档和版本优先级。 | [/opt/kapai001/docs/综合设计总览.md](综合设计总览.md) |
| 备选 · 教学设计 | 串联校园设定、角色、任务原型和早期六层教学地图。 | [/opt/kapai001/docs/交大四年_DDL战争_统一设计文档.md](交大四年_DDL战争_统一设计文档.md) |
| 备选 · 同类研究 | 解释怎样从同类卡牌数据中提炼构筑思路并转化为校园机制。 | [/opt/kapai001/docs/杀戮尖塔2卡牌研究与校园转译.md](杀戮尖塔2卡牌研究与校园转译.md) |
| 备选 · 口头表达 | 用首战两种打法引出地图、联机和测试，可抽取例子改写讲稿。 | [/opt/kapai001/docs/交大四年DDL战争_项目介绍讲稿.docx](交大四年DDL战争_项目介绍讲稿.docx) |
| 备选 · 排练参考 | 提供同一份介绍讲稿的固定排版，方便打印和试讲。 | [/opt/kapai001/docs/交大四年DDL战争_项目介绍讲稿.pdf](交大四年DDL战争_项目介绍讲稿.pdf) |
| 不用 | 说明 11 月提交包内五份文档和三份附录的阅读顺序。 | [/opt/kapai001/docs/提交文档_20261114/README.md](提交文档_20261114/README.md) |
| 备选 · 工程规范 | 对照列出需求、设计和验收文档自查时发现的矛盾与修订。 | [/opt/kapai001/docs/提交文档_20261114/05_文档自查自纠与修改说明.md](提交文档_20261114/05_文档自查自纠与修改说明.md) |
| 不用 | 保存冻结版本的文档摘要、内容数量和未决事项。 | [/opt/kapai001/docs/提交文档_20261114/冻结清单.json](提交文档_20261114/冻结清单.json) |
| 不用 | 记录旧版文档清理、保留依据和链接核对结果。 | [/opt/kapai001/docs/执行记录核对与旧版清理_20261104.md](执行记录核对与旧版清理_20261104.md) |

## 核心玩法、角色与内容

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| **优先** · 玩法演示 | 定义专注、精力、压力和 DDL 如何影响回合结算与胜负。 | [/opt/kapai001/docs/交大四年_DDL战争_游戏规则书.md](交大四年_DDL战争_游戏规则书.md) |
| **优先** · 角色差异 | 对比林序的连携、许知微的论文、沈见章的负面状态和唐以宁的伙伴协作。 | [/opt/kapai001/docs/角色与专属卡池重设计_v3.md](角色与专属卡池重设计_v3.md) |
| **优先** · 卡牌示例 | 按角色列出 174 张牌的费用、基础效果和升级变化。 | [/opt/kapai001/docs/校园卡牌设计表_v3.md](校园卡牌设计表_v3.md) |
| **优先** · 地图设计 | 说明四学年 52 站的分岔、补给与可达性约束，后附旧固定图。 | [/opt/kapai001/docs/四大地图复杂化设计方案.md](四大地图复杂化设计方案.md) |
| **优先** · 算法实现 | 记录种子与上一学年经历如何影响下一张地图及其复现验证。 | [/opt/kapai001/docs/逐年随机地图实施记录_20261113.md](逐年随机地图实施记录_20261113.md) |
| 备选 · 术语解释 | 用玩家语言解释牌区、人物资源、增益和负面状态。 | [/opt/kapai001/docs/卡牌名词与Buff效果说明.md](卡牌名词与Buff效果说明.md) |
| 备选 · 方案演进 | 汇总四角色卡池重构时保留、增加和移除的机制。 | [/opt/kapai001/docs/四角色与卡池重设计汇总_20261030.md](四角色与卡池重设计汇总_20261030.md) |
| 备选 · 角色案例 | 解释沈见章六种负面状态的联动和全角色通用功能调整。 | [/opt/kapai001/docs/沈见章毒师与全角色通用功能修订_20261030.md](沈见章毒师与全角色通用功能修订_20261030.md) |
| 备选 · 关卡案例 | 记录四学年首领和毕业路线终敌的阶段机制与意图数值。 | [/opt/kapai001/docs/首领机制实现记录_20261120.md](首领机制实现记录_20261120.md) |
| 备选 · 遭遇设计 | 说明普通任务如何按组搭配出场以及结课效果如何帮助清场。 | [/opt/kapai001/docs/小怪分组出怪实现记录_20261120.md](小怪分组出怪实现记录_20261120.md) |
| 不用 | 列出早期精英遭遇、引擎扩展和未实现的草案内容。 | [/opt/kapai001/docs/精英敌人实现记录_20261101.md](精英敌人实现记录_20261101.md) |
| 不用 | 逐项对照早期普通任务草稿和首批实现差异。 | [/opt/kapai001/docs/小怪实现记录_20261102.md](小怪实现记录_20261102.md) |
| 不用 | 汇集当时尚未验证的饰品、普通任务与精英遭遇候选。 | [/opt/kapai001/docs/饰品与怪物.md](饰品与怪物.md) |
| 备选 · 奖励节奏 | 说明每局八次饰品和四次学年奖励的安排，所列饰品为旧版。 | [/opt/kapai001/docs/饰品奖励与学期结束大奖励设计_v0.md](饰品奖励与学期结束大奖励设计_v0.md) |
| 备选 · 内容迁移 | 说明正式池改用 104 件 RX 饰品后怎样转换旧档并保留已抽结果。 | [/opt/kapai001/docs/plans/2026-11-20-relic-removal-design.md](plans/2026-11-20-relic-removal-design.md) |
| 备选 · 版本兼容 | 说明新局取消饰品数量限制后如何兼容旧合作局的三槽规则。 | [/opt/kapai001/docs/plans/2026-12-10-unlimited-relics-ui.md](plans/2026-12-10-unlimited-relics-ui.md) |
| 备选 · 道具设计 | 按通用和角色专属分类列出 104 件饰品的效果提案及搭配。 | [/opt/kapai001/docs/plans/2026-11-20-relic-pool-design(1).md](plans/2026-11-20-relic-pool-design%281%29.md) |
| 不用 | 记录首批 24 件饰品的独立试玩及图标制作。 | [/opt/kapai001/docs/plans/2026-11-20-relic-pilot-implementation.md](plans/2026-11-20-relic-pilot-implementation.md) |
| 不用 | 记录新旧饰品曾共同投放时的奖励逻辑和图鉴接入。 | [/opt/kapai001/docs/plans/2026-11-20-relic-roster-design.md](plans/2026-11-20-relic-roster-design.md) |
| 不用 | 分析取消装备上限的风险，保留三槽的建议已被后续实施方案取代。 | [/opt/kapai001/docs/plans/2026-12-10-unlimited-relic-evaluation.md](plans/2026-12-10-unlimited-relic-evaluation.md) |
| 不用 | 记录早期 A25 至 A48 饰品的触发条件和测试。 | [/opt/kapai001/docs/饰品实现记录_20261103.md](饰品实现记录_20261103.md) |
| 不用 | 描述从分学期方案改为四学年连续推进的首版状态设计。 | [/opt/kapai001/docs/plans/2026-11-04-four-year-design.md](plans/2026-11-04-four-year-design.md) |
| 不用 | 记录新局统一采用四学年入口及四名角色被动的核查。 | [/opt/kapai001/docs/plans/2026-11-04-four-year-setup-design.md](plans/2026-11-04-four-year-setup-design.md) |
| 备选 · 地图算法 | 说明年度生成器如何隔离随机数并用冻结的经历重建地图。 | [/opt/kapai001/docs/plans/2026-11-13-adaptive-annual-maps.md](plans/2026-11-13-adaptive-annual-maps.md) |
| 不用 | 规划第二版地图的三个入口、中段节点密度和旧档处理。 | [/opt/kapai001/docs/plans/2026-11-13-map-density-polish.md](plans/2026-11-13-map-density-polish.md) |
| 备选 · 迭代对比 | 记录针对大一地图过空的反馈如何增加分路并检查实际画面。 | [/opt/kapai001/docs/地图密度与外观改进记录_20261113.md](地图密度与外观改进记录_20261113.md) |
| 备选 · 关卡迭代 | 记录第三版路线差异、难度生效和校园服务确认流程的验证。 | [/opt/kapai001/docs/创建地图与操作体验修正_20261114.md](创建地图与操作体验修正_20261114.md) |
| 不用 | 记录第一版四学年地图、奖励、画面和音频的集成范围。 | [/opt/kapai001/docs/四学年地图与视听实现记录_20261104.md](四学年地图与视听实现记录_20261104.md) |

## 系统架构、数据与联机

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| **优先** · 架构图 | 划分单人客户端的界面、会话、规则、内容和存档职责。 | [/opt/kapai001/docs/初步架构设计.md](初步架构设计.md) |
| **优先** · 数据驱动 | 规定内容清单如何组织卡牌与任务并校验字段、引用和效果。 | [/opt/kapai001/docs/内容层契约.md](内容层契约.md) |
| **优先** · 战斗引擎 | 规定出牌校验、效果队列、待选操作和回合结算的顺序。 | [/opt/kapai001/docs/战斗模块契约.md](战斗模块契约.md) |
| **优先** · 流程图 | 描述从创建对局到选路、战斗、奖励、跨年与终局的状态变化。 | [/opt/kapai001/docs/局流程契约.md](局流程契约.md) |
| **优先** · 数据设计 | 说明本地快照、实体关系、版本兼容和 MySQL 云端副本的分工。 | [/opt/kapai001/docs/数据库与实体关系设计.md](数据库与实体关系设计.md) |
| **优先** · 合作玩法 | 区分团队共享进度和个人资源，规定投票、协作、撤销与结算。 | [/opt/kapai001/docs/多人合作玩法契约.md](多人合作玩法契约.md) |
| **优先** · 联机容错 | 描述房间命令、并发处理、重复请求、断线重连和检查点恢复。 | [/opt/kapai001/docs/多人联机接口与数据规范.md](多人联机接口与数据规范.md) |
| **优先** · 实现与压测 | 汇总合作模式各阶段的实现、四年回归和未达延迟目标的压测结果。 | [/opt/kapai001/docs/plans/2026-12-05-online-coop-implementation.md](plans/2026-12-05-online-coop-implementation.md) |
| 备选 · 接口示例 | 说明会话如何区分预览与提交，并用局号和版本号拒绝过期操作。 | [/opt/kapai001/docs/接口文档.md](接口文档.md) |
| 备选 · 配置示例 | 定义卡牌条件和效果的配置语法及引擎执行方式。 | [/opt/kapai001/docs/卡牌实现契约_v3.md](卡牌实现契约_v3.md) |
| 备选 · 界面分层 | 规定各页面如何读取状态、提交动作并在不改变规则的情况下播放反馈。 | [/opt/kapai001/docs/界面层契约.md](界面层契约.md) |
| 备选 · 分层设计 | 展示 11 月提交版的系统边界、模块依赖和关键流程。 | [/opt/kapai001/docs/提交文档_20261114/03_概要设计说明书.md](提交文档_20261114/03_概要设计说明书.md) |
| 备选 · 详细设计 | 拆解提交版开局、战斗、事务与恢复逻辑并标出对应测试编号。 | [/opt/kapai001/docs/提交文档_20261114/04_详细设计说明书_核心功能.md](提交文档_20261114/04_详细设计说明书_核心功能.md) |
| 备选 · 技术选型 | 评估复用单人规则引擎实现在线合作所需的服务端改造。 | [/opt/kapai001/docs/plans/2026-12-05-online-coop-feasibility.md](plans/2026-12-05-online-coop-feasibility.md) |
| 备选 · 操作演示 | 记录联机大厅、多人站位、拖牌预览去重和手机横屏操作。 | [/opt/kapai001/docs/plans/2026-12-05-online-coop-ui.md](plans/2026-12-05-online-coop-ui.md) |
| 备选 · 云端架构 | 规划账号、对局事件、权限、跨设备同步和自动保存的实现步骤。 | [/opt/kapai001/docs/plans/2026-11-21-account-cloud-save-plan.md](plans/2026-11-21-account-cloud-save-plan.md) |
| 备选 · 容错实测 | 汇总内测中的数据库恢复、云存档同步和重复写盘耗时对比。 | [/opt/kapai001/docs/plans/2026-11-21-account-cloud-save-delivery.md](plans/2026-11-21-account-cloud-save-delivery.md) |
| 备选 · 权限控制 | 说明管理员进入测试房间与文本编辑器前如何复核服务端权限。 | [/opt/kapai001/docs/plans/2026-11-21-admin-developer-tools.md](plans/2026-11-21-admin-developer-tools.md) |

## 上线、运营与玩家反馈

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| **优先** · 统计方法 | 定义开局、首战和终局事件如何按日期归组并对账号去重。 | [/opt/kapai001/docs/plans/2026-11-27-player-run-statistics.md](plans/2026-11-27-player-run-statistics.md) |
| **优先** · 用户迭代 | 逐条对应一周内十条反馈、改动方案和复测结果，包括取消结束行动。 | [/opt/kapai001/docs/plans/2026-12-10-weekly-feedback-plan.md](plans/2026-12-10-weekly-feedback-plan.md) |
| **优先** · 缺陷复现 | 汇总 12 月 2 日的分组运营数据和六项问题修复前后的对照。 | [/opt/kapai001/docs/运营验收_20261202/README.md](运营验收_20261202/README.md) |
| **优先** · 性能优化 | 对比网页资源分片、压缩和浏览器缓存对首次及重复下载量的影响。 | [/opt/kapai001/docs/plans/2026-11-26-web-cdt-traffic.md](plans/2026-11-26-web-cdt-traffic.md) |
| 备选 · 截图素材 | 用图文展示 12 月 2 日的运营统计、六项复现和发布验证。 | [/opt/kapai001/docs/BUG排查与复现报告_20261202.docx](BUG排查与复现报告_20261202.docx) |
| 备选 · 故障分析 | 保留团队对跨设备存档冲突、登录与战斗问题的原始排查过程。 | [/opt/kapai001/docs/BUG排查与复现报告_20261202.md](BUG排查与复现报告_20261202.md) |
| 备选 · 用户原话 | 保存 12 月 3 日至 10 日统计窗口内十条去除账号信息的反馈。 | [/opt/kapai001/docs/feedback/2026-12-10-weekly-feedback.json](feedback/2026-12-10-weekly-feedback.json) |
| 备选 · 样本筛选 | 记录导入的 21 个样例账号和 30 场样例对局，便于从玩家统计中剔除。 | [/opt/kapai001/docs/plans/2026-12-02-seed-play-data.md](plans/2026-12-02-seed-play-data.md) |
| 备选 · 早期数据 | 按账号来源汇总 12 月 2 日取证时的账户、对局及反馈数量。 | [/opt/kapai001/docs/运营验收_20261202/production-evidence.json](运营验收_20261202/production-evidence.json) |
| 不用 | 汇总含重试和测试流量的每日成功请求次数，不能据此推算玩家人数。 | [/opt/kapai001/docs/运营验收_20261202/https-traffic.json](运营验收_20261202/https-traffic.json) |
| 备选 · 性能案例 | 对比修复前后选牌耗时、拖牌提示、战斗记录和签到表说明。 | [/opt/kapai001/docs/运营验收_20261202/battle-repro.txt](运营验收_20261202/battle-repro.txt) |
| 备选 · 冲突案例 | 展示云存档怎样拦截版本号相同但来自另一局的覆盖请求。 | [/opt/kapai001/docs/运营验收_20261202/save-repro.txt](运营验收_20261202/save-repro.txt) |
| 不用 | 保存登录表单密码保存选项修复前后的浏览器日志。 | [/opt/kapai001/docs/运营验收_20261202/login-repro.txt](运营验收_20261202/login-repro.txt) |
| 不用 | 保存 12 月 2 日发布时的服务状态和公网资源校验输出。 | [/opt/kapai001/docs/运营验收_20261202/release-verification.txt](运营验收_20261202/release-verification.txt) |
| 备选 · 反馈收集 | 说明玩家如何附图提交问题及管理员如何按权限查看。 | [/opt/kapai001/docs/plans/2026-11-27-player-feedback-release.md](plans/2026-11-27-player-feedback-release.md) |
| 备选 · 后台演示 | 说明反馈筛选、处理备注、归档和统计修正的审计流程。 | [/opt/kapai001/docs/plans/2026-11-27-admin-workspace-design.md](plans/2026-11-27-admin-workspace-design.md) |
| 备选 · 管理工具 | 说明管理员如何从玩家资料查看对局、登录时间和权限变动。 | [/opt/kapai001/docs/plans/2026-11-27-player-admin-workspace.md](plans/2026-11-27-player-admin-workspace.md) |
| 备选 · 数据导出 | 说明如何导出筛选后的报表并审计和撤回昵称修改。 | [/opt/kapai001/docs/plans/2026-11-27-admin-export-maintenance.md](plans/2026-11-27-admin-export-maintenance.md) |
| 备选 · 发布流程 | 记录账号与游客版从内测切换到公网的检查和回滚步骤。 | [/opt/kapai001/docs/plans/2026-11-21-production-accounts-release.md](plans/2026-11-21-production-accounts-release.md) |
| 备选 · 演示准备 | 列出网页访问、本地启动及服务器运行检查方法。 | [/opt/kapai001/docs/程序启动指南.md](程序启动指南.md) |
| 备选 · 部署架构 | 区分现有服务托管和可选的 screen 运行方式，列出备份与恢复步骤。 | [/opt/kapai001/docs/screen部署指南.md](screen部署指南.md) |
| 不用 | 指导开发者通过 VS Code 远程连接服务器并打开工程。 | [/opt/kapai001/docs/VSCode连接服务器与项目指南.md](VSCode连接服务器与项目指南.md) |
| 不用 | 说明共享开发连接包的使用、权限和保管方式。 | [/opt/kapai001/docs/共享开发连接包使用说明.md](共享开发连接包使用说明.md) |
| 不用 | 登记远程连接指南中八张操作截图的来源。 | [/opt/kapai001/docs/assets/vscode-remote-ssh/sources.json](assets/vscode-remote-ssh/sources.json) |
| 不用 | 记录注册、登录与游客入口的早期表单方案及后续规则变化。 | [/opt/kapai001/docs/plans/2026-11-21-account-entry-rework.md](plans/2026-11-21-account-entry-rework.md) |
| 不用 | 记录管理员密码登录与角色权限检查的专项验证。 | [/opt/kapai001/docs/plans/2026-11-21-admin-password-login.md](plans/2026-11-21-admin-password-login.md) |
| 不用 | 记录免邮件注册和进入游戏前核验会话的调整。 | [/opt/kapai001/docs/plans/2026-11-21-login-before-play.md](plans/2026-11-21-login-before-play.md) |
| 备选 · 游客体验 | 说明游客如何进入、退出以及在账号服务不可用时继续游玩。 | [/opt/kapai001/docs/plans/2026-11-21-restore-guest-login.md](plans/2026-11-21-restore-guest-login.md) |
| 不用 | 说明主菜单如何分开账号、战绩、存档和管理入口。 | [/opt/kapai001/docs/plans/2026-11-21-menu-account-layout.md](plans/2026-11-21-menu-account-layout.md) |
| 不用 | 记录右上角身份入口与游戏记录页的视觉调整。 | [/opt/kapai001/docs/plans/2026-11-21-account-records-polish.md](plans/2026-11-21-account-records-polish.md) |
| 不用 | 记录结算精力和金币的展示及设置页面分栏。 | [/opt/kapai001/docs/plans/2026-11-28-record-resources-settings.md](plans/2026-11-28-record-resources-settings.md) |
| 备选 · 数据可靠性 | 说明重开时怎样在新档写入成功后记录旧局放弃并支持失败重试。 | [/opt/kapai001/docs/plans/2026-11-28-replacement-settlement.md](plans/2026-11-28-replacement-settlement.md) |
| 备选 · 战绩展示 | 说明横屏牌组浏览和不同登录身份下路线、牌组与饰品战绩的保存。 | [/opt/kapai001/docs/plans/2026-11-28-landscape-collections-records.md](plans/2026-11-28-landscape-collections-records.md) |

## 测试方法、验收与局限

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| **优先** · 测试设计 | 给出 60 项验收用例的前置条件、步骤和预期结果，该批未执行游戏测试。 | [/opt/kapai001/docs/提交文档_20261114/02_验收测试用例.md](提交文档_20261114/02_验收测试用例.md) |
| **优先** · 测试工具 | 说明如何隔离正式存档、构造指定战局并借助快照重复实验。 | [/opt/kapai001/docs/测试房间功能设计.md](测试房间功能设计.md) |
| **优先** · 缺陷发现 | 记录测试房间的 588 项定向检查如何归纳出 23 个问题。 | [/opt/kapai001/docs/测试房间全面测试报告_20261123.md](测试房间全面测试报告_20261123.md) |
| **优先** · 修复验证 | 逐项说明上述 23 个问题的修复方法、复测结果及仍存在的限制。 | [/opt/kapai001/docs/测试房间23项问题修复记录_20261123.md](测试房间23项问题修复记录_20261123.md) |
| **优先** · 成果与不足 | 区分早期整局验证已覆盖的路径和仍需实机、性能或打包验证的项目。 | [/opt/kapai001/docs/G8整局体验验收记录.md](G8整局体验验收记录.md) |
| 备选 · 配置验证 | 对照 174 张卡的设计字段、运行效果和已知差异。 | [/opt/kapai001/docs/卡牌规则核对报告_20261120.md](卡牌规则核对报告_20261120.md) |
| 备选 · 回归案例 | 记录新召唤任务能被选中但下轮才行动的规则修复和存读档验证。 | [/opt/kapai001/docs/plans/2026-12-12-waiting-targets.md](plans/2026-12-12-waiting-targets.md) |
| 备选 · 边界测试 | 复现沈见章五张牌的目标条件误判并核对修复后的候选范围。 | [/opt/kapai001/docs/plans/2026-12-11-p03-target-requirements.md](plans/2026-12-11-p03-target-requirements.md) |
| 备选 · 阶段回顾 | 按 G0 至 G8 汇总当时的成果、证据和遗留工作。 | [/opt/kapai001/docs/阶段执行状态总览.md](阶段执行状态总览.md) |
| 备选 · 范围管理 | 列出规则、配置与需求基线已核对的内容和仍待裁决的冲突。 | [/opt/kapai001/docs/G0基线执行记录.md](G0基线执行记录.md) |
| 不用 | 登记 Godot 工程入口、运行环境和自动测试命令。 | [/opt/kapai001/docs/G1工程骨架执行记录.md](G1工程骨架执行记录.md) |
| 备选 · 内容校验 | 记录内容加载、基础状态和随机流的阶段验证。 | [/opt/kapai001/docs/G2内容与基础状态执行记录.md](G2内容与基础状态执行记录.md) |
| 备选 · 规则测试 | 说明战斗规则回归覆盖的场景与尚未核对的机制。 | [/opt/kapai001/docs/G3战斗规则执行记录.md](G3战斗规则执行记录.md) |
| 备选 · 流程测试 | 记录地图可达性、节点推进和奖励次数的受控验证。 | [/opt/kapai001/docs/G4局流程执行记录.md](G4局流程执行记录.md) |
| 备选 · 故障注入 | 区分存档往返、写盘失败与真实四年中断恢复的测试范围。 | [/opt/kapai001/docs/G5存档恢复执行记录.md](G5存档恢复执行记录.md) |
| 备选 · 素材管理 | 汇总图片准备、资源映射、选用情况及人工验收限制。 | [/opt/kapai001/docs/G6资源准备执行记录.md](G6资源准备执行记录.md) |
| 备选 · 界面测试 | 汇总界面需求、真实渲染和交互回归的覆盖范围。 | [/opt/kapai001/docs/G7界面执行记录.md](G7界面执行记录.md) |
| 备选 · 工具实现 | 将首版测试房间实现与验收条件逐条对照并列出功能缺口。 | [/opt/kapai001/docs/测试房间实现记录_20261111.md](测试房间实现记录_20261111.md) |
| 不用 | 规划测试编辑器的对象定位、参数修改、预览与应用布局。 | [/opt/kapai001/docs/plans/2026-11-12-test-editor-ui-design.md](plans/2026-11-12-test-editor-ui-design.md) |
| 不用 | 把测试房间的 23 个问题按事务、校验和交互拆分为修复任务。 | [/opt/kapai001/docs/plans/2026-11-23-test-room-fixes.md](plans/2026-11-23-test-room-fixes.md) |
| 不用 | 记录测试房间本地截图、脚本与日志的清理范围及保留摘要。 | [/opt/kapai001/docs/测试房间仓库清理_20261123.md](测试房间仓库清理_20261123.md) |
| 不用 | 为验收人员预留实际结果、环境和证据填写栏，不能作为通过记录。 | [/opt/kapai001/docs/提交文档_20261114/验收执行记录模板.csv](提交文档_20261114/验收执行记录模板.csv) |
| 不用 | 解释各次基线记录的版本、适用范围及证据位置。 | [/opt/kapai001/docs/baselines/README.md](baselines/README.md) |
| 不用 | 保存 11 月 14 日的内容、地图和资源快照，不能代表当前线上规模。 | [/opt/kapai001/docs/baselines/current-state.json](baselines/current-state.json) |
| 不用 | 保存第一版冻结的需求、规则裁决与内容范围。 | [/opt/kapai001/docs/baselines/g0.json](baselines/g0.json) |

## 交互设计与移动端适配

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| **优先** · 新手引导 | 说明怎样把地图选路和首战操作拆成六页可跳过的实景教程。 | [/opt/kapai001/docs/plans/2026-11-26-new-game-tutorial-design.md](plans/2026-11-26-new-game-tutorial-design.md) |
| **优先** · 跨端适配 | 记录手机改用横屏后怎样保留对局并改善人物和战斗信息的清晰度。 | [/opt/kapai001/docs/plans/2026-11-28-landscape-battle.md](plans/2026-11-28-landscape-battle.md) |
| **优先** · 交互难点 | 分析单人触屏拖牌丢失目标的原因及横滑、长按与拖放的区分方法。 | [/opt/kapai001/docs/plans/2026-12-12-solo-touch-drag.md](plans/2026-12-12-solo-touch-drag.md) |
| 备选 · 防止误触 | 说明获取卡牌时如何长按读卡并避免松手误领或滑动误选。 | [/opt/kapai001/docs/plans/2026-12-13-acquire-card-hold.md](plans/2026-12-13-acquire-card-hold.md) |
| 备选 · 小屏可读性 | 分析短横屏下倒计时被截断、手牌遮挡与读卡空间不足的问题。 | [/opt/kapai001/docs/plans/2026-12-12-phone-canvas-design.md](plans/2026-12-12-phone-canvas-design.md) |
| 备选 · 房间操作 | 说明如何恢复全屏并让剧情、行动与升级对照在手机上更易查看。 | [/opt/kapai001/docs/plans/2026-12-12-mobile-rooms.md](plans/2026-12-12-mobile-rooms.md) |
| 备选 · 信息精简 | 记录小屏群体升级如何合并相同卡牌并只突出发生变化的属性。 | [/opt/kapai001/docs/plans/2026-12-12-compact-room-design.md](plans/2026-12-12-compact-room-design.md) |
| 不用 | 记录奖励和学习方向页如何精简标题与底栏以扩大卡牌区域。 | [/opt/kapai001/docs/plans/2026-12-12-selection-space.md](plans/2026-12-12-selection-space.md) |
| 不用 | 说明手机商店怎样复用卡牌介绍窗展示饰品效果。 | [/opt/kapai001/docs/plans/2026-12-12-shop-relic-detail.md](plans/2026-12-12-shop-relic-detail.md) |
| 备选 · 触屏演示 | 记录手牌横滑停靠、固定操作区和多层弹窗返回的验证。 | [/opt/kapai001/docs/plans/2026-11-28-landscape-hand.md](plans/2026-11-28-landscape-hand.md) |
| 备选 · 布局对比 | 说明选人、图鉴和地图如何随横屏空间重排。 | [/opt/kapai001/docs/plans/2026-11-28-landscape-pages.md](plans/2026-11-28-landscape-pages.md) |
| 备选 · 首次体验 | 说明手机地图拖动防误触及仅首次公网开局自动显示教程的条件。 | [/opt/kapai001/docs/plans/2026-11-27-mobile-touch-first-play-design.md](plans/2026-11-27-mobile-touch-first-play-design.md) |
| 不用 | 记录早期横竖屏双布局方案，后续竖屏入口已改为转向提示。 | [/opt/kapai001/docs/plans/2026-11-28-mobile-layout.md](plans/2026-11-28-mobile-layout.md) |
| 备选 · 易用性 | 记录结算返回大厅、中文用户名支持和早期多血条展示的修改。 | [/opt/kapai001/docs/plans/2026-12-11-battle-return-signup.md](plans/2026-12-11-battle-return-signup.md) |
| 不用 | 记录将多段血条精简为名称旁阶段序号的调整。 | [/opt/kapai001/docs/plans/2026-12-11-health-phase-index.md](plans/2026-12-11-health-phase-index.md) |
| 备选 · 功能演示 | 说明如何在只读图鉴中筛选卡牌、查看不同卡面与怪物阶段。 | [/opt/kapai001/docs/plans/2026-11-15-compendium-design.md](plans/2026-11-15-compendium-design.md) |
| 备选 · 滚动优化 | 记录图鉴改为每次追加八项并恢复筛选和滚动位置的实现。 | [/opt/kapai001/docs/plans/2026-11-15-compendium-scroll-design.md](plans/2026-11-15-compendium-scroll-design.md) |
| 备选 · 阅读体验 | 说明卡牌效果与名词解释如何分标签阅读并分别保留滚动位置。 | [/opt/kapai001/docs/plans/2026-12-10-card-glossary-navigation.md](plans/2026-12-10-card-glossary-navigation.md) |
| 不用 | 记录牌名、费用、目标和逐条效果的排版改进。 | [/opt/kapai001/docs/plans/2026-12-10-card-introduction.md](plans/2026-12-10-card-introduction.md) |
| 不用 | 说明如何拆分效果与术语文本及兼容旧文案，原下拉交互后来改为页签。 | [/opt/kapai001/docs/plans/2026-11-27-card-glossary-split.md](plans/2026-11-27-card-glossary-split.md) |
| 不用 | 对比自动摘要与可编辑说明在卡面上的显示和截断情况。 | [/opt/kapai001/docs/plans/2026-11-26-card-face-text.md](plans/2026-11-26-card-face-text.md) |
| 不用 | 记录早期战斗文案、悬停展开和固定阅读时的遮挡修正。 | [/opt/kapai001/docs/战斗卡牌文案改进实施记录_20261106.md](战斗卡牌文案改进实施记录_20261106.md) |
| 备选 · 可用性测试 | 逐页检查文字放大至 125% 时的截断、遮挡和操作问题。 | [/opt/kapai001/docs/UI_125%审查记录_20261120.md](UI_125%25审查记录_20261120.md) |
| 备选 · 可读性 | 记录卡面信息、价格、焦点和确认控件在不同字号下的检查。 | [/opt/kapai001/docs/UI美观与实用性优化_20261114.md](UI美观与实用性优化_20261114.md) |
| 备选 · 界面演进 | 对比参考画面与校园游戏实渲，列出改动及剩余视觉差异。 | [/opt/kapai001/docs/杀戮尖塔2_UI重做实施记录_20261114.md](杀戮尖塔2_UI重做实施记录_20261114.md) |
| 不用 | 对照 48 项需求记录上一版卡面、路线和战场表现的实现程度。 | [/opt/kapai001/docs/UI表现重制实现记录_20261113.md](UI表现重制实现记录_20261113.md) |
| 不用 | 按验收项记录早期界面重排、卡牌查看和战斗遮挡的修正。 | [/opt/kapai001/docs/UI体验改善实施记录_20261104.md](UI体验改善实施记录_20261104.md) |
| 不用 | 记录候选拉伸、地图定位、牌堆查看和继续游戏等反馈的处理。 | [/opt/kapai001/docs/UI追加反馈实施记录_20261105.md](UI追加反馈实施记录_20261105.md) |
| 不用 | 汇总四学年原型时期的界面、战斗提示、音频和地图状态。 | [/opt/kapai001/docs/UI_音效_地图设计总结.md](UI_音效_地图设计总结.md) |
| 备选 · 交互细节 | 说明地图首次预选、再次进入及顶栏菜单如何保留原操作状态。 | [/opt/kapai001/docs/地图再次点击与顶栏深化_20261114.md](地图再次点击与顶栏深化_20261114.md) |
| 不用 | 记录修复地图双击失效和恢复六类卡牌费用角标的过程。 | [/opt/kapai001/docs/地图双击与卡牌类型修复_20261114.md](地图双击与卡牌类型修复_20261114.md) |
| 不用 | 说明怎样通过图标大小、节点错落和连线路径改善地图构图。 | [/opt/kapai001/docs/地图整体构图修正_20261114.md](地图整体构图修正_20261114.md) |
| 不用 | 记录地图纸张纹理、墨印路线和重复地图入口的调整。 | [/opt/kapai001/docs/地图质感与冗余入口修正_20261114.md](地图质感与冗余入口修正_20261114.md) |
| 不用 | 记录怎样从局内菜单查阅规则、事件日志及已装备饰品。 | [/opt/kapai001/docs/菜单与饰品查看优化_20261114.md](菜单与饰品查看优化_20261114.md) |
| 备选 · 动画时序 | 说明抽牌、弃牌和扣血反馈如何跟随真实战斗事件播放。 | [/opt/kapai001/docs/战斗动画时序实施记录_20261106.md](战斗动画时序实施记录_20261106.md) |
| 不用 | 记录禁用出牌原因、战斗反馈和旧地图分岔的早期实现。 | [/opt/kapai001/docs/战斗地图反馈实施记录_20261105.md](战斗地图反馈实施记录_20261105.md) |
| 不用 | 记录设置选中状态及最后一击播放完成后再切页的实现。 | [/opt/kapai001/docs/设置状态与战斗转场实施记录_20261106.md](设置状态与战斗转场实施记录_20261106.md) |

## 开发工具与文本维护

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| 备选 · 编辑工具 | 说明如何按卡牌或角色集中编辑字段并同步别名、保存和撤销。 | [/opt/kapai001/docs/plans/2026-11-21-text-editor-entity-design.md](plans/2026-11-21-text-editor-entity-design.md) |
| 备选 · 内容维护 | 说明首版文本编辑器如何搜索并覆盖显示文案而保持规则不变。 | [/opt/kapai001/docs/plans/2026-11-20-text-editor-design.md](plans/2026-11-20-text-editor-design.md) |
| 不用 | 定义怪物名称、阶段和意图怎样归入独立编辑分类。 | [/opt/kapai001/docs/plans/2026-11-21-text-editor-monster-design.md](plans/2026-11-21-text-editor-monster-design.md) |
| 不用 | 说明用户修改、内置默认和源文本之间的读取优先级。 | [/opt/kapai001/docs/plans/2026-11-26-text-defaults-design.md](plans/2026-11-26-text-defaults-design.md) |
| 不用 | 把六页教程拆成可单独修改和重置的文字字段。 | [/opt/kapai001/docs/plans/2026-11-27-tutorial-text-entities.md](plans/2026-11-27-tutorial-text-entities.md) |
| 不用 | 记录如何将 24 条教程修改合并为默认文案并保留其他个人修改。 | [/opt/kapai001/docs/plans/2026-11-27-tutorial-defaults.md](plans/2026-11-27-tutorial-defaults.md) |

## 视觉资源与角色动画

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| 备选 · 技术选型 | 用林序与课后习题验证 Godot 二维骨骼、分层贴图及网格变形。 | [/opt/kapai001/docs/plans/2026-11-14-actor-rig-feasibility-plan.md](plans/2026-11-14-actor-rig-feasibility-plan.md) |
| 备选 · 角色展示 | 记录四名主角的骨架动画如何接入选角、战斗、续局与测试房间。 | [/opt/kapai001/docs/plans/2026-11-15-actor-integration-design.md](plans/2026-11-15-actor-integration-design.md) |
| 备选 · 批量制图 | 说明如何用 22 张八格图集重绘并接入 174 张角色风格卡图。 | [/opt/kapai001/docs/plans/2026-11-15-card-style-design.md](plans/2026-11-15-card-style-design.md) |
| 备选 · 美术规模 | 说明 60 种任务敌怪如何按编号匹配独立形象、骨架与动作。 | [/opt/kapai001/docs/plans/2026-11-15-enemy-roster-design.md](plans/2026-11-15-enemy-roster-design.md) |
| 备选 · 场景展示 | 记录 11 个校园情境的介绍、插图、背景和操作按钮如何接入。 | [/opt/kapai001/docs/plans/2026-11-15-event-polish-design.md](plans/2026-11-15-event-polish-design.md) |
| 备选 · 战斗反馈 | 说明如何用不同轨迹和形状表现压力、恢复、资源与状态变化。 | [/opt/kapai001/docs/非人物特效实施记录_20261114.md](非人物特效实施记录_20261114.md) |
| 备选 · 动作优化 | 记录唐以宁抬臂、持板和重心不自然的原因与修正。 | [/opt/kapai001/docs/plans/2026-11-15-actor-motion-design.md](plans/2026-11-15-actor-motion-design.md) |
| 不用 | 记录林序最终接入的 V12 形象如何细化五官、服装和手部。 | [/opt/kapai001/docs/plans/2026-11-15-actor-lin-polish-design.md](plans/2026-11-15-actor-lin-polish-design.md) |
| 不用 | 记录许知微、沈见章和唐以宁早期独立动作样板的制作。 | [/opt/kapai001/docs/plans/2026-11-15-actor-party-design.md](plans/2026-11-15-actor-party-design.md) |
| 不用 | 记录林序样板如何重画骨盆、双腿并校准髋膝踝关节。 | [/opt/kapai001/docs/plans/2026-11-15-actor-anatomy-design.md](plans/2026-11-15-actor-anatomy-design.md) |
| 不用 | 对比肩袖接缝修正方案并记录保留 V5、未采用 V6 的选择。 | [/opt/kapai001/docs/plans/2026-11-15-actor-seams-design.md](plans/2026-11-15-actor-seams-design.md) |
| 不用 | 记录三名角色腿身比例及沈见章颈部接缝的修正。 | [/opt/kapai001/docs/plans/2026-11-15-actor-proportions-design.md](plans/2026-11-15-actor-proportions-design.md) |
| 不用 | 记录沈见章未采用的 V9 头颈姿势调整方案。 | [/opt/kapai001/docs/plans/2026-11-15-actor-posture-design.md](plans/2026-11-15-actor-posture-design.md) |
| 不用 | 记录沈见章 V10 如何从整身图重新拆件、绑定并验证动作。 | [/opt/kapai001/docs/plans/2026-11-15-actor-rebuild-design.md](plans/2026-11-15-actor-rebuild-design.md) |
| 不用 | 记录首轮动作精修如何加入重心变化、脚部支撑和关节错峰。 | [/opt/kapai001/docs/plans/2026-11-14-actor-motion-polish-design.md](plans/2026-11-14-actor-motion-polish-design.md) |
| 不用 | 记录第二轮肩肘、持物、眨眼及场景地面融合的调整。 | [/opt/kapai001/docs/plans/2026-11-15-actor-refinement-design.md](plans/2026-11-15-actor-refinement-design.md) |
| 不用 | 记录第三轮如何为人物和任务补绘转身、出手及受击姿势。 | [/opt/kapai001/docs/plans/2026-11-15-actor-drawings-design.md](plans/2026-11-15-actor-drawings-design.md) |
| 不用 | 盘点早期分层重制所需的资源、复用条件和样板候选。 | [/opt/kapai001/docs/G6分层重制资源核对_20261114.md](G6分层重制资源核对_20261114.md) |
| 不用 | 记录八项未被采用的校园人物素材及筛选原因。 | [/opt/kapai001/docs/G6校园人物资源核对_20261114.md](G6校园人物资源核对_20261114.md) |
| 不用 | 核对未采用的网络人物资源来源、许可及源文件情况。 | [/opt/kapai001/docs/G6网上人物资源核对_20261114.md](G6网上人物资源核对_20261114.md) |
| 不用 | 记录候选特效素材的透明提取和画面检查。 | [/opt/kapai001/docs/G6特效材料核对_20261114.md](G6特效材料核对_20261114.md) |
| 备选 · 制作示例 | 列出首轮卡图的画风约束和逐张插画场景提示。 | [/opt/kapai001/docs/全新卡牌图片生成提示词_v3.md](全新卡牌图片生成提示词_v3.md) |
| 不用 | 记录首轮八格卡图的生成、裁切、修正和安装。 | [/opt/kapai001/docs/八格卡图生产与接入_20261104.md](八格卡图生产与接入_20261104.md) |
| 不用 | 记录四学年人物、伙伴、道具与任务缺图的补齐和验证。 | [/opt/kapai001/docs/缺图素材生产与接入_20261104.md](缺图素材生产与接入_20261104.md) |
| 不用 | 记录临时卡「签到表」和「修改意见」的补图及纹理索引更新。 | [/opt/kapai001/docs/plans/2026-11-21-special-card-art.md](plans/2026-11-21-special-card-art.md) |

## 早期界面方案与历史草稿

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| 不用 | 设计共享卡面、独立滚动区域、只读预览和固定确认栏。 | [/opt/kapai001/docs/plans/2026-11-04-ui-experience-design.md](plans/2026-11-04-ui-experience-design.md) |
| 不用 | 规划禁用出牌提示、战斗事件反馈和地图后继节点高亮。 | [/opt/kapai001/docs/plans/2026-11-05-battle-map-feedback-design.md](plans/2026-11-05-battle-map-feedback-design.md) |
| 不用 | 规划候选保留、地图定位、牌堆浏览及餐食图片补充。 | [/opt/kapai001/docs/plans/2026-11-05-ui-followup-design.md](plans/2026-11-05-ui-followup-design.md) |
| 不用 | 设计战斗效果文案生成与悬停固定阅读方式。 | [/opt/kapai001/docs/plans/2026-11-06-battle-card-copy-design.md](plans/2026-11-06-battle-card-copy-design.md) |
| 不用 | 规定设置选中状态与战斗结束跳转的等待条件。 | [/opt/kapai001/docs/plans/2026-11-06-settings-result-design.md](plans/2026-11-06-settings-result-design.md) |
| 不用 | 描述早期可玩原型的费用图标、向上路线和战斗反馈布局。 | [/opt/kapai001/docs/plans/2026-11-13-playable-presentation.md](plans/2026-11-13-playable-presentation.md) |
| 不用 | 保存旧版校园手绘界面的配色、材质和按钮层级提案。 | [/opt/kapai001/docs/plans/2026-11-13-visual-cohesion.md](plans/2026-11-13-visual-cohesion.md) |
| 不用 | 规划地图图标、线条、节点错落与留白的统一调整。 | [/opt/kapai001/docs/plans/2026-11-14-map-composition-feedback-design.md](plans/2026-11-14-map-composition-feedback-design.md) |
| 不用 | 规划纸面纹理、墨印节点和重复地图入口的处理。 | [/opt/kapai001/docs/plans/2026-11-14-map-material-feedback-design.md](plans/2026-11-14-map-material-feedback-design.md) |
| 不用 | 设计局内菜单、规则查阅和饰品详情的联动。 | [/opt/kapai001/docs/plans/2026-11-14-menu-relic-feedback-design.md](plans/2026-11-14-menu-relic-feedback-design.md) |
| 不用 | 规划如何按战斗事件播放并清理非人物特效。 | [/opt/kapai001/docs/plans/2026-11-14-non-character-vfx-design.md](plans/2026-11-14-non-character-vfx-design.md) |
| 不用 | 记录参照同类游戏重排战斗、地图与房间界面的方案。 | [/opt/kapai001/docs/plans/2026-11-14-sts2-ui-rebuild-design.md](plans/2026-11-14-sts2-ui-rebuild-design.md) |
| 不用 | 规定界面美化时仍需保留的卡牌条件、价格和操作区域。 | [/opt/kapai001/docs/plans/2026-11-14-ui-beauty-usability-design.md](plans/2026-11-14-ui-beauty-usability-design.md) |
| 不用 | 规划开局难度、服务确认、地图分路和待选状态的改进。 | [/opt/kapai001/docs/plans/2026-11-14-ui-flow-feedback-design.md](plans/2026-11-14-ui-flow-feedback-design.md) |
| 不用 | 规定地图二次点击和顶栏菜单展开时的输入处理。 | [/opt/kapai001/docs/plans/2026-11-14-ui-navigation-feedback-design.md](plans/2026-11-14-ui-navigation-feedback-design.md) |
| 不用 | 说明历史设计目录的保留标准和清理范围。 | [/opt/kapai001/docs/archive/2026-11-04/README.md](archive/2026-11-04/README.md) |
| 备选 · 任务示例 | 按 11 月 20 日的运行数据列出普通、精英和首领任务。 | [/opt/kapai001/docs/archive/2026-11-04/全敌人设计总表_20261120.md](archive/2026-11-04/全敌人设计总表_20261120.md) |
| 不用 | 保留早期普通任务的临时编号、效果草案和术语转换。 | [/opt/kapai001/docs/archive/2026-11-04/小怪设计草稿_历史候选_20261030.md](archive/2026-11-04/小怪设计草稿_历史候选_20261030.md) |
| 不用 | 以表格草拟小组大作业等精英任务的多阶段行动。 | [/opt/kapai001/docs/archive/2026-11-04/精英敌人设计草稿.md](archive/2026-11-04/精英敌人设计草稿.md) |
| 不用 | 按出现阶段整理精英候选及新效果所需的引擎支持。 | [/opt/kapai001/docs/archive/2026-11-04/精英敌人设计草稿2.md](archive/2026-11-04/精英敌人设计草稿2.md) |
| 不用 | 对照论文路线参考规则与新增章节机制的早期提案。 | [/opt/kapai001/docs/archive/2026-11-04/论文路线卡牌修订与实现草案.md](archive/2026-11-04/论文路线卡牌修订与实现草案.md) |

## 美术清单与生产记录

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| 不用 | 规定首轮卡图的配色、线条、角色特征及裁切范围。 | [/opt/kapai001/docs/art/card-art-style-v3.md](art/card-art-style-v3.md) |
| 不用 | 说明首轮裁片如何映射到游戏卡面并检查显示效果。 | [/opt/kapai001/docs/plans/2026-11-04-card-art-usage-design.md](plans/2026-11-04-card-art-usage-design.md) |
| 不用 | 规划缺失头像和物件的分批制作、成本控制与验收。 | [/opt/kapai001/docs/plans/2026-11-04-missing-art-design.md](plans/2026-11-04-missing-art-design.md) |
| 不用 | 保存 104 件 RX 饰品的造型说明及旧 FY 图标参照。 | [/opt/kapai001/docs/plans/2026-11-20-relic-visual-descriptions.json](plans/2026-11-20-relic-visual-descriptions.json) |
| 备选 · 作品举例 | 按卡牌编号查找重绘插画的场景描述和资源路径。 | [/opt/kapai001/docs/art/card-art-assets-v3.json](art/card-art-assets-v3.json) |
| 不用 | 汇总早期 174 张卡图的主体提示词与图片位置。 | [/opt/kapai001/docs/art/card-art-prompts-v3.json](art/card-art-prompts-v3.json) |
| 不用 | 登记两张特殊卡插画的生成来源和选用状态。 | [/opt/kapai001/docs/art/card-art-special-20261121.json](art/card-art-special-20261121.json) |
| 不用 | 登记需要重绘的八格卡图及其替换位置。 | [/opt/kapai001/docs/art/card-atlas-corrections-v3.json](art/card-atlas-corrections-v3.json) |
| 不用 | 逐行保存批量卡图及修正图的生成任务参数。 | [/opt/kapai001/docs/art/card-atlas-jobs-v3.jsonl](art/card-atlas-jobs-v3.jsonl) |
| 不用 | 将每批图集中的卡牌编号对应到格位和裁切坐标。 | [/opt/kapai001/docs/art/card-atlas-layout-v3.json](art/card-atlas-layout-v3.json) |
| 不用 | 保留单张修正图集的生成请求。 | [/opt/kapai001/docs/art/card-atlas-pending-v3.jsonl](art/card-atlas-pending-v3.jsonl) |
| 不用 | 保存首批卡图试制时的参考图和输出参数。 | [/opt/kapai001/docs/art/card-atlas-pilot-v3.jsonl](art/card-atlas-pilot-v3.jsonl) |
| 不用 | 逐项登记 71 件补图素材的用途和选用情况。 | [/opt/kapai001/docs/art/missing-art-assets.json](art/missing-art-assets.json) |
| 不用 | 列出九批补图任务的参考图、提示词文件和输出位置。 | [/opt/kapai001/docs/art/missing-art-jobs.jsonl](art/missing-art-jobs.jsonl) |
| 不用 | 记录补图素材的分类、图集分组和裁切坐标。 | [/opt/kapai001/docs/art/missing-art-layout.json](art/missing-art-layout.json) |
| 不用 | 用于排队保存尚未处理的补图任务，当前文件为空。 | [/opt/kapai001/docs/art/missing-art-pending.jsonl](art/missing-art-pending.jsonl) |

## 逐批插画提示词

| 最终答辩 PPT | 一句话用途 | 文档 |
| --- | --- | --- |
| 不用 | 描述林序「快速定位」「小步实践」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-01.txt](art/atlas-prompts-v3/R3-ATLAS-01.txt) |
| 不用 | 描述林序「断点休息」「橡皮鸭讲解」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-02.txt](art/atlas-prompts-v3/R3-ATLAS-02.txt) |
| 不用 | 描述林序「重复练习」「收束需求」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-03.txt](art/atlas-prompts-v3/R3-ATLAS-03.txt) |
| 不用 | 描述林序「方案评审」「拆分需求」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-04.txt](art/atlas-prompts-v3/R3-ATLAS-04.txt) |
| 不用 | 描述林序「保存现场」「联调通过」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-05.txt](art/atlas-prompts-v3/R3-ATLAS-05.txt) |
| 不用 | 描述许知微「开题」「检索目录」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-06.txt](art/atlas-prompts-v3/R3-ATLAS-06.txt) |
| 不用 | 描述许知微「研究札记」「结论章」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-07.txt](art/atlas-prompts-v3/R3-ATLAS-07.txt) |
| 不用 | 描述许知微「调整章序」「换题」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-08.txt](art/atlas-prompts-v3/R3-ATLAS-08.txt) |
| 不用 | 描述许知微「引用转述」「课间调整」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-09.txt](art/atlas-prompts-v3/R3-ATLAS-09.txt) |
| 不用 | 描述许知微「专题自习」「通宵」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-10.txt](art/atlas-prompts-v3/R3-ATLAS-10.txt) |
| 不用 | 描述沈见章「圈出疑点」「侵蚀扩散」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-11.txt](art/atlas-prompts-v3/R3-ATLAS-11.txt) |
| 不用 | 描述沈见章「加速剖析」「逐句质询」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-12.txt](art/atlas-prompts-v3/R3-ATLAS-12.txt) |
| 不用 | 描述沈见章「循证爆发」「拆解防线」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-13.txt](art/atlas-prompts-v3/R3-ATLAS-13.txt) |
| 不用 | 描述沈见章「论点交锋」「延长观察」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-14.txt](art/atlas-prompts-v3/R3-ATLAS-14.txt) |
| 不用 | 描述沈见章「留待答辩」「复盘取证」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-15.txt](art/atlas-prompts-v3/R3-ATLAS-15.txt) |
| 不用 | 描述唐以宁「室友搭把手」「分工清单」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-16.txt](art/atlas-prompts-v3/R3-ATLAS-16.txt) |
| 不用 | 描述唐以宁「合力交卷」「轮换排班」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-17.txt](art/atlas-prompts-v3/R3-ATLAS-17.txt) |
| 不用 | 描述唐以宁「交班确认」「考前互讲」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-18.txt](art/atlas-prompts-v3/R3-ATLAS-18.txt) |
| 不用 | 描述唐以宁「独立检查」「小组提交」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-19.txt](art/atlas-prompts-v3/R3-ATLAS-19.txt) |
| 不用 | 描述唐以宁「一起复盘」「共同里程碑」等卡牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-20.txt](art/atlas-prompts-v3/R3-ATLAS-20.txt) |
| 不用 | 描述「写作业」「伸个懒腰」等八张公共牌的插画场景。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-21.txt](art/atlas-prompts-v3/R3-ATLAS-21.txt) |
| 不用 | 安排四张公共牌、两张论文衍生牌及两个空格的位置。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-22.txt](art/atlas-prompts-v3/R3-ATLAS-22.txt) |
| 不用 | 给出「集中研讨」「章节回看」等八张插画的修正提示。 | [/opt/kapai001/docs/art/atlas-prompts-v3/R3-ATLAS-FIX-01.txt](art/atlas-prompts-v3/R3-ATLAS-FIX-01.txt) |
| 不用 | 描述许知微、沈见章、三名伙伴和三件校园物品的补图。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-01.txt](art/missing-art-prompts/FY-ART-01.txt) |
| 不用 | 描述社团徽章、实验室门卡、实习工牌等八件饰品。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-02.txt](art/missing-art-prompts/FY-ART-02.txt) |
| 不用 | 描述五件高年级饰品及期中考试等三个任务。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-03.txt](art/missing-art-prompts/FY-ART-03.txt) |
| 不用 | 描述建模、编程、论文、实习群面等任务场景。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-04.txt](art/missing-art-prompts/FY-ART-04.txt) |
| 不用 | 描述代码开发、测试运行、英语等级考试等任务场景。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-05.txt](art/missing-art-prompts/FY-ART-05.txt) |
| 不用 | 描述额外需求、课后作业、文献阅读等任务场景。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-06.txt](art/missing-art-prompts/FY-ART-06.txt) |
| 不用 | 描述自我介绍、小组展示、导师约谈等任务场景。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-07.txt](art/missing-art-prompts/FY-ART-07.txt) |
| 不用 | 描述早八、论文查重、图书馆占座等任务场景。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-08.txt](art/missing-art-prompts/FY-ART-08.txt) |
| 不用 | 描述三项普通任务和四个学年首领的图像并预留一个空格。 | [/opt/kapai001/docs/art/missing-art-prompts/FY-ART-09.txt](art/missing-art-prompts/FY-ART-09.txt) |
