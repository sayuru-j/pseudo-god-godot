extends RefCounted

const AviWriter = preload("res://scripts/avi_writer.gd")
const Mp4Encoder = preload("res://scripts/mp4_encoder.gd")

var _failed := false


func run(game: Node) -> void:
	# Allow the audio server to mix between scene transitions in this synchronous test.
	var start: Dictionary = game.call_sim("start", {"mode": "adventure", "seed": 69})
	_check(start.has("grid") and not start.has("error"), "Load seeded Adventure: %s" % start.get("error", ""))
	if _failed:
		game.get_tree().quit(1)
		return
	var tile := Vector2i(int(start.state.tileX) + 2, int(start.state.tileY))
	var queued: Dictionary = game.call_sim("ping", {"x": tile.x, "y": tile.y})
	var spring: Dictionary = game.call_sim("step", {"count": 1})
	_check(queued.get("ok", false) and spring.events.any(func(event: Dictionary): return event.kind == "godPing"), "Apply god power on the next tick")
	var first: Dictionary = game.call_sim("step", {"count": 179})
	_check(first.get("stepped", 0) == 179 and absf(float(first.state.hours) - 13.0) < 0.0001, "Advance deterministic survival simulation")
	var save: Dictionary = game.call_sim("save")
	game.call_sim("start", {"mode": "adventure", "save": JSON.stringify(save.save)})
	var restored: Dictionary = game.call_sim("snapshot")
	_check(restored.state.clock == first.state.clock and restored.state.x == first.state.x, "Restore Adventure save")
	_check(game.start_session({"mode": "manual"}), "Enter Manual Play through the game scene")
	var prior_weather: String = game.settings.weather
	game.settings.weather = "thunder"
	game._storm_strike_delay = 0.0
	game._update_storm_strikes(0.01)
	var bolt: Node = game.island.get_node_or_null("Lightning")
	_check(bolt != null and bolt.get_child_count() > 10 and game.chronicle.any(func(event: Dictionary): return event.kind == "lightning"), "Thunderstorm strikes a tree and displays a lightning bolt")
	game.settings.weather = prior_weather
	game._storm_strike_delay = -1.0
	var x: float = game.state.x
	game.apply_reply(game.call_sim("manual", {"dt": 0.1, "x": -1.0, "y": 0.0, "sprint": true}))
	_check(game.state.x < x and game.state.sprint, "Manual movement and sprint")
	game.island.update_view(game.state, 0.016)
	_check(is_equal_approx(game.island.avatar.position.x, game.state.x + 0.5), "Synchronize sprint animation with world position")
	var stationary: Dictionary = game.state.duplicate()
	stationary.moving = true
	game.island.update_view(stationary, 0.016)
	_check(not game.island.avatar_moving and game.island._current_animation == "idle", "Stop walking animation when the character is stationary")
	var saved_position: Vector3 = game.island.avatar.position
	var nav: AStarGrid2D = game.island._navigation
	nav.clear()
	nav.region = Rect2i(0, 0, 3, 3)
	nav.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	nav.update()
	for y in range(3): nav.set_point_solid(Vector2i(1, y), true)
	game.island.avatar.position = Vector3(0.5, 0, 1.5)
	game.island._route_goal = Vector2i(-1, -1)
	var blocked: Vector2 = game.island._follow_route(Vector2(2.5, 1.5), 1.0)
	_check(blocked.is_equal_approx(Vector2(0.5, 1.5)), "Stop when a blocker prevents a route")
	nav.set_point_solid(Vector2i(1, 0), false)
	game.island._route_goal = Vector2i(-1, -1)
	var avoids_blocker := true
	for step in range(40):
		var position: Vector2 = game.island._follow_route(Vector2(2.5, 1.5), 0.15)
		game.island.avatar.position.x = position.x
		game.island.avatar.position.z = position.y
		if nav.is_point_solid(Vector2i(floori(position.x), floori(position.y))): avoids_blocker = false
	_check(avoids_blocker and game.island.avatar.position.x > 2.0, "Resume and route around a blocker when a path opens")
	game.island.avatar.position = saved_position
	game.island._rebuild_navigation()
	_check(game.island._hand != null, "Attach torch to the animated hand")
	game.hud.show_dock("weather")
	game.hud.show_dock("")
	var manual_start: float = game.state.hours
	game.interact("sleep")
	game.interact("skip")
	_check(game.state.action == "sleep" and float(game.state.hours) > manual_start, "Manual sleep and forward clock")
	game.interact("sleep")
	_check(game.state.action == "idle", "Manual wake")
	game.hud.show_dock("inventory")
	game.hud.update_state(game.state)
	_check(game.island.player.has_animation("wakeStand"), "Import character rig and story animation")
	await game.get_tree().create_timer(0.1).timeout
	game.open_story("episode-1", true)
	_check(game.mode == "story" and game.state.action == "sleep", "Open Episode 1")
	_check(game.island.player.current_animation == "sleep" and game.island.player.current_animation_position > 0.0 and not game.hud.visible, "Show Genesis with the character already asleep and HUD hidden")
	var hip_origins: Array[Vector2] = []
	for clip_name in ["sleep", "wakeLook", "wakeStand", "feelCold", "alertLook"]:
		var clip: Animation = game.island.player.get_animation(clip_name)
		for track in range(clip.get_track_count()):
			if clip.track_get_type(track) == Animation.TYPE_POSITION_3D and String(clip.track_get_path(track)).contains("Hips") and clip.track_get_key_count(track) > 0:
				var origin: Vector3 = clip.track_get_key_value(track, 0)
				hip_origins.append(Vector2(origin.x, origin.z))
	_check(hip_origins.size() == 5 and hip_origins.all(func(origin: Vector2): return origin.is_equal_approx(hip_origins[0])), "Align the opening animation positions")
	var anchor: Vector3 = game.island.avatar.position
	var shifted_state: Dictionary = game.state.duplicate()
	shifted_state.x = float(shifted_state.x) + 3.0
	game.island.update_view(shifted_state, 0.1)
	_check(is_equal_approx(game.island.avatar.position.x, anchor.x) and is_equal_approx(game.island.avatar.position.z, anchor.z), "Keep the character anchored during the opening")
	var genesis_hours: float = game.state.hours
	var genesis_pose: float = game.island.player.current_animation_position
	game.recorder.active = true
	game.advance(5.0, 10.0)
	_check(game.genesis_pending and is_equal_approx(float(game.state.hours), genesis_hours) and is_equal_approx(game.island.player.current_animation_position, genesis_pose) and game._dialogue_queue.is_empty() and is_equal_approx(game.audio.voice.pitch_scale, 1.0), "Keep the world and opening scene paused during Genesis while recording")
	game.recorder.active = false
	game.recorder.open()
	game.advance(5.0, 10.0)
	game.recorder._close()
	_check(game.genesis_pending and game.screen == "genesis" and is_equal_approx(float(game.state.hours), genesis_hours), "Preserve Genesis when opening and closing the recorder")
	game._begin_genesis()
	game._sync_scene_presentation()
	_check(game._opening_scene and not game.hud.visible, "Keep the opening scene active after Genesis")
	game.advance(0.01, 2.0)
	_check(not game._dialogue.is_empty() and game._dialogue.text == "Wait... where am I?", "Start the opening dialogue without waiting for the simulation clock")
	_check(is_equal_approx(game._dialogue_elapsed, 0.02) and is_equal_approx(game.audio.voice.pitch_scale, 2.0) and is_equal_approx(game.audio._actor.pitch_scale, 2.0), "Apply playback speed to dialogue and audio")
	game.audio.set_speed(200.0)
	_check(is_equal_approx(game.audio.voice.pitch_scale, 200.0), "Support the fastest playback speed")
	game.audio.set_speed(1.0)
	game.presentation_rate = 1.0
	game._sync_scene_presentation()
	_check(not game.hud.visible and game.hud._subtitle.get_parent() == game.root_ui and not game.audio._actor.playing, "Hide HUD and silence action audio during authored dialogue")
	game._tick_dialogue(100.0)
	game._sync_scene_presentation()
	_check(game._opening_scene and not game.hud.visible, "Keep the HUD hidden between opening lines")
	for i in range(3):
		game.advance(0.01, 1.0)
		_check(not game._dialogue.is_empty(), "Start the next opening line immediately")
		game._tick_dialogue(100.0)
		game._sync_scene_presentation()
		if i < 2:
			_check(game._opening_scene and not game.hud.visible, "Keep the opening scene active between lines")
	game._sync_scene_presentation()
	_check(not game._opening_scene and not game.island.lock_avatar_position and game.hud.visible and game.hud._subtitle.get_parent() == game.hud, "Restore HUD and movement after all four opening lines")
	game._present_event({"kind": "episodeCue", "label": "horizon"}, false)
	var distant: MeshInstance3D = game.island._horizon_island
	var camera: Camera3D = game.island.camera
	var screen_point: Vector2 = camera.unproject_position(distant.global_position + Vector3.UP * 2.0)
	var viewport_size: Vector2 = camera.get_viewport().get_visible_rect().size
	_check(distant.visible and not camera.is_position_behind(distant.global_position) and Rect2(Vector2.ZERO, viewport_size).has_point(screen_point), "Reveal the distant island in the final camera view")
	_check(distant.mesh.get_aabb().size.x * distant.scale.x > 100.0, "Make the distant island a large landmass")
	game.island.hide_horizon_island()
	_check(not distant.visible, "Hide the distant island after the story")
	await game.get_tree().create_timer(0.1).timeout
	game.editor.open_blank(16)
	_check(game.mode == "editor" and int(game.editor.map.size) == 16, "Open native Map Editor")
	var painted: Dictionary = game.call_sim("editor.paint", {"x": 8, "y": 8, "tool": "brush", "tile": "grass", "brush": 3, "begin": true})
	_check(painted.get("changed", false), "Paint authored terrain")
	var validated: Dictionary = game.call_sim("editor.validate", {"startAt": "Day 1 11:00", "timeline": [{"tick": 1, "type": "say", "text": "Test"}]})
	_check(validated.has("map") and validated.map.tiles[8][8] == "grass", "Validate map and timeline files")
	var undone: Dictionary = game.call_sim("editor.undo")
	_check(undone.map.tiles[8][8] == "sea" and undone.redo, "Undo map stroke")
	game.show_title()
	var recorder_button: Button
	for node in game.modal.find_children("*", "Button", true, false):
		if node.text == "Recorder":
			recorder_button = node
			break
	_check(recorder_button != null, "Show Recorder in the main menu")
	if recorder_button:
		recorder_button.pressed.emit()
		_check(game.screen == "recorder", "Open recorder from the main menu")
		game.recorder._close()
	var record_key := InputEventKey.new()
	record_key.keycode = KEY_R
	record_key.physical_keycode = KEY_R
	record_key.pressed = true
	_check(game._shortcut(record_key) and game.screen == "recorder", "Open recorder with R")
	game.recorder._close()
	game.recorder.active = true
	game.recorder._stopped = false
	game.recorder._frame = 123
	game.recorder._part = 1
	game.recorder._show_recording_controls("test.mp4", Vector2i(1280, 720), 30, 2.0)
	game._opening_scene = true
	game._input(record_key)
	_check(not game.recorder._stopped and not game.recorder._controls.visible, "Hide recording controls with R without stopping")
	game._input(record_key)
	_check(game.recorder._controls.visible and game.recorder._record_stats.text.contains("123 frames"), "Show live recording stats with R during a scene")
	game.recorder._stop_button.pressed.emit()
	_check(game.recorder._stopped, "Stop recording with the controls button")
	game.recorder._hide_recording_controls()
	game.recorder.active = false
	game.recorder._stopped = false
	game._opening_scene = false
	var image := Image.create_empty(32, 32, false, Image.FORMAT_RGB8)
	image.fill(Color("759b43"))
	var writer := AviWriter.new()
	var path := "user://smoke-clip-%d.avi" % Time.get_ticks_usec()
	var opened := writer.open(path, 32, 32, 24, 48000)
	_check(opened, "Open cinematic AVI")
	if opened:
		var pcm := PackedByteArray()
		pcm.resize(8000)
		_check(writer.add_frame(image.save_jpg_to_buffer(), pcm), "Write indexed video and audio")
		writer.finish()
		var file := FileAccess.open(path, FileAccess.READ)
		_check(file.get_buffer(4).get_string_from_ascii() == "RIFF", "Finalize cinematic container")
		file.close()
		var ffmpeg: String = Mp4Encoder.find_ffmpeg()
		if not ffmpeg.is_empty():
			var input := ProjectSettings.globalize_path(path)
			var output := input.get_basename() + ".mp4"
			game.recorder._ffmpeg = ffmpeg
			game.recorder._capture_tag = str(Time.get_ticks_usec())
			game.recorder._record_error = false
			game.recorder._recordings.clear()
			game.recorder._recordings.append({"input": input, "output": output})
			await game.recorder._encode_recordings()
			var encoded: bool = not game.recorder._record_error and FileAccess.file_exists(output)
			var details: Array = []
			if encoded:
				OS.execute(ffmpeg, PackedStringArray(["-hide_banner", "-i", output]), details, true)
			var info := "" if details.is_empty() else str(details[0]).to_lower()
			_check(encoded and info.contains("h264") and info.contains("aac") and not FileAccess.file_exists(input), "Encode MP4 with H.264 video and AAC audio")
			if FileAccess.file_exists(output): DirAccess.remove_absolute(output)
			var silent_writer := AviWriter.new()
			if silent_writer.open(input, 32, 32, 24):
				silent_writer.add_frame(image.save_jpg_to_buffer(), PackedByteArray())
				silent_writer.finish()
				var silent_result: Dictionary = Mp4Encoder.encode(ffmpeg, input, output)
				_check(silent_result.ok, "Encode a Scene Only MP4 without an audio track")
				if FileAccess.file_exists(output): DirAccess.remove_absolute(output)
		else:
			print("SKIP  MP4 encoding check: FFmpeg with libx264 and AAC is not installed")
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if not _failed:
		print("Godot smoke passed")
	await game.get_tree().create_timer(0.1).timeout
	game.set_process(false)
	for player in game.audio.get_children():
		if player is AudioStreamPlayer:
			player.stop()
	await game.get_tree().create_timer(0.15).timeout
	game.get_tree().quit(1 if _failed else 0)


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS  %s" % label)
	else:
		_failed = true
		printerr("FAIL  %s" % label)
