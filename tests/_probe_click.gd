# Temporary probe: why do pushed clicks miss the TileMapLayer under the new
# stretch settings? Delete after diagnosis.
extends SceneTree


func _init() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var layer: TileMapLayer = world.get_node("hex_map_layer")
	print("window size (DisplayServer): ", DisplayServer.window_get_size())
	print("root size: ", root.get_size())
	print("root visible_rect: ", root.get_visible_rect())
	print("root final transform: ", root.get_final_transform())
	var cam: Camera2D = world.get_node("Camera2D")
	cam.set_process(false)
	var tile: Vector2i = world.current_hex
	cam.global_position = layer.to_global(layer.map_to_local(tile))
	await process_frame
	await process_frame
	var screen_pos: Vector2 = layer.get_global_transform_with_canvas() * layer.map_to_local(tile)
	print("centered tile: ", tile, " screen_pos(canvas): ", screen_pos)
	print("layer size: ", layer.size, " used_rect: ", layer.get_used_rect())
	var bg: TextureRect = world.get_node("GalaxyManager/background")
	print("background mouse_filter: ", bg.mouse_filter, " rect: ", bg.get_rect())
	var clicked := {}
	layer.tile_clicked.connect(func(t): clicked[t] = clicked.get(t, 0) + 1)
	for pos in [screen_pos, Vector2(450, 450), Vector2(800, 450), Vector2(32, 32), screen_pos * 0.04]:
		clicked.clear()
		for pressed in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_LEFT
			ev.pressed = pressed
			ev.position = pos
			ev.global_position = pos
			root.push_input(ev)
		await process_frame
		print("click at %s -> tile_clicked: %s" % [pos, clicked])
	quit()
