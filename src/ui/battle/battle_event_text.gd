class_name BattleEventText
extends RefCounted

## Single presentation mapping for battle event types. Keeping it out of
## ui_labels.json avoids exposing engine event ids as editable text entities.
const NAMES := {
	"attack_immunized": "攻击免疫",
	"battle_finished": "战斗结束",
	"battle_started": "战斗开始",
	"card_absorbed": "卡牌被吸收",
	"card_discarded": "弃置卡牌",
	"card_drawn": "抽到卡牌",
	"card_exhausted": "消耗卡牌",
	"card_moved": "卡牌移动",
	"card_played": "卡牌打出",
	"card_resolved": "结算卡牌",
	"card_retrieved": "取回卡牌",
	"chapter_deployed": "部署章节",
	"chapter_ran": "章节运行",
	"chapter_returned": "章节回收",
	"chapter_slots_swapped": "交换章节槽",
	"choice_confirmed": "选择完成",
	"choice_requested": "请选择",
	"completion_applied": "完成量结算",
	"coop_target_set": "设定协作目标",
	"ddl_adjusted": "DDL 调整",
	"ddl_ticked": "DDL 推进",
	"enemy_skill": "敌方技能",
	"focus_changed": "专注变化",
	"paper_published": "论文发表",
	"passive_retrieve_declined": "放弃取回",
	"passive_retrieve_offered": "取回机会",
	"passive_triggered": "被动触发",
	"phase_changed": "阶段更新",
	"pressure_applied": "压力结算",
	"relax_changed": "放松变化",
	"relic_triggered": "饰品触发",
	"resource": "资源变化",
	"round_started": "回合开始",
	"scene_established": "场景建立",
	"scene_replaced": "场景替换",
	"shield_changed": "屏障变化",
	"status_changed": "状态变化",
	"status_gained": "获得状态",
	"status_removed": "移除状态",
	"task_advanced": "进入下一阶段",
	"task_completed": "任务完成",
	"task_self_destructed": "任务退场",
	"task_summoned": "召唤任务",
	"task_transformed": "任务转变",
	"unit_departed": "伙伴离场",
	"unit_healed": "伙伴恢复",
	"unit_summoned": "伙伴加入",
	"vitality_changed": "精力变化",
	"work_restored": "完成量恢复",
}


static func display_name(kind: String) -> String:
	if NAMES.has(kind):
		return str(NAMES[kind])
	# Content labels (cards, tasks, statuses) still resolve through the text
	# override table; only unknown engine keys fall back to a readable word.
	var resolved := UiStyle.label(kind)
	return resolved if resolved != kind else "事件"


static func battle_result_text(data: Dictionary) -> String:
	if str(data.get("result", "")) == "won":
		return "战斗胜利"
	var reason := str(data.get("reason", ""))
	var reason_text := str(
		{
			"deadline_expired": "DDL 已到期",
			"vitality_depleted": "精力耗尽",
			"battle_lost": "战斗失败",
		}.get(reason, "")
	)
	return "战斗失败" if reason_text.is_empty() else "战斗失败 · " + reason_text
