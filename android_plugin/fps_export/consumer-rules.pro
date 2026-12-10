# Godot localiza el plugin y sus métodos @UsedByGodot por reflexión.
-keep class com.aguiluxorojo.fistperon.export.FpsExportPlugin { *; }
-keepclassmembers class com.aguiluxorojo.fistperon.export.** {
    @org.godotengine.godot.plugin.UsedByGodot <methods>;
}
