extends Control


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	var delay = 0.0

	for card in get_children():
		if card is TextureRect:
			card.modulate.a = 0.0

			var tween = create_tween()
			# Delay the start of this specific button's fade
			tween.tween_property(card, "modulate:a", 1.0, 0.5)\
				.set_delay(delay)\
				.set_trans(Tween.TRANS_SINE)

			# Increase delay for the next button in line
			delay += 1.0

	# Continue is only offered once a save exists (the SaveGame autoload
	# knows; the title screen is only shown at startup, so one check here
	# covers the whole session).
	var continue_button := get_node_or_null("VBoxContainer/ContinueButton") as MenuButton
	if continue_button != null:
		continue_button.disabled = not SaveGame.save_exists()

	# The settings autoload mutes all music: stop the autoplaying title track
	# when it is off (autoplay already started it in the player's own _ready,
	# which runs before this one).
	var player := get_node_or_null("AudioStreamPlayer") as AudioStreamPlayer
	if player != null and not Settings.music_enabled:
		player.stop()


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass


func _on_start_button_pressed() -> void:
	# Switches to the main game scene
	get_tree().change_scene_to_file("res://src/world.tscn")


func _on_continue_button_pressed() -> void:
	# Continue loads the saved game; a missing or corrupt save falls back to
	# a new game (the button is disabled when there is no save at all).
	if not SaveGame.continue_game():
		push_error("Continue failed: the save could not be read — starting a new game")
	get_tree().change_scene_to_file("res://src/world.tscn")


func _on_quit_button_pressed() -> void:
	# Closes the game application
	get_tree().quit()
