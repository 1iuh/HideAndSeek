extends Node
## 法师的法术特效：火球、闪电，以及通用的火星爆散 burst()。
## 这里只管画面和光；伤害、消息、回合流转都回调 main.gd（game）：
##   game.hurt() 命中玩家、game.say() 显示消息、game.shake() 震屏、game.cast_done() 这个法术放完了。
## 闪电的状态只有一份，同一时刻只能有一道闪电（main.gd 的 cast_queue 保证一个接一个放）。
## 由 main.gd 每帧调用 update()（在 LightSystem 推送光源参数之前）。

const GridLight = preload("res://lighting/grid_light.gd")
const FIREBALL_SPEED := 8.0         # 格/秒
const BOLT_DUR := 0.52              # 一道闪电持续多久（秒）

var game                            # main.gd
var cell := 28.0

var _fireball_light: GridLight
var _bolt_t := -1.0                 # 闪电开始后的时间；-1 表示没有闪电
var _bolt_from := Vector2.ZERO
var _bolt_to := Vector2.ZERO
var _bolt_lights: Array[GridLight] = []
var _bolt_lines: Array[Line2D] = []
var _bolt_regen := 0.0


func setup(main_game, cell_px: float) -> void:
	game = main_game
	cell = cell_px


## 每帧：火球闪烁、闪电频闪
func update(delta: float, t: float) -> void:
	if is_instance_valid(_fireball_light):
		_fireball_light.energy = 1.8 * (1.0 + 0.12 * sin(t * 31.0) + 0.08 * sin(t * 17.0))
	_update_bolt(delta)


## 重新开始：清掉正在播放的闪电
func reset() -> void:
	for l in _bolt_lights:
		l.queue_free()
	_bolt_lights.clear()
	_clear_bolt_lines()
	_bolt_t = -1.0
	game.lights.ambient = game.ambient_base


# ---------------------------------------------------------------- 火球

## delay 秒后从 from 发一颗火球飞向 to（world 像素坐标）
func fireball(from: Vector2, to: Vector2, delay: float) -> void:
	get_tree().create_timer(delay).timeout.connect(func(): _spawn_fireball(from, to))


func _spawn_fireball(from: Vector2, to: Vector2) -> void:
	var dir := (to - from).normalized()
	var fb := Node2D.new()
	fb.position = from
	game.world.add_child(fb)

	# 发光的核心：用光照纹理本身当一个小光球，叠加混合
	var core := Sprite2D.new()
	core.texture = game.light_tex
	core.scale = Vector2.ONE * (cell * 1.1 / 512.0)
	core.modulate = Color(1.0, 0.78, 0.45)
	core.material = game.add_mat
	fb.add_child(core)

	# 火球的光：跟着火球移动、投射阴影
	_fireball_light = game.lights.add_light(Color(1.0, 0.46, 0.16), 4.6, 1.8)
	_fireball_light.follow = fb

	# 拖尾火星（local_coords = false，粒子留在世界里，形成尾巴）
	var trail := CPUParticles2D.new()
	trail.amount = 48
	trail.lifetime = 0.45
	trail.local_coords = false
	trail.direction = -dir
	trail.spread = 30.0
	trail.gravity = Vector2.ZERO
	trail.initial_velocity_min = 15.0
	trail.initial_velocity_max = 45.0
	trail.damping_min = 20.0
	trail.damping_max = 40.0
	trail.scale_amount_min = 2.0
	trail.scale_amount_max = 4.0
	trail.color_ramp = _fade_gradient(Color(1.0, 0.7, 0.3))
	trail.material = game.add_mat
	fb.add_child(trail)

	var dur := from.distance_to(to) / (FIREBALL_SPEED * cell)
	var tw := create_tween()
	tw.tween_property(fb, "position", to, dur)
	tw.finished.connect(func(): _explode(fb, trail, to))


func _explode(fb: Node2D, trail: CPUParticles2D, pos: Vector2) -> void:
	# 火球消失，但让拖尾粒子自然消散
	if is_instance_valid(_fireball_light):
		_fireball_light.queue_free()
	_fireball_light = null
	for c in fb.get_children():
		if c is Sprite2D:
			c.queue_free()
	trail.emitting = false
	get_tree().create_timer(0.6).timeout.connect(fb.queue_free)

	# 爆炸闪光：一个很亮的光源，迅速变大、变暗
	var boom: GridLight = game.lights.add_light(Color(1.0, 0.6, 0.25), 3.2, 2.6)
	boom.position = pos
	var tw := create_tween().set_parallel(true)
	tw.tween_property(boom, "energy", 0.0, 0.65).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(boom, "radius", boom.radius * 1.9, 0.65) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(boom.queue_free)

	burst(pos, 30, Color(1.0, 0.68, 0.3), 160.0)
	game.shake(0.26)

	var hit_cell := Vector2i(floori(pos.x / cell), floori(pos.y / cell))
	if hit_cell == game.player_cell:
		game.hurt("火球", Color(1.0, 0.42, 0.24))
	else:
		game.say("火球砸在墙上炸开了。")
	game.cast_done()


## 一圈向外炸开、慢慢熄灭的火星（叠加混合）
func burst(pos: Vector2, count: int, col: Color, speed: float) -> void:
	var p := CPUParticles2D.new()
	p.position = pos
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = count
	p.lifetime = 0.7
	p.spread = 180.0
	p.gravity = Vector2.ZERO
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.damping_min = speed * 1.5
	p.damping_max = speed * 2.5
	p.scale_amount_min = 2.0
	p.scale_amount_max = 4.0
	p.color_ramp = _fade_gradient(col)
	p.material = game.add_mat
	p.emitting = true
	game.world.add_child(p)
	get_tree().create_timer(1.0).timeout.connect(p.queue_free)


func _fade_gradient(col: Color) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 1.0])
	g.colors = PackedColorArray([col, Color(col.r, col.g * 0.5, col.b * 0.3, 0.0)])
	return g


# ---------------------------------------------------------------- 闪电

## delay 秒后从 from 劈一道闪电到 to（world 像素坐标）
func bolt(from: Vector2, to: Vector2, delay: float) -> void:
	get_tree().create_timer(delay).timeout.connect(func(): start_bolt(from, to))


## 立刻开始一道闪电（测试脚本也直接调它）
func start_bolt(from: Vector2, to: Vector2) -> void:
	_bolt_from = from
	_bolt_to = to
	_bolt_t = 0.0
	_bolt_regen = 0.0
	# 沿着电弧放一串冷白色光源：整条路径周围都会被照亮，柱子会投出好几条影子
	var k: int = max(1, roundi(from.distance_to(to) / cell / 1.8))
	for i in range(k + 1):
		var is_end := i == k
		var l: GridLight = game.lights.add_light(Color(0.82, 0.88, 1.0) if is_end else Color(0.6, 0.75, 1.0), 5.2 if is_end else 4.6, 0.0)
		l.position = from.lerp(to, float(i) / k)
		l.set_meta("end", is_end)
		_bolt_lights.append(l)
	# 命中
	burst(to, 24, Color(0.8, 0.88, 1.0), 140.0)
	game.shake(0.2)
	game.hurt("闪电", Color(0.74, 0.84, 1.0))


func is_bolt_active() -> bool:
	return _bolt_t >= 0.0


## 频闪的亮度曲线：猛亮 → 暗 → 再亮 → 慢慢熄灭
func _bolt_envelope(a: float) -> float:
	if a < 0.12:
		return 1.0
	if a < 0.2:
		return 0.2
	if a < 0.34:
		return 0.95
	if a < 0.4:
		return 0.35
	return 0.85 * pow(1.0 - (a - 0.4) / 0.6, 1.6)


func _update_bolt(delta: float) -> void:
	if _bolt_t < 0.0:
		return
	_bolt_t += delta
	var a := _bolt_t / BOLT_DUR
	if a >= 1.0:
		for l in _bolt_lights:
			l.queue_free()
		_bolt_lights.clear()
		_clear_bolt_lines()
		_bolt_t = -1.0
		game.lights.ambient = game.ambient_base
		game.cast_done()
		return
	var be := _bolt_envelope(a)
	for l in _bolt_lights:
		l.energy = (2.6 if l.get_meta("end") else 2.0) * be
	# 环境光也一起闪一下：整个房间被照亮的感觉
	game.lights.ambient = game.ambient_base.lerp(Color(0.42, 0.47, 0.66), be * 0.6)
	_bolt_regen -= delta
	if _bolt_regen <= 0.0:
		_bolt_regen = randf_range(0.045, 0.075)
		_build_bolt_lines()
	for ln in _bolt_lines:
		ln.modulate.a = be


func _clear_bolt_lines() -> void:
	for ln in _bolt_lines:
		ln.queue_free()
	_bolt_lines.clear()


## 重新随机一条折线电弧（加 2~3 条分叉），每层画三遍：外层光晕、中层、白色内芯
func _build_bolt_lines() -> void:
	_clear_bolt_lines()
	var d := _bolt_to - _bolt_from
	var len_cells := d.length() / cell
	var u := d.normalized()
	var perp := Vector2(-u.y, u.x)
	var n: int = max(5, ceili(len_cells * 2.4))
	var main := PackedVector2Array()
	for i in range(n + 1):
		var tt := float(i) / n
		var off := 0.0 if (i == 0 or i == n) else randf_range(-0.4, 0.4) * sin(PI * tt)
		main.append(_bolt_from + d * tt + perp * off * cell)
	var paths: Array = [[main, 1.0]]
	for j in range(2 + (1 if randf() < 0.5 else 0)):
		var p: Vector2 = main[int(n * randf_range(0.2, 0.75))]
		var ang := u.angle() + (1.0 if randf() < 0.5 else -1.0) * randf_range(0.45, 0.95)
		var blen := randf_range(1.0, 2.6) * cell
		var br := PackedVector2Array([p])
		for i in range(4):
			p += Vector2.from_angle(ang) * blen / 4.0 + Vector2(randf_range(-0.12, 0.12), randf_range(-0.12, 0.12)) * cell
			br.append(p)
		paths.append([br, 0.55])
	var layers := [[0.5, Color(0.43, 0.59, 1.0, 0.3)], [0.18, Color(0.73, 0.82, 1.0, 0.85)], [0.06, Color(1, 1, 1, 1)]]
	for layer in layers:
		for path in paths:
			var ln := Line2D.new()
			ln.points = path[0]
			ln.width = cell * float(layer[0]) * float(path[1])
			ln.default_color = layer[1]
			ln.joint_mode = Line2D.LINE_JOINT_ROUND
			ln.begin_cap_mode = Line2D.LINE_CAP_ROUND
			ln.end_cap_mode = Line2D.LINE_CAP_ROUND
			ln.material = game.add_mat
			game.fx_root.add_child(ln)
			_bolt_lines.append(ln)
