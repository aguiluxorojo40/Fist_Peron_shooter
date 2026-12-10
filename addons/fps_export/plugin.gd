@tool
extends EditorPlugin
## Solo editor: registra el plugin de exportación que añade el AAR nativo "FpsExport" a las exportaciones Android.

var _export_plugin: EditorExportPlugin


func _enter_tree() -> void:
	_export_plugin = preload("res://addons/fps_export/export_plugin.gd").new()
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	if _export_plugin != null:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
