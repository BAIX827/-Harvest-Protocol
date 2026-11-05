extends SceneTree
const View = preload("res://scripts/world/farm_view.gd")
const Codec = preload("res://scripts/persistence/save_codec.gd")
const Service = preload("res://scripts/persistence/save_service.gd")
const Limits = preload("res://scripts/persistence/ledger_limits.gd")
var checks: int = 0
var failures: int = 0

func _initialize() -> void:
	_run.call_deferred()

func _expect(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error("LEDGER LIMIT: " + message)

func _state(view: Control) -> String:
	return JSON.stringify(Codec.capture(view), "", true, true)

func _run() -> void:
	var view := View.new()
	var point := Vector2i(10, 8)
	for tool in [1, 2, 3]:
		view.tools.select_tool(tool)
		_expect(view.tools.use(point, Vector2(point) + Vector2.ONE * 0.5).ok, "Prepare real tilled, planted and watered land")
	view.simulation.clock.set_paused(false)
	for index in range(1000):
		if view.simulation.crops.is_mature(view.farm.plot_at(point).crop): break
		view.simulation.advance(0.5)
	view.tools.select_tool(4)
	_expect(view.tools.use(point, Vector2(point) + Vector2.ONE * 0.5).ok, "Naturally grown harvest available for a real sale rejection")
	view.simulation.clock.set_paused(true)
	view.economy.buy_modules({"tank_120": 1, "battery_60": 1, "pipe": 2})
	view.engineering.install("tank_120")
	view.engineering.install("battery_60")
	while view.farm.ledger.size() < Limits.MAX_ENTRIES - 1:
		view.economy.buy_modules({"pipe": 1})
		if view.farm.ledger.size() < Limits.MAX_ENTRIES - 1: view.economy.return_module("pipe", 1)
	_expect(view.farm.ledger.size() == Limits.MAX_ENTRIES - 1, "Immediately below count boundary")
	_expect(view.economy.buy_seeds("lettuce", 1).ok, "Last available transaction succeeds")
	_expect(view.farm.ledger.size() == Limits.MAX_ENTRIES, "Count includes opening entry")
	var before := _state(view)
	for action in [
		func(): return view.economy.buy_seeds("lettuce", 1),
		func(): return view.economy.buy_modules({"pipe": 1}),
		func(): return view.economy.sell_produce("lettuce", 1),
		func(): return view.economy.return_module("pipe", 1),
		func(): return view.economy.refill_can(),
		func(): return view.economy.charge_cost("maintenance", 1, "保养"),
		func(): return view.engineering.refill("tank"),
		func(): return view.engineering.refill("power")]:
		_expect(not action.call().ok and _state(view) == before, "Rejected trade preserves every captured field")
	var directory := "res://tmp/qa/ledger-limits-%d" % OS.get_process_id()
	var service := Service.new(directory.path_join("farm.json"))
	_expect(service.save(view).ok and service.save(view).ok, "At limit primary and backup remain saveable")
	_expect(service.read().ok and service.read(true).ok, "Both files fully validate")
	var saved_stats := view.economy.totals()
	var empty := View.new()
	Codec.apply(view, Codec.validate(Codec.capture(empty)))
	_expect(view.economy.totals().expenses == 0, "Loading invalidates cached accounting even with reused controller")
	_expect(service.load_into(view).ok and view.economy.totals() == saved_stats, "Restored accounting matches full previous history")
	# A storage-budget fixture only: never label synthetic bytes as normal trading.
	view.economy._ensure_summary()
	view.farm.ledger.pop_back()
	view.farm.next_transaction_id -= 1
	view.farm.ledger_generation += 1
	view.economy._ensure_summary()
	view.economy._summary_bytes = Limits.MAX_ENCODED_BYTES
	before = _state(view)
	_expect(not view.economy.buy_modules({"pipe": 1}).ok and _state(view) == before, "Byte budget blocks before mutation")
	_expect(not view.economy.charge_cost("maintenance", 1, "字".repeat(257)).ok and _state(view) == before, "Oversized description cannot create unsaveable state")
	empty.free()
	view.free()
	print("FIELDWORKS_LEDGER_LIMITS_%s %d checks" % ["OK" if failures == 0 else "FAILED", checks])
	quit(0 if failures == 0 else 1)
