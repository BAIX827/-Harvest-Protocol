extends SceneTree
## Same fixture and loops before/after; timings are local, not hardware promises.
const View = preload("res://scripts/world/farm_view.gd")
const Codec = preload("res://scripts/persistence/save_codec.gd")
const Service = preload("res://scripts/persistence/save_service.gd")
var label: String = "current"
var directory: String = "res://tmp/qa/optimization-implementation"

func _initialize() -> void:
	_run.call_deferred()

func _time(action: Callable, repeats: int = 30) -> float:
	var start := Time.get_ticks_usec()
	for index in range(repeats): action.call()
	return float(Time.get_ticks_usec() - start) / repeats

func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--bench-label="): label = argument.trim_prefix("--bench-label=")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var app := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	app.set_meta("save_path", directory.path_join("benchmark-manual.json"))
	root.add_child(app)
	app.farm_view.simulation.clock.set_paused(true)
	await process_frame
	var result := {"label": label, "engine": Engine.get_version_info().string, "display": DisplayServer.get_name(), "os": OS.get_name(), "cpu": OS.get_processor_name(), "fixture": "production buy/return, 30 function repetitions; fixed 5-minute steps; isolated slots", "cases": []}
	for trades in [0, 5000]:
		for panel in app._panels().values():
			if panel.visible:
				if panel.has_method("close_panel"): panel.close_panel()
				elif panel.has_method("close_market"): panel.close_market()
				else: panel.close_workbench()
		var fixture := View.new()
		fixture.simulation.clock.set_paused(true)
		for index in range(trades):
			fixture.economy.buy_modules({"pipe": 1})
			fixture.economy.return_module("pipe", 1)
		var snapshot := Codec.validate(Codec.capture(fixture))
		assert(snapshot.ok)
		Codec.apply(app.farm_view, snapshot)
		var view: Control = app.farm_view
		var row := {"ledger": view.farm.ledger.size()}
		row.rows_us = _time(view.tutorial.rows)
		row.totals_us = _time(view.economy.totals)
		row.guidance_us = _time(app._refresh_guidance)
		row.hidden_panels_us = _time(func() -> void:
			app.tutorial_panel._refresh()
			app.automation_panel._refresh()
			app.sensor_panel._refresh()
			app.lab_panel._refresh())
		var service := Service.new(directory.path_join("benchmark-%d.json" % trades))
		var start := Time.get_ticks_usec()
		var saved := service.save(view)
		row.save_us = Time.get_ticks_usec() - start
		row.save_ok = saved.ok
		row.bytes = FileAccess.get_file_as_bytes(service.path).size()
		start = Time.get_ticks_usec()
		row.read_ok = service.read().ok
		row.read_us = Time.get_ticks_usec() - start
		row.simulation = []
		for speed in [1, 12]:
			for minute in [480, 720]:
				Codec.apply(view, snapshot)
				view.simulation.clock.set_paused(false)
				view.simulation.clock.set_speed(speed)
				if minute == 720: view.simulation.advance(24.0 / speed)
				var begin := Time.get_ticks_usec()
				for index in range(30): view.simulation.advance(0.5 / speed)
				row.simulation.append({"speed": speed, "weather": "rain" if minute == 720 else "clear", "advance_step_us": float(Time.get_ticks_usec() - begin) / 30})
		view.simulation.clock.set_paused(true)
		if DisplayServer.get_name() != "headless":
			row.native_frames = []
			for panel in ["farm", "E", "T", "H"]:
				for value in app._panels().values(): value.hide()
				if panel != "farm": app._navigate_panel(panel)
				await process_frame
				var samples: Array = []
				for index in range(30):
					var begin := Time.get_ticks_usec()
					await process_frame
					samples.append(Time.get_ticks_usec() - begin)
				samples.sort()
				row.native_frames.append({"panel": panel, "p50_us": samples[15], "p95_us": samples[28]})
		result.cases.append(row)
		fixture.free()
	var output := FileAccess.open(directory.path_join("performance-%s-%s.json" % [label, DisplayServer.get_name()]), FileAccess.WRITE)
	output.store_string(JSON.stringify(result, "\t"))
	output.close()
	print("FIELDWORKS_BENCHMARK_OK " + JSON.stringify(result))
	app.queue_free()
	await process_frame
	quit()
