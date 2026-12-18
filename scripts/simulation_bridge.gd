extends Node

var _runtime: RefCounted
var _initialization_error := ""
var _web_initialized := false


func dispatch(action: String, payload: String) -> String:
	if not _initialization_error.is_empty():
		return _initialization_error
	if OS.has_feature("web"):
		if not _web_initialized:
			var source := FileAccess.get_file_as_string("res://shared/simulation.js")
			JavaScriptBridge.eval(source, true)
			if not JavaScriptBridge.eval("typeof globalThis.dispatchSimulation === 'function'", true):
				_initialization_error = JSON.stringify({"error": "Could not initialize the browser simulation."})
				return _initialization_error
			_web_initialized = true
		var expression := "globalThis.dispatchSimulation(%s, %s)" % [JSON.stringify(action), JSON.stringify(payload)]
		var response: Variant = JavaScriptBridge.eval(expression, true)
		return str(response) if response is String else JSON.stringify({"error": "The browser simulation failed."})
	if _runtime == null:
		if not ClassDB.class_exists("IslandSimulation"):
			_initialization_error = JSON.stringify({"error": "The IslandSimulation extension is unavailable on this Godot build or platform."})
			return _initialization_error
		_runtime = ClassDB.instantiate("IslandSimulation")
		var source := FileAccess.get_file_as_string("res://shared/simulation.js")
		_initialization_error = _runtime.call("initialize", source)
		if not _initialization_error.is_empty():
			return _initialization_error
	return _runtime.call("dispatch", action, payload)
