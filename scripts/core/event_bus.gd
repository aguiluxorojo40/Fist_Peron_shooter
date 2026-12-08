extends Node
## Global signals shared by otherwise decoupled gameplay systems.

signal scene_transition_started(target_path: String)
signal scene_transition_completed(active_path: String)
signal scene_transition_failed(target_path: String, error_code: int)

signal player_health_changed(current: float, maximum: float)
signal weapon_ammo_changed(current: int, reserve: int)
## The local player's shot damaged a target; `killed` when it died from it.
signal hit_confirmed(killed: bool)
## The local player lost health.
signal player_damaged(amount: float)
signal interaction_prompt_changed(prompt: String, visible: bool)
signal gameplay_pause_changed(is_paused: bool)
## Emitted by late-joining subscribers (e.g. the HUD); publishers re-emit their current values.
signal hud_refresh_requested
