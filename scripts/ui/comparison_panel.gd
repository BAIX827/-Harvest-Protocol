extends VBoxContainer
const Trial = preload("res://scripts/progression/comparison_trial.gd")
var crop_choice: OptionButton
var start_input: SpinBox
var stop_input: SpinBox
var run_button: Button
var result_label: RichTextLabel
var last_result: Dictionary = {}
var _session: Dictionary = {}

func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 12)
	var description := Label.new()
	description.text = "公平试验与重复挑战\n两座独立试验农场，只有 B 阈值不同；试验不写入你的农场。H 仍保持当前时间，可先按空格暂停。\n完成九目标后可继续挑战，也可随时试验。报告仅保留到本次程序关闭。"
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(description)
	var row := HBoxContainer.new()
	add_child(row)
	crop_choice = OptionButton.new()
	for id in Trial.Farm.SEED_ORDER:
		crop_choice.add_item(Trial.Farm.SEED_NAMES[id])
		crop_choice.set_item_metadata(crop_choice.item_count - 1, id)
	row.add_child(crop_choice)
	for text in ["B 启动 %", "B 停止 %"]:
		var label := Label.new()
		label.text = text
		row.add_child(label)
		var input := SpinBox.new()
		input.min_value = 0
		input.max_value = 60
		input.step = 0.5
		input.value = 25 if start_input == null else 35
		input.custom_minimum_size.x = 110
		row.add_child(input)
		if start_input == null: start_input = input
		else: stop_input = input
	run_button = Button.new()
	run_button.text = "运行同条件 24 小时试验 / 重试挑战"
	run_button.focus_mode = Control.FOCUS_NONE
	run_button.pressed.connect(_run)
	add_child(run_button)
	result_label = RichTextLabel.new()
	result_label.custom_minimum_size = Vector2(600, 560)
	result_label.fit_content = true
	result_label.scroll_active = false
	result_label.add_theme_font_size_override("normal_font_size", 18)
	result_label.text = "A 使用 25% / 35% 基准。先选择作物和 B 阈值，再运行。\n挑战一：24 小时用水 ≤200 L，至少收获 4 份。\n挑战二：适宜水分地块时间 ≥60%，至少收获 4 份。\n未达成时可改阈值重试，所有结果来自实际模拟。"
	add_child(result_label)

func _run() -> void:
	_session = Trial.begin(str(crop_choice.get_item_metadata(crop_choice.selected)), start_input.value, stop_input.value)
	last_result = {}
	if not _session.ok:
		result_label.text = _session.message
		_session = {}
		return
	run_button.disabled = true
	crop_choice.disabled = true
	start_input.editable = false
	stop_input.editable = false
	result_label.text = "正在运行相同条件的两组模拟；关闭面板会暂缓试验，返回后继续。"

func _process(_delta: float) -> void:
	if _session.is_empty() or not is_visible_in_tree(): return
	var complete := Trial.advance_trial(_session)
	run_button.text = "试验进度 %d / 288" % _session.steps
	if not complete: return
	last_result = Trial.finish(_session)
	_session = {}
	result_label.text = Trial.describe(last_result)
	run_button.disabled = false
	run_button.text = "运行同条件 24 小时试验 / 重试挑战"
	crop_choice.disabled = false
	start_input.editable = true
	stop_input.editable = true
