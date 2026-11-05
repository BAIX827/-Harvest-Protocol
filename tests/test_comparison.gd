extends SceneTree
const Trial = preload("res://scripts/progression/comparison_trial.gd")
const View = preload("res://scripts/world/farm_view.gd")
const Codec = preload("res://scripts/persistence/save_codec.gd")
var checks: int = 0
var failures: int = 0

func _initialize() -> void:
	_run.call_deferred()

func _expect(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error("COMPARISON: " + message)

func _run() -> void:
	var view := View.new()
	var before := JSON.stringify(Codec.capture(view), "", true, true)
	var equal := Trial.run("lettuce", 25.0, 35.0)
	_expect(equal.ok and equal.same_initial and equal.same_weather and equal.same_sensor_rng, "Initial and final environmental randomness matches")
	_expect(equal.a == equal.b, "Identical thresholds yield identical all measured results")
	_expect(equal.minutes == 1440 and equal.a.harvest > 0 and equal.a.liters > 0, "Production growth, harvest and real irrigation executed")
	var extreme := Trial.run("lettuce", 59.0, 60.0)
	_expect(extreme.ok and extreme.a != extreme.b, "Changed thresholds can change physical outcomes")
	_expect(not extreme.challenges[0].done or not extreme.challenges[1].done, "Poor setting can fail a real challenge")
	_expect(Trial.run("lettuce", 25.0, 35.0) == equal, "Repeated trial is reproducible, even after different trial")
	var session := Trial.begin("lettuce", 25.0, 35.0)
	Trial.advance_trial(session, 4)
	_expect(not Trial.finish(session).ok, "Partial run cannot award result")
	while not Trial.advance_trial(session, 11): pass
	_expect(Trial.finish(session) == equal, "Incremental UI steps match full simulation exactly")
	for crop in Trial.Farm.SEED_ORDER:
		var result := Trial.run(crop, 22.0, 30.0)
		_expect(result.same_initial and result.same_weather and result.same_sensor_rng, "Fair conditions for " + crop)
		for row in [result.a, result.b]:
			_expect(row.liters >= 0 and row.liters <= 300.000001 and row.wh >= 0 and row.wh <= 180.000001, "Only installed initial resources consumed")
			_expect(row.harvest >= 0 and row.harvest <= 6 and row.optimal_percent >= 0 and row.optimal_percent <= 100, "Bounded actual harvest and plot-time accounting")
	for pair in [[35, 25], [25, 25], [-1, 35], [25, 61]]:
		_expect(not Trial.run("lettuce", pair[0], pair[1]).ok, "Invalid threshold rejected")
	_expect(not Trial.run("unknown", 25, 35).ok, "Unknown crop rejected")
	_expect(JSON.stringify(Codec.capture(view), "", true, true) == before, "Farm, resources, clock and both RNG states untouched")
	print("COMPARISON_SAMPLE " + Trial.describe(equal))
	view.free()
	print("FIELDWORKS_COMPARISON_%s %d checks" % ["OK" if failures == 0 else "FAILED", checks])
	quit(0 if failures == 0 else 1)
