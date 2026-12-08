extends RefCounted

const SIZE := Vector2i(48, 23)
const SECTOR := Vector2i(16, 11)
const DIRECTIONS := [Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN, Vector2i.RIGHT]
const MAX_HP := 16
const LAST_FLOOR := 3
const SIGHT_RADIUS := 8
const HOUND_SIGHT_RADIUS := 7
const PRIEST_SIGHT_RADIUS := 6
const PRIEST_SPELL_DAMAGE := 8
const SMOKE_DELAY := 3
const SMOKE_DURATION := 5
const SUFFOCATION_LIMIT := 3
const TEMPERATURE_LIMIT := 3
const NO_COMPANION := Vector2i(-1, -1)
const TRAP_GLYPH := "^"
const CORPSE_GLYPH := "%"
const FIRESTEEL_GLYPH := "("
const HOME_MAP := [
	"###########",
	"#.....#####",
	"#.g......>#",
	"#.....#####",
	"###########",
]
const FIRST_FLOOR_MAP := [
	"##########################################",
	"#################...p...##################",
	"#################.%.....##################",
	"#################.....%.##################",
	"####################.#####################",
	"###############...........################",
	"##.........####..^...%..=.#####.........##",
	"##.%(......####...........#####.%.....%.##",
	"##......A....d.##.#####...#####.........##",
	"##...gc.............##.%..#####.........##",
	"##.........####......................>..##",
	"##..!....%.......B........#####.C...!...##",
	"##.........####...%......%#####.......%.##",
	"###############...........#####.........##",
	"####################.############.########",
	"################........#########.########",
	"################.%....!.....%.....########",
	"################...%....##################",
	"##########################################",
]
const CLUE_TEXT := {
	"A": "一支箭插在它的脑门上。",
	"B": "它半边身子焦黑，脚下的石地也烧裂了。",
	"C": "它被拦腰斩断，身旁没有箭，也没有焦痕。",
}
const ROOM_ORDER := [
	Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0),
	Vector2i(2, 1), Vector2i(1, 1), Vector2i(0, 1),
]

enum State { PLAYING, DEAD, ESCAPED }
enum Role { STALKER, HOUND, PRIEST }

class Enemy:
	var cell: Vector2i
	var hp: int
	var role: Role
	var pursuing := false

	func _init(start: Vector2i, health: int, kind := Role.STALKER) -> void:
		cell = start
		hp = health
		role = kind

	func species() -> String:
		return ["stalker", "hound", "priest"][role]

var rng := RandomNumberGenerator.new()
var state := State.PLAYING
var at_home := false
var depth := 1
var hp := MAX_HP
var suffocation := 0
var temperature := 0
var turns := 0
var player := Vector2i.ZERO
var stairs := Vector2i.ZERO
var companion := NO_COMPANION
var companion_following := false
var companion_moves := 0
var companion_route := {}
var companion_arrival: Array[Vector2i] = []
var snare := Vector2i(-1, -1)
var snare_tripped_turn := -1
var hound_seen_turn := -1
var priest: Enemy
var priest_entry := NO_COMPANION
var priest_spawn_turn := -1
var priest_facing := Vector2i.LEFT
var priest_last_seen := NO_COMPANION
var priest_casts := 0
var priest_arrival: Array[Vector2i] = []
var walkable := {}
var visible := {}
var explored := {}
var enemies: Array[Enemy] = []
var supplies := {}
var remains: Dictionary[Vector2i, bool] = {}
var clues: Dictionary[Vector2i, String] = {}
var ice: Dictionary[Vector2i, bool] = {}
var firesteel_cell := Vector2i(-1, -1)
var has_firesteel := false
var fires: Dictionary[Vector2i, int] = {}
var smoke: Dictionary[Vector2i, bool] = {}
var messages: Array[String] = []


func new_run() -> void:
	rng.randomize()
	state = State.PLAYING
	depth = 1
	hp = MAX_HP
	suffocation = 0
	temperature = 0
	has_firesteel = false
	turns = 0
	messages.clear()
	_generate_home()
	_log("A scream outside jolts you awake. Head to the cave mouth (>).")


func move(direction: Vector2i) -> void:
	var target := player + direction
	if state != State.PLAYING or not walkable.has(target) or _corner_blocked(player, target):
		return

	var enemy := _enemy_at(target)
	if enemy != null:
		enemy.hp -= 2
		if enemy.hp <= 0:
			enemies.erase(enemy)
			if enemy == priest:
				priest = null
			_log("You defeat a %s." % enemy.species())
		else:
			_log("You hit a %s for 2." % enemy.species())
	else:
		player = target
		if at_home and player == stairs:
			turns += 1
			_generate_floor()
			_update_suffocation()
			_update_temperature()
			_log("You leave your den. Find the stairs and reach the surface.")
			return
		companion_following = true
		if player == firesteel_cell:
			has_firesteel = true
			firesteel_cell = Vector2i(-1, -1)
			_log("You pick up the firesteel. Press F to light a fire.")
		if supplies.has(player) and hp < MAX_HP:
			supplies.erase(player)
			var restored := mini(6, MAX_HP - hp)
			hp += restored
			_log("You drink a tonic and recover %d HP." % restored)

	_end_turn()


func wait_turn() -> void:
	if state == State.PLAYING:
		_end_turn()


func light_fire() -> void:
	if state != State.PLAYING or fires.has(player):
		return
	if not has_firesteel:
		const LOCKED_MESSAGE := "You need the firesteel to light a fire."
		if messages.is_empty() or messages[-1] != LOCKED_MESSAGE:
			_log(LOCKED_MESSAGE)
		return
	fires[player] = turns + 1
	_log("You light a fire. Smoke rises in 3 turns.")
	_end_turn()


func can_see_contents(cell: Vector2i) -> bool:
	return visible.has(cell) and not smoke.has(cell)


func use_stairs() -> void:
	if state != State.PLAYING or at_home or player != stairs:
		return
	turns += 1
	if depth == LAST_FLOOR:
		state = State.ESCAPED
		_log("You climb out and see daylight.")
	else:
		depth += 1
		_generate_floor()
		_update_suffocation()
		_update_temperature()
		_log("You enter floor %d." % depth)


func _clear_map() -> void:
	walkable.clear()
	visible.clear()
	explored.clear()
	enemies.clear()
	supplies.clear()
	remains.clear()
	clues.clear()
	ice.clear()
	firesteel_cell = Vector2i(-1, -1)
	fires.clear()
	smoke.clear()
	companion = NO_COMPANION
	companion_following = false
	companion_moves = 0
	companion_route.clear()
	companion_arrival.clear()
	snare = Vector2i(-1, -1)
	snare_tripped_turn = -1
	hound_seen_turn = -1
	priest = null
	priest_entry = NO_COMPANION
	priest_spawn_turn = -1
	priest_facing = Vector2i.LEFT
	priest_last_seen = NO_COMPANION
	priest_casts = 0
	priest_arrival.clear()


func _generate_home() -> void:
	_clear_map()
	at_home = true
	_read_layout(HOME_MAP)
	_update_vision()


func _read_layout(layout: Array) -> void:
	var size := Vector2i(layout[0].length(), layout.size())
	var origin := (SIZE - size) / Vector2i(2, 2)
	for y in range(size.y):
		for x in range(size.x):
			var tile: String = layout[y][x]
			if tile == "#":
				continue
			var cell := origin + Vector2i(x, y)
			walkable[cell] = true
			match tile:
				"g": player = cell
				"c": companion = cell
				">": stairs = cell
				TRAP_GLYPH: snare = cell
				FIRESTEEL_GLYPH: firesteel_cell = cell
				"d": enemies.append(Enemy.new(cell, 3, Role.HOUND))
				"p": priest_entry = cell
				"!": supplies[cell] = true
				"=": ice[cell] = true
				CORPSE_GLYPH: remains[cell] = true
				"A", "B", "C":
					remains[cell] = true
					clues[cell] = CLUE_TEXT[tile]


func nearby_clue() -> Vector2i:
	var nearest := NO_COMPANION
	var best_distance := 5
	for cell: Vector2i in clues:
		var distance := player.distance_squared_to(cell)
		if distance < best_distance and can_see_contents(cell):
			nearest = cell
			best_distance = distance
	return nearest


func _generate_floor() -> void:
	_clear_map()
	at_home = false
	if depth == 1:
		_read_layout(FIRST_FLOOR_MAP)
		_update_vision()
		_record_hound_sighting()
		companion_route = _distances_from(snare)
		_build_companion_arrival()
		return
	var centers: Array[Vector2i] = []
	var rooms: Array[Rect2i] = []

	for sector: Vector2i in ROOM_ORDER:
		var room_size := Vector2i(rng.randi_range(7, 12), rng.randi_range(4, 8))
		var offset := Vector2i(
			rng.randi_range(1, SECTOR.x - room_size.x - 1),
			rng.randi_range(1, SECTOR.y - room_size.y - 1)
		)
		var room := Rect2i(sector * SECTOR + offset, room_size)
		rooms.append(room)
		for y in range(room.position.y, room.end.y):
			for x in range(room.position.x, room.end.x):
				walkable[Vector2i(x, y)] = true
		var center := room.get_center()
		if not centers.is_empty():
			_connect(centers[-1], center)
		centers.append(center)

	_connect(centers[1], centers[4])
	player = centers[0]
	stairs = centers[-1]
	for index in range(1, rooms.size()):
		var room := rooms[index]
		if index % 2 == 1:
			supplies[Vector2i(room.end.x - 1, room.position.y)] = true
	_update_vision()
	_scatter_remains(rooms)


func _scatter_remains(rooms: Array[Rect2i]) -> void:
	for room in rooms:
		var spots := [
			room.position + Vector2i(1, 0),
			Vector2i(room.position.x + 1, room.end.y - 2),
			room.end - Vector2i(2, 1),
		]
		for cell: Vector2i in spots:
			if cell in [player, companion, snare, stairs] or ice.has(cell) or supplies.has(cell) or _enemy_at(cell) != null:
				continue
			remains[cell] = true


func _connect(start: Vector2i, finish: Vector2i) -> void:
	var corner := Vector2i(finish.x, start.y)
	if rng.randi_range(0, 1) == 0:
		corner = Vector2i(start.x, finish.y)
	_carve_line(start, corner)
	_carve_line(corner, finish)


func _carve_line(start: Vector2i, finish: Vector2i) -> void:
	var cursor := start
	var step := (finish - start).sign()
	while cursor != finish:
		walkable[cursor] = true
		cursor += step
	walkable[finish] = true


func _enemy_at(cell: Vector2i) -> Enemy:
	for enemy in enemies:
		if enemy.cell == cell:
			return enemy
	return null


func _end_turn() -> void:
	turns += 1
	_update_smoke()
	_update_suffocation()
	_update_temperature()
	if state == State.DEAD:
		return
	_update_vision()
	if companion_following and companion != NO_COMPANION and snare_tripped_turn < 0:
		_advance_companion()
	var distances := _distances_from(player)
	for enemy in enemies:
		if enemy == priest:
			if turns > priest_spawn_turn:
				_advance_priest()
			if state == State.DEAD:
				break
			continue
		if not _enemy_can_pursue(enemy):
			continue
		var difference := enemy.cell - player
		if absi(difference.x) + absi(difference.y) == 1:
			var damage := 1 if depth == 1 else 2
			hp = maxi(0, hp - damage)
			_log("A %s hits you for %d." % [enemy.species(), damage])
			if hp == 0:
				state = State.DEAD
				_log("You fall in the dark.")
				break
			continue

		var best_distance: int = distances[enemy.cell]
		var destination := enemy.cell
		for direction: Vector2i in DIRECTIONS:
			var candidate := enemy.cell + direction
			var distance: int = distances.get(candidate, best_distance)
			if distance < best_distance and candidate != companion and _enemy_at(candidate) == null:
				best_distance = distance
				destination = candidate
		enemy.cell = destination
	if state == State.PLAYING:
		_record_hound_sighting()
		if snare_tripped_turn >= 0 and hound_seen_turn >= 0 and turns > hound_seen_turn and priest_spawn_turn < 0:
			_summon_priest()


func _record_hound_sighting() -> void:
	if hound_seen_turn >= 0:
		return
	for enemy in enemies:
		if enemy.role == Role.HOUND and can_see_contents(enemy.cell):
			hound_seen_turn = turns
			return


func _enemy_can_pursue(enemy: Enemy) -> bool:
	if enemy.role != Role.HOUND:
		return can_see_contents(enemy.cell)

	var spotted := not smoke.has(player) \
		and enemy.cell.distance_squared_to(player) <= HOUND_SIGHT_RADIUS * HOUND_SIGHT_RADIUS \
		and _can_see(enemy.cell, player)
	if spotted != enemy.pursuing:
		_log("The hound spots you!" if spotted else "The hound loses sight of you.")
		enemy.pursuing = spotted
	return spotted


func priest_sees(cell: Vector2i) -> bool:
	if priest == null:
		return false
	var offset := cell - priest.cell
	var forward := offset.x * priest_facing.x + offset.y * priest_facing.y
	var sideways := absi(offset.x * priest_facing.y - offset.y * priest_facing.x)
	return forward > 0 and sideways <= forward \
		and offset.length_squared() <= PRIEST_SIGHT_RADIUS * PRIEST_SIGHT_RADIUS \
		and not _blocks(cell, true) and _can_see(priest.cell, cell)


func _summon_priest() -> void:
	if priest_entry == NO_COMPANION or can_see_contents(priest_entry) or _enemy_at(priest_entry) != null:
		return
	var parent := {snare: snare}
	var pending: Array[Vector2i] = [snare]
	var index := 0
	while index < pending.size() and not parent.has(priest_entry):
		var cell := pending[index]
		index += 1
		for direction: Vector2i in DIRECTIONS:
			var next := cell + direction
			if walkable.has(next) and next != player and not parent.has(next) and _enemy_at(next) == null:
				parent[next] = cell
				pending.append(next)
	if not parent.has(priest_entry):
		return

	priest = Enemy.new(priest_entry, 20, Role.PRIEST)
	priest_spawn_turn = turns
	priest_facing = parent[priest_entry] - priest_entry
	enemies.append(priest)
	var cursor := priest_entry
	while cursor != snare:
		priest_arrival.append(cursor)
		cursor = parent[cursor]
	_log("Footsteps answer the scream. A priest is coming.")


func move_priest_during_arrival(cell: Vector2i) -> void:
	priest_facing = cell - priest.cell
	priest.cell = cell


func _advance_priest() -> void:
	if priest_sees(player):
		if not priest.pursuing:
			_log("The priest sees you and raises a hand.")
		elif priest.cell.distance_squared_to(player) <= _priest_spell_range_squared():
			_cast_priest_spell()
			priest_last_seen = player
			return
		priest.pursuing = true
		priest_last_seen = player
	elif priest.pursuing:
		priest.pursuing = false
		_log("The priest loses sight of you.")

	if priest.cell == priest_last_seen:
		priest_last_seen = NO_COMPANION
	var target := snare if priest_last_seen == NO_COMPANION else priest_last_seen
	if priest.cell == target or (target == snare and priest.cell.distance_squared_to(snare) == 1):
		priest_facing = Vector2i(-priest_facing.y, priest_facing.x)
		return
	var distances := _distances_from(target)
	var current_distance: int = distances[priest.cell]
	for direction: Vector2i in DIRECTIONS:
		var next := priest.cell + direction
		if next != player and distances.get(next, current_distance) < current_distance and _enemy_at(next) == null:
			priest.cell = next
			priest_facing = direction
			return


func _priest_spell_range_squared() -> int:
	return 16 if priest_casts % 2 == 0 else 25


func _cast_priest_spell() -> void:
	var spell := "Smite" if priest_casts % 2 == 0 else "Judgment"
	priest_casts += 1
	hp = maxi(0, hp - PRIEST_SPELL_DAMAGE)
	_log("The priest casts %s for %d damage." % [spell, PRIEST_SPELL_DAMAGE])
	if hp == 0:
		state = State.DEAD
		_log("The priest strikes you down.")


func _build_companion_arrival() -> void:
	var parent := {companion: companion}
	var pending: Array[Vector2i] = [companion]
	var entrance := NO_COMPANION
	var index := 0
	while index < pending.size():
		var cell := pending[index]
		index += 1
		if not visible.has(cell):
			entrance = cell
			break
		for direction: Vector2i in DIRECTIONS:
			var next := cell + direction
			if walkable.has(next) and next != player and not parent.has(next) and _enemy_at(next) == null:
				parent[next] = cell
				pending.append(next)

	if entrance == NO_COMPANION:
		return
	while entrance != companion:
		companion_arrival.append(entrance)
		entrance = parent[entrance]
	companion_arrival.append(companion)


func _update_suffocation() -> void:
	if not smoke.has(player):
		suffocation = maxi(0, suffocation - 1)
		return

	suffocation = mini(SUFFOCATION_LIMIT, suffocation + 1)
	if suffocation == SUFFOCATION_LIMIT:
		hp -= 1
		_log("You gasp in the smoke and lose 1 HP.")
		if hp == 0:
			state = State.DEAD
			_log("You suffocate in the smoke.")


func _update_temperature() -> void:
	var near_fire := false
	var near_ice := false
	for y in range(-1, 2):
		for x in range(-1, 2):
			var cell := player + Vector2i(x, y)
			near_fire = near_fire or (fires.has(cell) and turns - fires[cell] < SMOKE_DELAY)
			near_ice = near_ice or ice.has(cell)
	var change := int(near_fire) - int(near_ice)
	if change == 0:
		temperature -= signi(temperature)
	else:
		temperature = clampi(temperature + change, -TEMPERATURE_LIMIT, TEMPERATURE_LIMIT)


func _companion_step(origin: Vector2i) -> Vector2i:
	var current_distance: int = companion_route[origin]
	for direction: Vector2i in DIRECTIONS:
		var candidate := origin + direction
		if companion_route.get(candidate, current_distance) < current_distance \
				and candidate != player and _enemy_at(candidate) == null:
			return candidate
	return origin


func _advance_companion() -> void:
	companion = _companion_step(companion)
	companion_moves += 1
	if companion == snare:
		snare_tripped_turn = turns
		companion = NO_COMPANION
		companion_following = false
		_log("The snare yanks your companion up. One scream, then silence.")
	elif companion == stairs:
		companion = NO_COMPANION


func _update_smoke() -> void:
	smoke.clear()
	for origin: Vector2i in fires.keys():
		var age := turns - fires[origin]
		if age >= SMOKE_DELAY + SMOKE_DURATION:
			fires.erase(origin)
			continue
		if age < SMOKE_DELAY:
			continue
		smoke[origin] = true
		if age == SMOKE_DELAY:
			continue
		for y in range(-1, 2):
			for x in range(-1, 2):
				var offset := Vector2i(x, y)
				var cell := origin + offset
				if offset == Vector2i.ZERO or not walkable.has(cell):
					continue
				if age == SMOKE_DELAY + 1 and absi(x) + absi(y) > 1:
					continue
				if not _corner_blocked(origin, cell):
					smoke[cell] = true


func _corner_blocked(from: Vector2i, to: Vector2i, smoke_blocks := false) -> bool:
	if from.x == to.x or from.y == to.y:
		return false
	var side_a := Vector2i(to.x, from.y)
	var side_b := Vector2i(from.x, to.y)
	return _blocks(side_a, smoke_blocks) and _blocks(side_b, smoke_blocks)


func _blocks(cell: Vector2i, smoke_blocks: bool) -> bool:
	return not walkable.has(cell) or (smoke_blocks and smoke.has(cell))


func _distances_from(origin: Vector2i) -> Dictionary:
	var distances := { origin: 0 }
	var pending: Array[Vector2i] = [origin]
	var index := 0
	while index < pending.size():
		var cell := pending[index]
		index += 1
		for direction: Vector2i in DIRECTIONS:
			var neighbor := cell + direction
			if walkable.has(neighbor) and not distances.has(neighbor):
				distances[neighbor] = distances[cell] + 1
				pending.append(neighbor)
	return distances


func _update_vision() -> void:
	visible.clear()
	for y in range(maxi(0, player.y - SIGHT_RADIUS), mini(SIZE.y, player.y + SIGHT_RADIUS + 1)):
		for x in range(maxi(0, player.x - SIGHT_RADIUS), mini(SIZE.x, player.x + SIGHT_RADIUS + 1)):
			var cell := Vector2i(x, y)
			if (cell - player).length_squared() <= SIGHT_RADIUS * SIGHT_RADIUS and _can_see(player, cell):
				visible[cell] = true
				explored[cell] = true


func _can_see(origin: Vector2i, target: Vector2i) -> bool:
	if smoke.has(origin):
		return target == origin
	var cursor := origin
	var delta := (target - origin).abs()
	var step := (target - origin).sign()
	var error := delta.x - delta.y
	while cursor != target:
		var next := cursor
		var doubled := 2 * error
		if doubled > -delta.y:
			error -= delta.y
			next.x += step.x
		if doubled < delta.x:
			error += delta.x
			next.y += step.y
		if _corner_blocked(cursor, next, true):
			return false
		cursor = next
		if cursor != target and _blocks(cursor, true):
			return false
	return true


func _log(message: String) -> void:
	messages.append(message)
	if messages.size() > 3:
		messages.pop_front()
