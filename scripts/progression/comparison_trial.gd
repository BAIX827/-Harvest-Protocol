extends RefCounted
## Two isolated farms, same production models, setup, seeds, clock and duration.
const Farm = preload("res://scripts/simulation/farm_state.gd")
const Simulation = preload("res://scripts/simulation/farm_simulation.gd")
const Economy = preload("res://scripts/simulation/economy_model.gd")
const Tools = preload("res://scripts/world/tool_controller.gd")
const Engineering = preload("res://scripts/engineering/engineering_controller.gd")
const Sensor = preload("res://scripts/engineering/sensor_controller.gd")
const Network = preload("res://scripts/engineering/irrigation_network.gd")
const MINUTES: int = 1440

static func _scenario(crop: String, start: float, stop: float) -> Dictionary:
	var farm := Farm.new()
	var sim := Simulation.new(farm)
	var economy := Economy.new(farm, sim.clock)
	var tools := Tools.new(farm, economy)
	var equipment := Engineering.new(economy, sim.irrigation)
	var sensor := Sensor.new(economy, sim.sensor)
	economy.buy_modules({"tank_300": 1, "pump_eco": 1, "battery_180": 1, "pipe": 5, "sensor_basic": 1, "controller_basic": 1})
	for id in ["tank_300", "pump_eco", "battery_180"]: equipment.install(id)
	for point in Network.STARTER_ROUTE: equipment.pipe(point)
	equipment.refill("tank")
	equipment.refill("power")
	tools.selected_seed = crop
	for y in range(Network.COVERAGE.position.y, Network.COVERAGE.end.y):
		for x in range(Network.COVERAGE.position.x, Network.COVERAGE.end.x):
			var point := Vector2i(x, y)
			for tool in [Tools.Tool.HOE, Tools.Tool.SOW]:
				tools.select_tool(tool)
				tools.use(point, Vector2(point) + Vector2.ONE * 0.5)
	sensor.install()
	sensor.calibrate(18.0) # Same reference point and noise draw for both farms.
	sim.automation.install()
	for edge in [["sensor", "decision"], ["decision", "pump"]]: sim.automation.set_connection(edge[0], 0, edge[1], 0, true)
	sim.automation.set_thresholds(start, stop)
	sim.automation.set_mode("auto")
	return {"farm": farm, "sim": sim, "economy": economy, "tools": tools,
		"optimal_plot_minutes": 0, "pump_starts": 0, "previous_output": false,
		"initial_weather": sim.weather.export_state(), "initial_sensor_rng": farm.sensor.rng_state,
		"initial_plots": farm.plots.duplicate(true), "setup_cost": 600 - farm.cash}

static func begin(crop: String, start: Variant, stop: Variant) -> Dictionary:
	if crop not in Farm.SEED_ORDER or not Simulation.Automation.valid_thresholds(start, stop):
		return {"ok": false, "message": "请选择作物，并满足 0 ≤ 启动值 < 停止值 ≤60%。"}
	var a := _scenario(crop, 25.0, 35.0)
	var b := _scenario(crop, float(start), float(stop))
	var definition := Farm.CropCatalog.definition(crop)
	var same_initial: bool = a.initial_weather == b.initial_weather and a.initial_sensor_rng == b.initial_sensor_rng and a.initial_plots == b.initial_plots and a.setup_cost == b.setup_cost
	return {"ok": true, "crop": crop, "a": a, "b": b, "definition": definition, "same_initial": same_initial, "steps": 0}

static func advance_trial(session: Dictionary, steps: int = 4) -> bool:
	for index in range(mini(steps, MINUTES / 5 - int(session.steps))):
		for scenario in [session.a, session.b]:
			var water_before: float = scenario.farm.engineering.delivered_l
			scenario.sim.advance(0.5)
			var supplied: bool = scenario.farm.engineering.delivered_l > water_before
			if supplied and not scenario.previous_output: scenario.pump_starts += 1
			scenario.previous_output = supplied
			for y in range(Network.COVERAGE.position.y, Network.COVERAGE.end.y):
				for x in range(Network.COVERAGE.position.x, Network.COVERAGE.end.x):
					var moisture: float = scenario.farm.plot_at(Vector2i(x, y)).moisture
					if moisture >= session.definition.optimal_min and moisture <= session.definition.optimal_max: scenario.optimal_plot_minutes += 5
		session.steps += 1
	return session.steps == MINUTES / 5

static func finish(session: Dictionary) -> Dictionary:
	if session.steps != MINUTES / 5: return {"ok": false, "message": "试验尚未完成，不能授予挑战结果。"}
	var crop: String = session.crop
	var rows: Array = []
	for scenario in [session.a, session.b]:
		scenario.tools.select_tool(Tools.Tool.HARVEST)
		for y in range(Network.COVERAGE.position.y, Network.COVERAGE.end.y):
			for x in range(Network.COVERAGE.position.x, Network.COVERAGE.end.x):
				var point := Vector2i(x, y)
				if scenario.sim.crops.is_mature(scenario.farm.plot_at(point).crop): scenario.tools.use(point, Vector2(point) + Vector2.ONE * 0.5)
		rows.append({"start": scenario.farm.automation.start, "stop": scenario.farm.automation.stop,
			"liters": scenario.farm.engineering.delivered_l, "wh": scenario.farm.engineering.used_wh,
			"harvest": scenario.farm.produce_stock[crop], "sale_value": scenario.economy.sale_value(),
			"optimal_percent": float(scenario.optimal_plot_minutes) * 100.0 / (MINUTES * 6),
			"setup_cost": scenario.setup_cost, "pump_starts": scenario.pump_starts,
			"manual_water_actions": scenario.farm.journey.manual.water,
			"weather_end": scenario.sim.weather.export_state(), "sensor_rng_end": scenario.farm.sensor.rng_state})
	var candidate: Dictionary = rows[1]
	return {"ok": true, "crop": crop, "minutes": MINUTES, "initial_moisture": 18.0, "same_initial": session.same_initial,
		"same_weather": rows[0].weather_end == rows[1].weather_end, "same_sensor_rng": rows[0].sensor_rng_end == rows[1].sensor_rng_end,
		"a": rows[0], "b": candidate,
		"challenges": [
			{"title": "限水保产", "goal": "24 小时内用水 ≤200 L，收获至少 4 份", "done": candidate.liters <= 200.0 and candidate.harvest >= 4},
			{"title": "稳定照料", "goal": "适宜水分地块时间 ≥60%，收获至少 4 份", "done": candidate.optimal_percent >= 60.0 and candidate.harvest >= 4}]}

static func run(crop: String, start: Variant, stop: Variant) -> Dictionary:
	var session := begin(crop, start, stop)
	if not session.ok: return session
	advance_trial(session, MINUTES / 5)
	return finish(session)

static func describe(result: Dictionary) -> String:
	if not result.get("ok", false): return result.message
	var lines := PackedStringArray(["同条件 24 小时 · %s ×6 · 起始水分 18%%" % Farm.SEED_NAMES[result.crop],
		"300 L 水箱 / 节能泵 / 180 Wh 电池；同一天气、探头噪声与单点校准。无中途补水充电。",
		"适宜比例按每 5 分钟的真实水分累计地块时间；收获在试验末使用真实收获工具。\n"])
	for id in ["a", "b"]:
		var row: Dictionary = result[id]
		lines.append("%s · %.1f%% 启动 / %.1f%% 停止\n适宜比例 %.1f%% · 收获 %d 份（售价合计 %d 币）\n用水 %.2f L · 耗电 %.2f Wh · 连续出水 %d 段（每5分钟统计）\n设备与初次水电 %d 币 · 运行中人工浇水 %d 次\n" % ["A 基准" if id == "a" else "B 你的方案", row.start, row.stop, row.optimal_percent, row.harvest, row.sale_value, row.liters, row.wh, row.pump_starts, row.setup_cost, row.manual_water_actions])
	lines.append("重复挑战 · 按 B 实测判定（不发放正式农场资源）")
	for challenge in result.challenges: lines.append("%s %s：%s" % ["✓ 达成" if challenge.done else "○ 未达成", challenge.title, challenge.goal])
	lines.append("\n这是固定场景的阈值比较，不证明所有天气下更省水；未计人的现实操作时长。报告仅本次会话保留，重启后可按相同条件重跑。")
	return "\n".join(lines)
