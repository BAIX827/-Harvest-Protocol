extends RefCounted
## Independent presentation preferences; never embedded in farm-v6.
var path: String

func _init(file_path: String = "user://preferences.cfg") -> void:
	path = ProjectSettings.globalize_path(file_path)

func read() -> Dictionary:
	var config := ConfigFile.new()
	var code := config.load(path)
	if code == ERR_FILE_NOT_FOUND: return {"ok": true, "zoom": 2, "sound": false}
	if code != OK: return {"ok": false, "zoom": 2, "sound": false, "message": "偏好文件无法读取，使用默认设置。"}
	var zoom: Variant = config.get_value("view", "zoom", 2)
	var sound: Variant = config.get_value("audio", "enabled", false)
	if not zoom is int or zoom not in [1, 2] or not sound is bool:
		return {"ok": false, "zoom": 2, "sound": false, "message": "偏好值无效，使用默认设置。"}
	return {"ok": true, "zoom": zoom, "sound": sound}

func save(zoom: int, sound: bool) -> Dictionary:
	if zoom not in [1, 2]: return {"ok": false, "message": "视角设置无效。"}
	var code := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if code != OK: return {"ok": false, "message": "无法创建偏好目录：" + error_string(code)}
	var config := ConfigFile.new()
	config.set_value("view", "zoom", zoom)
	config.set_value("audio", "enabled", sound)
	var temporary := path + ".tmp-%d" % OS.get_process_id()
	code = config.save(temporary)
	if code == OK:
		var verified := ConfigFile.new()
		code = verified.load(temporary)
		if code == OK and (verified.get_value("view", "zoom") != zoom or verified.get_value("audio", "enabled") != sound): code = ERR_INVALID_DATA
	if code == OK: code = DirAccess.rename_absolute(temporary, path)
	if code != OK:
		if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
		return {"ok": false, "message": "偏好保存失败，旧设置保留：" + error_string(code)}
	return {"ok": true}
