extends Node2D
## 烟雾：按回合模拟每格浓度，并画出来。放在 fx_root 里（光照合成之后）。
##
## 模拟（每回合一次，step_turn）：
##   - 烟雾弹在投下的格子持续冒烟 EMIT_TURNS 回合，每回合加 EMIT 浓度
##   - 扩散：每格和上下左右的非墙格交换浓度（总量守恒），所以烟会顺着走廊流动、不会穿墙
##   - 消散：每回合整体乘 DECAY，太淡的直接清零
## 浓度每回合交给 LightSystem.set_smoke()，烟挡光、挡视线都在那边算（画面和逻辑用同一份数据）。
## 画面上的浓度（_shown）会在 0.3 秒左右平滑过渡到新值，只影响烟的样子，不影响挡光和视线。

const SMOKE_SHADER = preload("res://effects/smoke.gdshader")
const EMIT := 3.0                   # 冒烟格每回合增加的浓度
const EMIT_TURNS := 4               # 一颗烟雾弹冒几回合
const DIFFUSION := 0.2              # 每一小步的扩散速度（< 0.25 才稳定）
const DIFFUSE_STEPS := 3            # 每回合扩散几小步（越多烟铺得越快越大）
const DECAY := 0.9                  # 每回合剩下多少
const MIN_DENSITY := 0.02           # 低于这个直接清零

var density := PackedFloat32Array() # 逻辑浓度，按 y * 宽 + x 排列，可以 > 1（冒烟格）
var _shown := PackedFloat32Array()  # 画面浓度（0~1，平滑过渡）
var _emitters: Array = []           # [{cell, turns}]
var _map_size := Vector2i.ZERO
var _cell := 28.0
var _is_wall: Callable
var _lights                         # LightSystem
var _img: Image
var _tex: ImageTexture
var _mat: ShaderMaterial


func setup(map_size: Vector2i, cell: float, is_wall: Callable, lights) -> void:
	_map_size = map_size
	_cell = cell
	_is_wall = is_wall
	_lights = lights
	density.resize(map_size.x * map_size.y)
	_shown.resize(map_size.x * map_size.y)
	_img = Image.create(map_size.x, map_size.y, false, Image.FORMAT_R8)
	_tex = ImageTexture.create_from_image(_img)
	_mat = ShaderMaterial.new()
	_mat.shader = SMOKE_SHADER
	_mat.set_shader_parameter("density_tex", _tex)
	_mat.set_shader_parameter("light_buf", lights.light_buffer)
	_mat.set_shader_parameter("map_px", Vector2(map_size) * cell)
	_mat.set_shader_parameter("cell_px", cell)
	_mat.set_shader_parameter("canvas_size", lights.get_viewport().get_visible_rect().size)
	material = _mat
	visible = false


## 在格子 c 投下一颗烟雾弹（下一次 step_turn 开始冒烟）
func emit(c: Vector2i) -> void:
	_emitters.append({"cell": c, "turns": EMIT_TURNS})


## 过一回合：冒烟 → 扩散 → 消散，然后把浓度交给光照系统
func step_turn() -> void:
	var w := _map_size.x
	var alive: Array = []
	for e in _emitters:
		var c: Vector2i = e["cell"]
		if not _is_wall.call(c):
			density[c.y * w + c.x] += EMIT
		e["turns"] -= 1
		if e["turns"] > 0:
			alive.append(e)
	_emitters = alive

	for step in DIFFUSE_STEPS:
		_diffuse()
	for i in density.size():
		var v := density[i] * DECAY
		density[i] = v if v >= MIN_DENSITY else 0.0
	_lights.set_smoke(density)


## 扩散一小步：每格和上下左右的非墙格按浓度差交换（总量守恒）
func _diffuse() -> void:
	var w := _map_size.x
	var next := density.duplicate()
	for y in _map_size.y:
		for x in w:
			var i := y * w + x
			var c := Vector2i(x, y)
			if _is_wall.call(c):
				next[i] = 0.0
				continue
			var flow := 0.0
			for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var nb: Vector2i = c + dir
				if not _is_wall.call(nb):
					flow += density[nb.y * w + nb.x] - density[i]
			next[i] = density[i] + DIFFUSION * flow
	density = next


func clear() -> void:
	density.fill(0.0)
	_shown.fill(0.0)
	_emitters.clear()
	_lights.set_smoke(density)


## 某格变成墙时调用：那一格的烟清掉
func clear_cell(c: Vector2i) -> void:
	density[c.y * _map_size.x + c.x] = 0.0
	_lights.set_smoke(density)


func density_at(c: Vector2i) -> float:
	if c.x < 0 or c.y < 0 or c.x >= _map_size.x or c.y >= _map_size.y:
		return 0.0
	return density[c.y * _map_size.x + c.x]


func _process(delta: float) -> void:
	if not visible and not _lights._smoke_any:
		return    # 没有烟：什么都不做
	var k := 1.0 - exp(-delta * 8.0)
	var any := false
	var bytes := PackedByteArray()
	bytes.resize(_shown.size())
	for i in _shown.size():
		var v := lerpf(_shown[i], minf(density[i], 1.0), k)
		if v < 0.002:
			v = 0.0
		_shown[i] = v
		bytes[i] = roundi(v * 255.0)
		if v > 0.0:
			any = true
	visible = any
	if not any:
		return
	_img.set_data(_map_size.x, _map_size.y, false, Image.FORMAT_R8, bytes)
	_tex.update(_img)
	var a: Color = _lights.ambient
	_mat.set_shader_parameter("ambient", Vector3(a.r, a.g, a.b))


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, Vector2(_map_size) * _cell), Color.WHITE)
