extends Node2D

const Dungeon := preload("res://dungeon.gd")
const GRID_ORIGIN := Vector2(36, 126)
const CELL := 16
const GOBLIN_GLYPH := "g"
const INK := Color("#d6eee4")
const MINT := Color("#76e6b4")
const DIM := Color("#8ea7a4")
const BORDER := Color("#28423f")
const AMBER := Color("#f6cd80")
const RED := Color("#fa8e84")
const SMOKE_COLOR := Color("#b0b9c5")
const ICE_COLOR := Color("#8dd8ff")
const PRIEST_COLOR := Color("#cfb4fc")
const CLUE_COLOR := Color("#d8ad8d")

var game := Dungeon.new()
var terminal_font := SystemFont.new()
var dialogue_font := SystemFont.new()
var arriving := false
var arrival_cell := Dungeon.NO_COMPANION
var priest_spoke_turn := -1


func _ready() -> void:
	terminal_font.font_names = PackedStringArray(["Menlo", "Consolas", "DejaVu Sans Mono", "monospace"])
	dialogue_font.font_names = PackedStringArray(["Helvetica", "Segoe UI", "DejaVu Sans", "sans-serif"])
	game.new_run()
	queue_redraw()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if arriving:
		get_viewport().set_input_as_handled()
		return
	var was_home := game.at_home
	match event.keycode:
		KEY_K:
			game.move(Vector2i.UP)
		KEY_H:
			game.move(Vector2i.LEFT)
		KEY_J:
			game.move(Vector2i.DOWN)
		KEY_L:
			game.move(Vector2i.RIGHT)
		KEY_Y:
			game.move(Vector2i(-1, -1))
		KEY_U:
			game.move(Vector2i(1, -1))
		KEY_B:
			game.move(Vector2i(-1, 1))
		KEY_N:
			game.move(Vector2i(1, 1))
		KEY_F:
			game.light_fire()
		KEY_SPACE, KEY_PERIOD:
			game.wait_turn()
		KEY_ENTER, KEY_KP_ENTER:
			game.use_stairs()
		KEY_R:
			if game.state != Dungeon.State.PLAYING:
				game.new_run()
		_:
			return
	get_viewport().set_input_as_handled()
	if was_home and not game.at_home and not game.companion_arrival.is_empty():
		_play_companion_arrival()
	elif game.priest == null:
		priest_spoke_turn = -1
	elif game.state == Dungeon.State.PLAYING and game.turns == game.priest_spawn_turn \
			and not game.priest_arrival.is_empty() and game.priest.cell == game.priest_arrival[0] \
			and game.can_see_contents(game.priest_arrival[-1]):
		_play_arrival(game.priest_arrival, _show_priest_arrival_cell)
	else:
		_show_priest_intro_if_visible()
	queue_redraw()


func _play_companion_arrival() -> void:
	var path := game.companion_arrival
	_show_arrival_cell(path[0])
	_play_arrival(path, _show_arrival_cell)


func _play_arrival(path: Array[Vector2i], show_cell: Callable) -> void:
	arriving = true
	var animation := create_tween()
	for index in range(1, path.size()):
		animation.tween_interval(0.14)
		animation.tween_callback(show_cell.bind(path[index]))
	animation.tween_callback(_finish_arrival)


func _show_arrival_cell(cell: Vector2i) -> void:
	arrival_cell = cell
	queue_redraw()


func _finish_arrival() -> void:
	arriving = false
	_show_priest_intro_if_visible()
	queue_redraw()


func _show_priest_arrival_cell(cell: Vector2i) -> void:
	game.move_priest_during_arrival(cell)
	queue_redraw()


func _show_priest_intro_if_visible() -> void:
	if priest_spoke_turn < 0 and game.priest != null and game.can_see_contents(game.priest.cell):
		priest_spoke_turn = game.turns


func _draw() -> void:
	_write("HIDE AND SEEK", Vector2(36, 46), 29, MINT)
	var location := "YOUR DEN" if game.at_home else "FLOOR %02d / %02d" % [game.depth, Dungeon.LAST_FLOOR]
	_write(location, Vector2(36, 78), 15, AMBER if game.at_home else INK)
	_write("HP %02d / %02d" % [game.hp, Dungeon.MAX_HP], Vector2(230, 78), 15, RED if game.hp <= 5 else MINT)
	_write("TURN %04d" % game.turns, Vector2(426, 78), 15, INK)

	var grid_size := Vector2(Dungeon.SIZE * CELL)
	var frame := Rect2(GRID_ORIGIN, grid_size).grow(5)
	draw_rect(frame, Color("#080f11"))
	draw_rect(frame, BORDER, false)
	for cell: Vector2i in game.explored:
		var lit := game.visible.has(cell)
		if lit and not arriving and game.priest_sees(cell):
			draw_rect(Rect2(GRID_ORIGIN + Vector2(cell * CELL), Vector2(CELL, CELL)), Color("#282039"))
		if lit and game.smoke.has(cell):
			draw_rect(Rect2(GRID_ORIGIN + Vector2(cell * CELL), Vector2(CELL, CELL)), Color("#3b4752"))
			_glyph(cell, "~", SMOKE_COLOR)
		elif lit and game.fires.has(cell):
			_glyph(cell, "*", AMBER)
		elif game.ice.has(cell):
			_glyph(cell, "=", ICE_COLOR if lit else Color("#4e7d99"))
		elif cell == game.snare:
			_glyph(cell, Dungeon.TRAP_GLYPH, AMBER if lit else Color("#88774d"))
		elif cell == game.firesteel_cell:
			_glyph(cell, Dungeon.FIRESTEEL_GLYPH, AMBER if lit else Color("#88774d"))
		elif game.remains.has(cell):
			var corpse_color := CLUE_COLOR if game.clues.has(cell) else Color("#826b60")
			_glyph(cell, Dungeon.CORPSE_GLYPH, corpse_color if lit else Color("#4b3f38"))
		elif game.walkable.has(cell):
			if cell == game.stairs:
				_glyph(cell, ">", AMBER if lit else Color("#88774d"))
			else:
				var floor_color := Color("#ad8260") if game.at_home else Color("#586f69")
				_glyph(cell, ".", floor_color if lit else Color("#2c4140"))
		else:
			var wall_color := Color("#89684e") if game.at_home else Color("#66877f")
			_glyph(cell, "#", wall_color if lit else Color("#384946"))

	for cell: Vector2i in game.supplies:
		if game.can_see_contents(cell):
			_glyph(cell, "!", AMBER)
	for enemy in game.enemies:
		if game.can_see_contents(enemy.cell):
			if enemy == game.priest:
				_glyph(enemy.cell, "p", PRIEST_COLOR)
			else:
				_glyph(enemy.cell, "d", RED)
	var companion_cell := arrival_cell if arriving else game.companion
	var companion_visible := game.can_see_contents(companion_cell)
	var body_visible := game.snare_tripped_turn >= 0 and game.can_see_contents(game.snare)
	if companion_visible and companion_cell != game.player:
		_glyph(companion_cell, GOBLIN_GLYPH, AMBER)
	if body_visible:
		var center := GRID_ORIGIN + Vector2(game.snare * CELL) + Vector2(CELL * 0.5, 0)
		draw_line(center - Vector2(0, 9), center + Vector2(0, 3), AMBER)
		if game.snare != game.player:
			_glyph(game.snare, Dungeon.CORPSE_GLYPH, DIM, -5.0)
	_glyph(game.player, GOBLIN_GLYPH, MINT if game.hp > 0 else RED)
	if game.state == Dungeon.State.PLAYING:
		if game.priest != null and game.can_see_contents(game.priest.cell) and priest_spoke_turn >= 0 \
				and game.turns - priest_spoke_turn < 3:
			_draw_speech_bubble(game.priest.cell, "刚才是什么声音？", PRIEST_COLOR)
		elif body_visible and game.turns == game.snare_tripped_turn:
			_draw_speech_bubble(game.snare, "啊——！", AMBER)
		elif companion_visible and not arriving and game.companion_moves < 3:
			var greeting := "跟我来！左边有把火镰，记得捡上。" if not game.has_firesteel else "跟我来！"
			_draw_speech_bubble(companion_cell, greeting, AMBER)
		elif not arriving:
			var clue := game.nearby_clue()
			if clue != Dungeon.NO_COMPANION:
				_draw_speech_bubble(clue, game.clues[clue], CLUE_COLOR)
	if game.suffocation > 0:
		_draw_suffocation()
	if game.temperature != 0:
		_draw_temperature()

	for index in range(game.messages.size()):
		var color := INK if index == game.messages.size() - 1 else DIM
		_write(game.messages[index], Vector2(36, 523 + index * 18), 14, color)

	if game.state == Dungeon.State.DEAD:
		_write("YOU DIED     R  Start a new run", Vector2(36, 592), 15, RED)
	elif game.state == Dungeon.State.ESCAPED:
		_write("YOU ESCAPED     R  Start a new run", Vector2(36, 592), 15, MINT)
	elif game.at_home:
		_write("HJKLYUBN  Move   SPACE  Wait   WALK ON >  Leave the den", Vector2(36, 592), 13, DIM)
	else:
		var fire_hint := "F  Light fire" if game.has_firesteel else "F  Needs firesteel"
		_write("HJKLYUBN  Move / attack   %s   SPACE  Wait   ENTER  Stairs" % fire_hint, Vector2(36, 592), 13, DIM)


func _draw_speech_bubble(cell: Vector2i, line: String, color: Color) -> void:
	const FONT_SIZE := 14
	var anchor := GRID_ORIGIN + Vector2(cell * CELL) + Vector2(CELL * 0.5, -2)
	var width := ceilf(dialogue_font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x) + 18
	var x := clampf(anchor.x - width * 0.5, GRID_ORIGIN.x, GRID_ORIGIN.x + Dungeon.SIZE.x * CELL - width)
	var box := Rect2(x, anchor.y - 32, width, 25)
	var fill := Color("#222326")
	var base := clampf(anchor.x, box.position.x + 8, box.end.x - 8)
	var tail := PackedVector2Array([Vector2(base - 5, box.end.y - 1), anchor, Vector2(base + 5, box.end.y - 1)])
	draw_rect(box, fill)
	draw_rect(box, color, false)
	draw_colored_polygon(tail, fill)
	draw_polyline(tail, color, 1, true)
	draw_string(dialogue_font, box.position + Vector2(9, 17), line, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, color)


func _draw_suffocation() -> void:
	var center := GRID_ORIGIN + Vector2(game.player * CELL) + Vector2(CELL * 0.5, -4)
	var box := Rect2(center - Vector2(11, 3), Vector2(22, 6))
	var color := RED if game.suffocation == Dungeon.SUFFOCATION_LIMIT else AMBER
	draw_rect(box, Color("#0c1318"))
	draw_rect(box, color, false)
	for segment in range(game.suffocation):
		draw_rect(Rect2(box.position + Vector2(2 + segment * 6, 2), Vector2(5, 2)), color)


func _draw_temperature() -> void:
	var height := -12 if game.suffocation > 0 else -4
	var center := GRID_ORIGIN + Vector2(game.player * CELL) + Vector2(CELL * 0.5, height)
	var box := Rect2(center - Vector2(13, 3), Vector2(26, 6))
	var color := AMBER if game.temperature > 0 else ICE_COLOR
	draw_rect(box, Color("#0c1318"))
	draw_rect(box, color, false)
	draw_rect(Rect2(center - Vector2(0, 2), Vector2(1, 4)), DIM)
	for segment in range(absi(game.temperature)):
		var offset := 2 + segment * 3 if game.temperature > 0 else -4 - segment * 3
		draw_rect(Rect2(center + Vector2(offset, -1), Vector2(2, 2)), color)


func _glyph(cell: Vector2i, glyph: String, color: Color, lift := 0.0) -> void:
	var glyph_width := terminal_font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var position := GRID_ORIGIN + Vector2(cell * CELL) + Vector2((CELL - glyph_width) * 0.5, 13 + lift)
	_write(glyph, position, 16, color)


func _write(value: String, position: Vector2, size: int, color: Color) -> void:
	draw_string(terminal_font, position, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
