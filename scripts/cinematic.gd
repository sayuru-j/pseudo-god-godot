extends Node

const AviWriter = preload("res://scripts/avi_writer.gd")
const Mp4Encoder = preload("res://scripts/mp4_encoder.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]
const FPS := [24, 30, 60]
const TAKE_SPEEDS := [1.0, 10.0, 60.0, 120.0, 240.0]
const PART_LIMIT := 1250000000

var active := false
var game: Node
var _take_type: OptionButton
var _resolution: OptionButton
var _fps: OptionButton
var _rate: OptionButton
var _seconds: SpinBox
var _from_day: SpinBox
var _to_day: SpinBox
var _range: CheckButton
var _has_range := false
var _stopped := false
var _frame := 0
var _part := 0
var _writer: RefCounted
var _capture: AudioEffectCapture
var _audio_slot := -1
var _samples := PackedVector2Array()
var _sample_offset := 0
var _audio_skip_samples := 0
var _view: SubViewport
var _camera: Camera3D
var _ffmpeg := ""
var _recordings: Array[Dictionary] = []
var _capture_tag := ""
var _capture_path := ""
var _output_path := ""
var _record_error := false
var _recording := false
var _controls: CanvasLayer
var _record_stats: Label
var _stop_button: Button
var _record_fps := 0
var _record_extent := Vector2i.ZERO
var _record_rate := 1.0
var _record_target := ""


func setup(host: Node) -> void:
	game = host


func toggle_controls() -> void:
	if _recording and is_instance_valid(_controls):
		_controls.visible = not _controls.visible


func _show_recording_controls(path: String, extent: Vector2i, fps: int, rate: float) -> void:
	_recording = true
	_record_target = path.get_file()
	_record_extent = extent
	_record_fps = fps
	_record_rate = rate
	_controls = CanvasLayer.new()
	_controls.layer = 100
	add_child(_controls)
	var root := Control.new()
	root.theme = game.ui.theme
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_controls.add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var content: VBoxContainer = game.ui.column(8)
	content.custom_minimum_size.x = 270
	content.add_child(game.ui.label("Recording", 25))
	_record_stats = game.ui.label("", 18)
	content.add_child(_record_stats)
	_stop_button = game.ui.button("Stop Recording", stop)
	content.add_child(_stop_button)
	content.add_child(game.ui.button("Hide (R)", toggle_controls))
	game.ui.dock(root, game.ui.panel(content, 14), Control.PRESET_TOP_RIGHT, 18, 18)
	_update_recording_stats()


func _update_recording_stats() -> void:
	if not _recording or not is_instance_valid(_record_stats):
		return
	var elapsed := float(_frame) / maxf(1, _record_fps)
	_record_stats.text = "%s\n%02d:%02d  ·  %d frames  ·  Part %d\n%d × %d  ·  %d fps  ·  %.1f× speed" % [
		_record_target, floori(elapsed / 60.0), floori(fmod(elapsed, 60.0)), _frame, maxi(1, _part),
		_record_extent.x, _record_extent.y, _record_fps, _record_rate]


func _process(_dt: float) -> void:
	_update_recording_stats()


func _hide_recording_controls() -> void:
	_recording = false
	if is_instance_valid(_controls):
		_controls.queue_free()
	_controls = null
	_record_stats = null
	_stop_button = null


func open() -> void:
	if OS.has_feature("web"):
		game.notice("Recording is available in the desktop version.")
		return
	if active:
		return
	var content: VBoxContainer = game.make_modal("recorder", "Cinematic Recorder", 430)
	if game.mode != "menu":
		game.hud.hide()
	_take_type = game.ui.option(["Still (PNG)", "Scene Only (MP4)", "Full Game (MP4)"], 0, _sync_choices)
	_resolution = game.ui.option(["720p", "1080p", "1440p", "2160p"], 1, Callable())
	_fps = game.ui.option(["24 fps", "30 fps", "60 fps"], 1, Callable())
	_rate = game.ui.option(["1×", "10×", "60×", "120×", "240×"], 0 if game.mode == "manual" else 4, Callable())
	_seconds = game.ui.spin(1, 3600, 15)
	_from_day = game.ui.spin(1, 365, 1)
	_to_day = game.ui.spin(1, 365, 2)
	_range = CheckButton.new()
	_range.text = "Record a day range"
	_range.toggled.connect(func(_enabled: bool): _sync_choices())
	_has_range = game.mode in ["story", "adventure"]
	_range.visible = _has_range
	_add_field(content, "Capture", _take_type)
	_add_field(content, "Resolution", _resolution)
	_add_field(content, "Frame rate", _fps)
	_add_field(content, "Simulation speed", _rate)
	content.add_child(_range)
	_add_field(content, "Duration (seconds)", _seconds)
	_add_field(content, "First day", _from_day)
	_add_field(content, "Last day (inclusive)", _to_day)
	content.add_child(game._menu_option("Choose Output…", _choose_output))
	content.add_child(game._menu_option("Back", _close))
	_sync_choices()


func _add_field(content: VBoxContainer, title: String, field: Control) -> void:
	var row: HBoxContainer = game.ui.row()
	var name_label: Label = game.ui.label(title, 19)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	row.add_child(field)
	content.add_child(row)


func _sync_choices(_index := 0) -> void:
	var video := _take_type.selected != 0
	var ranged := video and _has_range and _range.button_pressed
	_range.visible = video and _has_range
	_fps.get_parent().visible = video
	_rate.get_parent().visible = video
	_seconds.get_parent().visible = video and not ranged
	_from_day.get_parent().visible = ranged
	_to_day.get_parent().visible = ranged


func _close() -> void:
	if game.genesis_pending: game._show_genesis(false)
	elif game.mode == "menu": game._title_menu()
	else: game.close_modal()


func _choose_output() -> void:
	if DisplayServer.get_name() == "headless":
		game.notice("Recording requires a graphical Godot session.")
		return
	if _range.visible and _range.button_pressed and _to_day.value < _from_day.value:
		game.notice("The last day must be on or after the first day.")
		return
	var still := _take_type.selected == 0
	if not still:
		_ffmpeg = Mp4Encoder.find_ffmpeg()
		if _ffmpeg.is_empty():
			game.notice("MP4 recording needs FFmpeg with H.264 and AAC. Install it on PATH or set FFMPEG_PATH.", 10.0)
			return
	var suffix := "png" if still else "mp4"
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	game.select_file("Save recording", FileDialog.FILE_MODE_SAVE_FILE, "*.%s" % suffix, func(path: String):
		_capture_take(path, _take_type.selected, SIZES[_resolution.selected], FPS[_fps.selected], TAKE_SPEEDS[_rate.selected], int(_seconds.value), int(_from_day.value) if _range.visible and _range.button_pressed else 0, int(_to_day.value)), "pseudo-god-%s.%s" % [stamp, suffix])


func _capture_take(path: String, kind: int, extent: Vector2i, fps: int, rate: float, seconds: int, from_day: int, to_day: int) -> void:
	if kind > 0 and game.mode not in ["menu", "manual", "story", "adventure"]:
		return
	active = true
	_stopped = false
	_frame = 0
	_part = 0
	_recordings.clear()
	_record_error = false
	_capture_tag = str(Time.get_ticks_usec())
	var prior_pause: bool = game.time_paused
	var view_state := {"zoom": game.island.zoom, "heading": game.island.heading, "pitch": game.island.pitch, "focus": game.island.focus, "follow": game.island.follow, "orbit": game.island.orbit}
	var full := kind == 2
	game.close_modal()
	if from_day > 1 and game.genesis_pending:
		game._show_genesis(false)
		while game.genesis_pending and not _stopped:
			await get_tree().process_frame
		if _stopped:
			active = false
			open()
			return
	if from_day > 0 and not game.genesis_pending:
		game.start_session(game.launch, true)
		game.seek_to((from_day - 1) * 24.0)
	if game.mode == "menu" and full:
		game._title_menu()
	elif game.genesis_pending:
		game._show_genesis(false)
	game.layer.visible = full or game.genesis_pending
	if not full:
		_prepare_view(extent)
	if kind == 0:
		await RenderingServer.frame_post_draw
		var still := _image(false)
		var error := still.save_png(path) if still else ERR_CANT_CREATE
		game.notice("Saved %s" % path.get_file() if error == OK else "Could not save the still.")
	else:
		await _record(path, full, extent, fps, rate, seconds, to_day if from_day > 0 else 0)
	game.layer.visible = true
	if _view != null:
		_view.queue_free()
		_view = null
		_camera = null
	for key in view_state:
		game.island.set(key, view_state[key])
	game.time_paused = true if from_day > 0 else prior_pause
	active = false
	open()
	if _frame > 0 and not _record_error:
		game.notice("Saved %d frames in %d MP4 part%s." % [_frame, _part, "" if _part == 1 else "s"])
	elif _stopped and _frame == 0 and not _record_error:
		game.notice("Recording stopped before the first frame.")


func _prepare_view(extent: Vector2i) -> void:
	_view = SubViewport.new()
	_view.size = extent
	_view.world_3d = game.get_viewport().world_3d
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.msaa_3d = Viewport.MSAA_2X
	add_child(_view)
	_camera = Camera3D.new()
	_view.add_child(_camera)
	_camera.current = true
	_copy_camera()


func _copy_camera() -> void:
	if _camera == null:
		return
	var source: Camera3D = game.island.camera
	_camera.global_transform = source.global_transform
	_camera.fov = source.fov
	_camera.near = source.near
	_camera.far = source.far


func _image(full: bool) -> Image:
	var viewport: Viewport = game.get_viewport() if full else _view
	return viewport.get_texture().get_image()


func _record(path: String, full: bool, extent: Vector2i, fps: int, rate: float, seconds: int, to_day: int) -> void:
	_show_recording_controls(path, extent, fps, rate)
	var sample_rate := roundi(AudioServer.get_mix_rate()) if full else 0
	if full:
		_capture = AudioEffectCapture.new()
		_capture.buffer_length = 10.0
		_audio_slot = AudioServer.get_bus_effect_count(0)
		AudioServer.add_bus_effect(0, _capture)
	_samples.clear()
	_sample_offset = 0
	_audio_skip_samples = 0
	var end_hour := to_day * 24.0
	var per_part := 18000 if extent.y <= 1080 else (10000 if extent.y <= 1440 else 6000)
	var total := seconds * fps
	var dt := 1.0 / fps
	if full:
		_capture.clear_buffer()
	var started := Time.get_ticks_usec()
	var last_advance := started
	var previous_jpeg := PackedByteArray()
	while not _stopped:
		if full:
			while not _stopped and Time.get_ticks_usec() < started + int((_frame + 1) * dt * 1000000):
				await get_tree().process_frame
		if _stopped:
			break
		var now := Time.get_ticks_usec()
		var previous_frames := floori(float(now - started) * fps / 1000000.0) if full else _frame
		var simulation_dt := float(now - last_advance) / 1000000.0 if full else dt
		last_advance = now
		var simulation_rate := rate
		if to_day > 0:
			simulation_rate = minf(simulation_rate, maxf(0.0, end_hour - float(game.state.hours)) * 60.0 / maxf(simulation_dt, 0.000001))
		game.advance(simulation_dt, simulation_rate, true)
		game._sync_scene_presentation()
		game.audio.update_conditions(float(game.state.hours), game.island.weather_rain.emitting, false)
		if full and game.hud.visible:
			game.hud.update_state(game.state)
			var actor_action := str(game.state.action)
			if actor_action == "walk" and not game.island.avatar_moving:
				actor_action = "idle"
			game.audio.update_actor(actor_action, game.state.get("sprint", false) and game.island.avatar_moving)
		_copy_camera()
		await RenderingServer.frame_post_draw
		var image := _image(full)
		if image == null or image.is_empty():
			break
		if image.get_size() != extent:
			image.resize(extent.x, extent.y, Image.INTERPOLATE_LANCZOS)
		var jpeg := image.save_jpg_to_buffer(0.87)
		# Audio is mixed in real time. Duplicate the most recent picture for
		# missed frame intervals so the video timeline remains in step with it.
		var target_frames := maxi(_frame + 1, floori(float(Time.get_ticks_usec() - started) * fps / 1000000.0)) if full else _frame + 1
		if to_day == 0:
			target_frames = mini(target_frames, total)
		while _frame < target_frames and not _stopped:
			if _writer == null or _writer.position() >= PART_LIMIT or _writer.frames >= per_part:
				_finish_part()
				_part += 1
				_writer = AviWriter.new()
				_output_path = path if _part == 1 else "%s-part-%03d.mp4" % [path.get_basename(), _part]
				_capture_path = "%s.capture-%s-%03d.avi" % [path.get_basename(), _capture_tag, _part]
				if not _writer.open(_capture_path, extent.x, extent.y, fps, sample_rate):
					_record_error = true
					game.notice("Could not write temporary recording %s." % _capture_path.get_file(), 10.0)
					break
			var pcm: PackedByteArray = await _audio_frame(sample_rate, fps) if full else PackedByteArray()
			var frame_image := previous_jpeg if full and not previous_jpeg.is_empty() and _frame < previous_frames else jpeg
			if not _writer.add_frame(frame_image, pcm):
				_record_error = true
				game.notice("Could not finish recording; the temporary video was kept.", 10.0)
				break
			_frame += 1
		previous_jpeg = jpeg
		if _record_error:
			break
		if to_day == 0 and _frame >= total:
			break
		if to_day > 0 and (float(game.state.hours) + 0.000001 >= end_hour or not game.state.alive or game.state.ended):
			break
	_hide_recording_controls()
	_finish_part()
	_remove_audio_capture()
	if not _recordings.is_empty():
		await _encode_recordings()


func _audio_frame(rate: int, fps: int) -> PackedByteArray:
	var count := floori(float((_frame + 1) * rate) / fps) - floori(float(_frame * rate) / fps)
	var deadline := Time.get_ticks_usec() + 200000
	while true:
		var available := _capture.get_frames_available()
		if available > 0:
			_samples.append_array(_capture.get_buffer(available))
		if _audio_skip_samples > 0:
			var skip := mini(_audio_skip_samples, _samples.size() - _sample_offset)
			_sample_offset += skip
			_audio_skip_samples -= skip
		if _samples.size() - _sample_offset >= count or Time.get_ticks_usec() >= deadline or _stopped:
			break
		await get_tree().process_frame
	var bytes := PackedByteArray()
	bytes.resize(count * 4)
	var written := 0
	for i in range(count):
		if _sample_offset >= _samples.size():
			break
		var sample := _samples[_sample_offset]
		_sample_offset += 1
		bytes.encode_s16(i * 4, roundi(clampf(sample.x, -1, 1) * 32767))
		bytes.encode_s16(i * 4 + 2, roundi(clampf(sample.y, -1, 1) * 32767))
		written += 1
	_audio_skip_samples += count - written
	if _sample_offset > rate:
		_samples = _samples.slice(_sample_offset)
		_sample_offset = 0
	return bytes


func _finish_part() -> void:
	if _writer:
		var frames: int = _writer.frames
		_writer.finish()
		_writer = null
		if frames > 0:
			_recordings.append({"input": _capture_path, "output": _output_path})
		elif not _capture_path.is_empty() and FileAccess.file_exists(_capture_path):
			DirAccess.remove_absolute(_capture_path)


func _encode_recordings() -> void:
	var content: VBoxContainer = game.make_modal("encoding", "Saving recording", 430)
	var status: Label = game.ui.label("Encoding MP4…", 20)
	content.add_child(status)
	for index in range(_recordings.size()):
		var part: Dictionary = _recordings[index]
		status.text = "Encoding MP4 %d of %d…" % [index + 1, _recordings.size()]
		var temporary: String = "%s.encoding-%s-%03d.mp4" % [part.output.get_basename(), _capture_tag, index + 1]
		var thread := Thread.new()
		var error := thread.start(Mp4Encoder.encode.bind(_ffmpeg, part.input, temporary))
		if error != OK:
			_record_error = true
			game.notice("Could not start MP4 encoder. Temporary recording kept at %s" % part.input, 15.0)
			break
		while thread.is_alive():
			await get_tree().process_frame
		var result: Dictionary = thread.wait_to_finish()
		if not result.ok or not _install_output(temporary, part.output):
			_record_error = true
			if FileAccess.file_exists(temporary):
				DirAccess.remove_absolute(temporary)
			push_error("MP4 encoding failed: %s" % result.error)
			game.notice("MP4 encoding failed. Temporary recording kept at %s" % part.input, 15.0)
			break
		DirAccess.remove_absolute(part.input)
	game.close_modal()


func _install_output(temporary: String, output: String) -> bool:
	var backup := "%s.backup-%s" % [output, _capture_tag]
	var existed := FileAccess.file_exists(output)
	if existed and DirAccess.rename_absolute(output, backup) != OK:
		return false
	if DirAccess.rename_absolute(temporary, output) != OK:
		if existed:
			DirAccess.rename_absolute(backup, output)
		return false
	if existed:
		DirAccess.remove_absolute(backup)
	return true


func _remove_audio_capture() -> void:
	if _audio_slot >= 0:
		AudioServer.remove_bus_effect(0, _audio_slot)
		_audio_slot = -1
	_capture = null


func stop() -> void:
	_stopped = true
	if is_instance_valid(_stop_button):
		_stop_button.disabled = true
		_stop_button.text = "Finishing…"


func _exit_tree() -> void:
	_hide_recording_controls()
	_finish_part()
	_remove_audio_capture()
