extends SceneTree
const Service = preload("res://scripts/persistence/save_service.gd")
const Preferences = preload("res://scripts/persistence/user_preferences.gd")
const Codec = preload("res://scripts/persistence/save_codec.gd")
var checks: int = 0
var failures: int = 0
var directory: String
var capture_dir: String = ""

class RefusePromotion extends Service:
	func _promote_file(from_path: String, to_path: String) -> Error:
		return ERR_CANT_CREATE if to_path == path else super._promote_file(from_path, to_path)

func _initialize() -> void:
	_run.call_deferred()

func _expect(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error("RECOVERY: " + message)

func _new_app(slot: String) -> Control:
	var app := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	app.set_meta("save_path", slot)
	root.add_child(app)
	app.farm_view.simulation.clock.set_paused(true)
	await process_frame
	await process_frame
	return app

func _click(button: Control) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = button.get_global_transform_with_canvas() * (button.size / 2)
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)
	await process_frame
	await process_frame

func _capture(app: Control, name: String) -> void:
	if capture_dir.is_empty() or DisplayServer.get_name() == "headless": return
	for window_size in [Vector2i(1440, 900), Vector2i(1152, 720)]:
		root.size = window_size
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		_expect(root.get_texture().get_image().save_png(capture_dir.path_join("%s-%dx%d.png" % [name, window_size.x, window_size.y])) == OK, "Native capture " + name)

func _run() -> void:
	directory = ProjectSettings.globalize_path("res://tmp/qa/recovery-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(directory)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-dir="): capture_dir = argument.trim_prefix("--capture-dir=")
	if not capture_dir.is_empty(): DirAccess.make_dir_recursive_absolute(capture_dir)
	var slot := directory.path_join("manual.json")
	var app: Control = await _new_app(slot)
	var view: Control = app.farm_view
	_expect(app._save_game().ok, "Manual save succeeds")
	var manual_bytes := FileAccess.get_file_as_bytes(slot)
	view.economy.buy_seeds("lettuce", 1)
	var recovery_state := JSON.stringify(Codec.capture(view), "", true, true)
	app._recovery_seconds = 119.0
	app._process(2.0)
	_expect(app.recovery_service.read().ok and app._dirty, "Timer saves dirty progress independently without marking manual saved")
	_expect(FileAccess.get_file_as_bytes(slot) == manual_bytes, "Timer leaves manual bytes untouched")
	view.economy.buy_seeds("carrot", 1)
	app._request_recovery()
	_expect(app.load_dialog.visible and app._pending_action == "recovery", "Recovery always asks before replacement")
	app._cancel_dialog()
	_expect(JSON.stringify(Codec.capture(view), "", true, true) != recovery_state, "Cancel retains current progress")
	app._request_recovery()
	app._confirm_load()
	_expect(JSON.stringify(Codec.capture(view), "", true, true) == recovery_state and app._loaded_recovery and app._dirty, "Confirmed recovery restores exact snapshot and requires explicit F5")
	_expect(FileAccess.get_file_as_bytes(slot) == manual_bytes, "Recovery read does not promote into manual slot")
	_expect(app._save_recovery().ok, "Second checkpoint creates own valid backup")
	var good := FileAccess.get_file_as_bytes(app.recovery_service.path)
	view.economy.buy_seeds("tomato", 1)
	var normal_service: RefCounted = app.recovery_service
	app.recovery_service = RefusePromotion.new(normal_service.path)
	_expect(not app._save_recovery().ok and FileAccess.get_file_as_bytes(normal_service.path) == good and app.recovery_status.text.contains("失败"), "Checkpoint write failure preserves previous file and is visible")
	app.recovery_service = normal_service
	var output := FileAccess.open(normal_service.path, FileAccess.WRITE)
	output.store_string("corrupt")
	output.close()
	app._request_recovery()
	_expect(app._pending_backup and app.load_dialog.visible, "Corrupt recovery primary offers validated recovery backup")
	app._confirm_load()
	_expect(app._loaded_recovery and JSON.stringify(Codec.capture(view), "", true, true) == recovery_state, "Recovery backup restores exact checkpoint")
	var wrapper: Dictionary = normal_service.envelope(Codec.capture(view))
	wrapper.engine = "incompatible"
	output = FileAccess.open(normal_service.path, FileAccess.WRITE)
	output.store_string(JSON.stringify(wrapper))
	output.close()
	_expect(not normal_service.read().ok, "Recovery uses same engine/config checks as manual")
	view.set_zoom(1)
	view.toggle_sound()
	_expect(app.preferences.read().zoom == 1 and app.preferences.read().sound, "View and audio preferences persist separately")
	app._request_new_farm()
	_expect(app.new_farm_dialog.visible, "New farm has explicit confirmation")
	app._cancel_dialog()
	app._request_new_farm()
	app._confirm_new_farm()
	_expect(view.farm.cash == 600 and view.farm.ledger.size() == 1 and view.zoom_level == 1 and view.action_audio.enabled, "New farm resets progress and retains preferences")
	_expect(FileAccess.get_file_as_bytes(slot) == manual_bytes, "New farm does not delete or overwrite saved file")
	app.queue_free()
	await process_frame
	app = await _new_app(slot)
	_expect(app.farm_view.zoom_level == 1 and app.farm_view.action_audio.enabled, "New application reads stored preferences")
	var bad_preferences := Preferences.new(directory.path_join("blocked"))
	DirAccess.make_dir_recursive_absolute(bad_preferences.path)
	_expect(not bad_preferences.save(1, true).ok, "Preferences failure returns explicit error")
	app.farm_view.set_zoom(2)
	await _capture(app, "farm")
	app._open_tutorial(2)
	app.tutorial_panel.comparison_panel.start_input.value = 22
	app.tutorial_panel.comparison_panel.stop_input.value = 30
	await process_frame
	var before := JSON.stringify(Codec.capture(app.farm_view), "", true, true)
	await _click(app.tutorial_panel.comparison_panel.run_button)
	var trial_panel: Control = app.tutorial_panel.comparison_panel
	app.tutorial_panel.close_panel()
	var trial_steps: int = trial_panel._session.steps
	await process_frame
	_expect(trial_panel._session.steps == trial_steps and trial_panel.last_result.is_empty(), "Hidden incomplete trial pauses without awarding success")
	app._open_tutorial(2)
	for index in range(200):
		if app.tutorial_panel.comparison_panel.last_result.get("ok", false): break
		await process_frame
	_expect(app.tutorial_panel.comparison_panel.last_result.get("ok", false), "Trial runs through actual button input")
	_expect(JSON.stringify(Codec.capture(app.farm_view), "", true, true) == before, "UI trial leaves paused farm unchanged")
	await _capture(app, "comparison")
	app.tutorial_panel.close_panel()
	var field := Vector2i(7, 12)
	for tool in [1, 2, 3]:
		app.farm_view.tools.select_tool(tool)
		_expect(app.farm_view.tools.use(field, app.farm_view.player.position).ok, "First-cycle legal tool input for spatial guidance")
	app.farm_view.simulation.clock.set_paused(false)
	for index in range(1000):
		if app.farm_view.simulation.crops.is_mature(app.farm_view.farm.plot_at(field).crop): break
		app.farm_view.simulation.advance(0.5)
	app.farm_view.simulation.clock.set_paused(true)
	app.farm_view.tools.select_tool(4)
	_expect(app.farm_view.tools.use(field, app.farm_view.player.position).ok, "Actual harvest advances first route")
	app.farm_view.economy.sell_produce("lettuce", 1)
	app.farm_view.economy.buy_seeds("lettuce", 1)
	before = JSON.stringify(Codec.capture(app.farm_view), "", true, true)
	var guide: Dictionary = app.farm_view.tutorial.spatial_target()
	_expect(guide.coverage and app.farm_view.simulation.irrigation.COVERAGE.has_point(guide.cell), "Engineering goal maps to actual irrigation coverage")
	_expect(JSON.stringify(Codec.capture(app.farm_view), "", true, true) == before, "Computing map guidance does not operate or move player")
	app.farm_view.tools.select_tool(1)
	_expect(not app.farm_view.tools.use(guide.cell, app.farm_view.player.position).ok, "Highlighted distant land still rejects remote operation")
	app._open_workbench()
	app.workbench_panel.close_workbench()
	_expect(app._feedback_label.text.contains("工程覆盖区"), "Returning from panel gives local action guidance")
	await _capture(app, "engineering-target")
	app._request_recovery()
	await _capture(app, "recovery")
	app._cancel_dialog()
	app.queue_free()
	await process_frame
	var auto_slot := directory.path_join("auto-only.json")
	app = await _new_app(auto_slot)
	_expect(app._save_recovery().ok, "Recovery can exist before first manual save")
	app.queue_free()
	await process_frame
	app = await _new_app(auto_slot)
	_expect(app.farm_view.simulation.clock.paused and app.save_status.text.contains("自动恢复点") and not app.recovery_button.disabled, "Startup discovers auto-only progress without loading or overwriting")
	app.queue_free()
	await process_frame
	print("FIELDWORKS_RECOVERY_%s %d checks" % ["OK" if failures == 0 else "FAILED", checks])
	quit(0 if failures == 0 else 1)
