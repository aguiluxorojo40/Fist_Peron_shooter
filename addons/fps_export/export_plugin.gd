@tool
extends EditorExportPlugin
## Añade el AAR del plugin Android v2 "FpsExport" a la compilación Gradle (gradle_build/use_gradle_build=true).
## Los AAR NO se versionan: CI los compila desde android_plugin/ y los copia a addons/fps_export/bin/
## (tools/ci/build_android_plugin.sh). Sin AAR la exportación se aborta con un error visible, nunca en silencio.

const BIN_DIR := "res://addons/fps_export/bin/"
const AAR_DEBUG := "FpsExport.debug.aar"
const AAR_RELEASE := "FpsExport.release.aar"


func _get_name() -> String:
	return "FpsExport"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_libraries(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
	var file := AAR_DEBUG if debug else AAR_RELEASE
	if not FileAccess.file_exists(BIN_DIR + file):
		push_error("FpsExport: falta %s. Ejecuta tools/ci/build_android_plugin.sh antes de exportar a Android." % (BIN_DIR + file))
		return PackedStringArray()
	# Ruta relativa a res://addons/ (así la resuelve Godot).
	return PackedStringArray(["fps_export/bin/" + file])
