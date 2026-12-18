extends RefCounted


static func find_ffmpeg() -> String:
	var executable := "ffmpeg.exe" if OS.get_name() == "Windows" else "ffmpeg"
	var candidates: Array[String] = []
	var configured := OS.get_environment("FFMPEG_PATH")
	if not configured.is_empty():
		candidates.append(configured)
	var separator := ";" if OS.get_name() == "Windows" else ":"
	for directory in OS.get_environment("PATH").split(separator, false):
		candidates.append(directory.path_join(executable))
	# imageio-ffmpeg installs a self-contained encoder in the user's Python directory.
	if OS.get_name() == "Windows":
		var python_root := OS.get_environment("APPDATA").path_join("Python")
		if DirAccess.dir_exists_absolute(python_root):
			for version in DirAccess.get_directories_at(python_root):
				var binaries := python_root.path_join(version).path_join("site-packages/imageio_ffmpeg/binaries")
				if not DirAccess.dir_exists_absolute(binaries):
					continue
				for filename in DirAccess.get_files_at(binaries):
					if filename.begins_with("ffmpeg") and filename.ends_with(".exe"):
						candidates.append(binaries.path_join(filename))
	for candidate in candidates:
		if not FileAccess.file_exists(candidate):
			continue
		var output: Array = []
		if OS.execute(candidate, PackedStringArray(["-hide_banner", "-encoders"]), output, true) == 0 and not output.is_empty():
			var encoders := str(output[0])
			if encoders.contains("libx264") and encoders.contains(" aac "):
				return candidate
	return ""


static func encode(executable: String, input: String, output: String) -> Dictionary:
	var messages: Array = []
	var args := PackedStringArray(["-hide_banner", "-loglevel", "error", "-nostdin", "-n", "-i", input,
		"-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
		"-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", output])
	var code := OS.execute(executable, args, messages, true)
	return {"ok": code == 0 and FileAccess.file_exists(output), "error": "" if messages.is_empty() else str(messages[0])}
