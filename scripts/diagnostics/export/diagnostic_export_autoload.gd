extends DiagnosticExportService
## Autoload "DiagnosticExport". On Android it recovers historic private diagnostics and exports new ones to
## Download/FPS/ in the background (never during gameplay). On desktop it stays inert: tests build their own instances.

const JOURNAL_PATH := "user://diagnostics/export_journal.json"
const BUNDLE_DIR := "user://diagnostics/bundles"
const SNAPSHOT_DIR := "user://diagnostics/snapshots"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	scan_dirs = ["user://visual_audit", "user://logs", BUNDLE_DIR, SNAPSHOT_DIR]
	var be: ExportBackend = AndroidMediaStoreBackend.new() if OS.has_feature("android") else FilesystemExportBackend.new("")
	setup(be, JOURNAL_PATH, str(ProjectSettings.get_setting("application/config/version", "dev")))
	game_state = get_node_or_null("/root/GameState")
	if OS.has_feature("android"):
		start.call_deferred()
