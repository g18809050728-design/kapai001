# 联机资源核对与界面实现

2026-12-05 · 对应 MP-UI-01～06

官方主菜单、羊皮地图、顶栏和事件构图已复核，四张 JPEG 与归档 SHA-256 一致。现有游戏实渲保留左侧菜单、墨线地图、场景插画、顶栏与底部卡牌的层次。四席战斗需要重新分配舞台宽度。目标意图必须显示可读席位名，横屏下手牌、结束回合和连接状态各有固定位置。 [官方媒体登记](../../ui-plan/references/slay-the-spire-2/official-media.json) · [本轮对照图](../../artifacts/verification/online-coop-g5-resume/visual-reference) · [现有地图](../../artifacts/verification/web-deploy-20261121/https-map.png) · [现有战斗](../../artifacts/verification/three-battle-fixes-20261126/stage-battle.jpg)

| 需求 | 已选正式资源和复用方式 |
|---|---|
| MP-UI-01 | `BG_home_v1`、`BG_campus_v1` 与 `RoomSceneView`。保留现有主菜单的连续动作，进入游戏内的邀请房与续局列表。席位名称、头像及已准备状态直接相邻。 |
| MP-UI-02 | `parchment-fiber-v1` 与既有十三类地图印记，经 `UiMapPaper`、`UiRouteCanvas` 绘制。票数贴近印记，本人票单独标色。地点预选保留独立确认。 |
| MP-UI-03 | 生产事件的独立 `illustration.png` 与 `background.png` 继续经 `CampusRoomIllustration` 加载，画面和选项分列，实际资格、费用和候选归本人。 |
| MP-UI-04 | `BG_dorm_v1` 与正式角色图。选项分为同队照应、己方牌组操作、休息及跳过。服务端恢复量与已确认席位显示在结果反馈。 |
| MP-UI-05 | 现有教室场景、六类费用标记及卡面，经 `BattleActorView` 使用 P01 V12、P02 V8、P03 V10、P04 V11 及正式敌方骨架。左队右敌，按舞台内容范围适配骨架，底部手牌允许横滑。 |
| MP-UI-06 | 现有成功与失败背景，使用相同牌面呈现本人构筑，并显示四学年进度与共享路线。重连、终局和断线仅需文字提示，无独立素材。 |

G6 的联机复用资源已选定。本轮样图范围覆盖地图印记、场景主体和手牌位置。四席合成画面的遮挡、横屏点击、三个字号和视觉差异进入 G7/G8 实渲验证。

## G7 实现

已登录菜单显示「联机游戏」。房间列表、创建与加入通过同源 API，房间写入通过 WSS。客户端按阶段和修订提交命令，使用原命令 ID 重试临时失败。新快照更新各席视图，序号出现缺口时请求完整快照。房间和战斗页面显示本人允许访问的候选与服务器回执。房间列表可重新进入原席位，继续、恢复和结算有各自的操作标签。 [菜单](../../src/ui/experience_page.gd) · [联机页面](../../src/ui/coop_page.gd) · [网页桥](../../web/accounts.js)

桌面与 800×450 横屏使用现有顶栏、羊皮地图和按钮。共战使用独立席位站位，手牌与回合操作保持在首屏，卡面沿用现有费用类型和插画。地图与事件显示队伍计票，休息显示实际照应恢复量。战斗预览和目标资格来自权威进程。 [房间操作](../../src/ui/coop_room_actions.gd) · [共战](../../src/ui/coop_battle_view.gd)

原生 Godot 验证使用正式生产内容，经席位序列化视图驱动大厅、投票、战斗、V04 付款、休息照应、商店离开以及挂起和恢复。150% 横屏路径通过 92 项。桌面和其余字号实渲见原实测记录。 [验证入口](../../artifacts/verification/online-coop-g7-ui/README.md)

种子 42 的两席、三席和四席对局再次自然走完 52 站。四席候选在 800×450、150% 的原生触控布局实渲八个节点界面，包括个人奖励、校园服务、饰品与学年大奖励、学习方向、服务表决、毕业去向及全队毕业。对应按钮产生正常席位命令。战后跳过和领取按钮与毕业页牌组入口移入固定底栏，实测操作区至少 44 像素且位于首屏。整批通过 2,651 项检查。真实浏览器多人完整路径列在 G8。 [测试日志](../../artifacts/verification/online-coop-g8-optimization/route-ui-final.log) · [战后奖励](../../artifacts/verification/online-coop-g8-optimization/route-ui-final/route-reward-800x450.png) · [毕业结局](../../artifacts/verification/online-coop-g8-optimization/route-ui-final/route-settled-800x450.png)

公网 `20261205-coop-lobby` 按 MP-UI-01 重排建房、邀请码和续局入口。邀请房标注房主、本人、空席与准备状态。横屏角色头像放进选择按钮，准备和开始留在底栏。两种尺寸各通过三个字号的检查，横屏 150% 的选角和续局按钮能在首屏操作。等待服务器回执时，队友刷新房间也会保留当前操作的防重复状态。 [当前实渲与发布](../../artifacts/verification/online-coop-polish-20261205/README.md)

`20261206-team-lobby` 在「联机游戏」中默认展示组队大厅。公开房显示房主、占用席位和密码状态，私密房从邀请码或「我的房间」进入。建房和房间设置共用公开范围与遮蔽密码表单，确认操作固定在底栏。 [桌面与横屏实渲](../../artifacts/verification/team-lobby-20261206/README.md)
