extends Node
## 自己做的 2D 光照：不用 Godot 的 PointLight2D / LightOccluder2D / CanvasModulate，
## 所以没有"每个 CanvasItem 最多 16 盏灯"的限制，光源数量只受性能约束。
##
## 流程：
##   1. 光照缓冲：一个半分辨率、HDR 的 SubViewport。每个光源（grid_light.gd）是里面的一个精灵，
##      用 light.gdshader 叠加画进去；SubViewport 里的 root 节点跟 world 保持同样的偏移（含震屏）。
##   2. 阴影：wall_mask 是一张小图（每格 MASK_RES×MASK_RES 像素），墙 = 1，朝向空地的一面向内缩 inset。
##      光源 shader 从像素朝光源步进采样它，碰到墙就变暗。地形改变时调用 update_cell() 更新遮罩。
##   3. 合成：world 之上一层全屏 ColorRect（light_composite.gdshader）：画面 × (环境光 + 光照缓冲)。
##      在它之后的 CanvasLayer（fx、HUD）不受光照影响。
##   3.5 烟：smoke_mask 是每格一个像素的烟浓度图（0~1，双线性采样）。光步进时把沿途浓度累加，
##      最后乘 exp(-SMOKE_K × 光学厚度)。烟由 smoke.gd 模拟，每回合调用 set_smoke() 更新。
##   4. 游戏逻辑用同一套判定：ray_transmittance() 在 CPU 上用和 shader 完全相同的采样点读同样的遮罩，
##      light_at() 用同一条衰减曲线把光叠起来。所以"法师看不看得见你"、"这一格有多亮"
##      和画面上的光影是一致的（以硬阴影为准；柔和阴影只是在边界两侧晕开几个像素）。

const GridLight = preload("res://lighting/grid_light.gd")
const LIGHT_SHADER = preload("res://lighting/light.gdshader")
const COMPOSITE_SHADER = preload("res://lighting/light_composite.gdshader")
const MASK_RES := 8                 # 遮罩：每格多少像素
const BUFFER_SCALE := 0.5           # 光照缓冲的分辨率（相对屏幕）
const STEP_PX := 3.0                # 阴影步进距离（像素），shader 和 ray_clear() 共用
## 采样点读遮罩前加的一个很小、不整齐的偏移（像素）。格子中心、墙的位置都是整齐的数，
## 不加的话采样点经常正好落在遮罩像素的边界上，GPU（32 位浮点）和 CPU（64 位）取整会不一样。
const EDGE_BIAS := 0.0137
const SMOKE_K := 1.5                # 穿过一格满浓度的烟，光学厚度是多少（光剩 e^-1.5 ≈ 22%）
const SIGHT_MIN := 0.5              # 视线判定：光穿过墙和烟后剩下不到这么多，就算看不见

var ambient := Color(0.1, 0.1, 0.1)
var soft := true                    # 柔和阴影（K 键切换）
var lights: Array = []              # [GridLight]
var light_buffer: ViewportTexture   # 别的 shader（比如河面）可以读它

var _world: Node2D
var _cell := 28.0
var _map_size := Vector2i.ZERO
var _is_wall: Callable              # func(Vector2i) -> bool
var _inset := 0.35                  # 墙朝向空地的一面向内缩多少格（让墙面也能被照亮）
var _is_trunk: Callable             # func(Vector2i) -> bool：树，遮罩里只画中间一个圆（可以不传）
var _trunk_radius := 0.33           # 树干半径（格）
var _light_tex: GradientTexture2D   # 光源衰减纹理（径向渐变，宽高相等）
var _falloff: Gradient              # 同一条衰减曲线，light_at() 在 CPU 上用
var _sub: SubViewport
var _root: Node2D
var _composite_mat: ShaderMaterial
var _mask_img: Image
var _mask_tex: ImageTexture
var _mask_bytes: PackedByteArray    # 遮罩的 CPU 副本（R8，一个字节一个像素），ray_clear() 读它
var _mask_w := 0
var _mask_h := 0
var _smoke_img: Image               # 每格一个像素的烟浓度（R8）
var _smoke_tex: ImageTexture
var _smoke_bytes: PackedByteArray   # 烟浓度的 CPU 副本，和上传给 GPU 的是同一份数据
var _smoke_any := false             # 没有烟时 CPU 跳过烟的采样


## composite_layer：合成层的 CanvasLayer 序号，要比 world 高、比 fx/HUD 低
func setup(world: Node2D, map_size: Vector2i, cell: float, is_wall: Callable, inset: float,
		light_tex: GradientTexture2D, composite_layer: int, is_trunk := Callable(), trunk_radius := 0.33) -> void:
	_world = world
	_is_trunk = is_trunk
	_trunk_radius = trunk_radius
	_map_size = map_size
	_cell = cell
	_is_wall = is_wall
	_inset = inset
	_light_tex = light_tex
	_falloff = light_tex.gradient

	_sub = SubViewport.new()
	_sub.size = Vector2i((get_viewport().get_visible_rect().size * BUFFER_SCALE).ceil())
	_sub.transparent_bg = true      # 清成全黑（0），光源叠加上去
	_sub.use_hdr_2d = true          # 浮点缓冲，亮度可以超过 1
	_sub.disable_3d = true
	_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_sub)
	_root = Node2D.new()
	_sub.add_child(_root)
	light_buffer = _sub.get_texture()

	_mask_w = map_size.x * MASK_RES
	_mask_h = map_size.y * MASK_RES
	_mask_img = Image.create(_mask_w, _mask_h, false, Image.FORMAT_R8)
	for y in map_size.y:
		for x in map_size.x:
			_paint_cell(Vector2i(x, y))
	_mask_tex = ImageTexture.create_from_image(_mask_img)
	_mask_bytes = _mask_img.get_data()

	_smoke_img = Image.create(map_size.x, map_size.y, false, Image.FORMAT_R8)
	_smoke_tex = ImageTexture.create_from_image(_smoke_img)
	_smoke_bytes = _smoke_img.get_data()

	var layer := CanvasLayer.new()
	layer.layer = composite_layer
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_composite_mat = ShaderMaterial.new()
	_composite_mat.shader = COMPOSITE_SHADER
	_composite_mat.set_shader_parameter("light_buf", light_buffer)
	rect.material = _composite_mat
	layer.add_child(rect)


func add_light(col: Color, radius_cells: float, energy: float) -> GridLight:
	var l: GridLight = GridLight.new()
	l.texture = _light_tex
	l.color = col
	l.energy = energy
	l.radius = radius_cells * _cell
	var mat := ShaderMaterial.new()
	mat.shader = LIGHT_SHADER
	apply_march_params(mat)
	l.material = mat
	_root.add_child(l)
	lights.append(l)
	return l


## 把阴影步进要用的参数（墙遮罩、烟、步长……）设到材质上。光源和玩家视野（fov.gd）共用
func apply_march_params(mat: ShaderMaterial) -> void:
	mat.set_shader_parameter("wall_mask", _mask_tex)
	mat.set_shader_parameter("wall_mask_hard", _mask_tex)
	mat.set_shader_parameter("map_px", Vector2(_map_size) * _cell)
	mat.set_shader_parameter("step_px", STEP_PX)
	mat.set_shader_parameter("edge_bias", EDGE_BIAS)
	mat.set_shader_parameter("smoke_mask", _smoke_tex)
	mat.set_shader_parameter("smoke_k", SMOKE_K)
	mat.set_shader_parameter("cell_px", _cell)


## 光照缓冲的像素尺寸（视野缓冲用同样大小）
func buffer_size() -> Vector2i:
	return _sub.size


## 某一格变成墙 / 不再是墙之后调用：重画这一格和周围 8 格的遮罩（inset 取决于邻居）
func update_cell(p: Vector2i) -> void:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var q := p + Vector2i(dx, dy)
			if q.x >= 0 and q.y >= 0 and q.x < _map_size.x and q.y < _map_size.y:
				_paint_cell(q)
	_mask_tex.update(_mask_img)
	_mask_bytes = _mask_img.get_data()


## 更新烟浓度（每格一个值，按 y * 宽 + x 排列，0~1）。GPU 和 CPU 用的是同一份量化后的字节。
func set_smoke(density: PackedFloat32Array) -> void:
	_smoke_any = false
	for i in density.size():
		var b := clampi(roundi(density[i] * 255.0), 0, 255)
		_smoke_bytes[i] = b
		if b > 0:
			_smoke_any = true
	_smoke_img.set_data(_map_size.x, _map_size.y, false, Image.FORMAT_R8, _smoke_bytes)
	_smoke_tex.update(_smoke_img)


## 从 source 照到 target（world 像素坐标）的光还剩多少（0~1）：撞墙 = 0，否则 = exp(-SMOKE_K × 烟的光学厚度)。
## 和 light.gdshader 的硬阴影逐点一致：从 target 出发朝 source 走 n = ceil(距离 / STEP_PX) 步，
## 采样点是 target + d * i / n（i = 0..n-1，不含 source 本身）；
## 墙：加 EDGE_BIAS 后最近邻读遮罩，>= 0.5 算墙，地图外算墙；烟：双线性读浓度，和 GPU 的 filter_linear 一样。
## 注意方向：target 是"被照的点"，source 是"光源 / 观察者"。
func ray_transmittance(target: Vector2, source: Vector2) -> float:
	var d := source - target
	var n := int(ceil(d.length() / STEP_PX))
	if n == 0:
		return 1.0
	var smoke := 0.0
	for i in n:
		var q := target + d * (float(i) / float(n))
		if _mask_at(q):
			return 0.0
		if _smoke_any:
			smoke += _smoke_at(q)
	return exp(-SMOKE_K * smoke * (d.length() / float(n)) / _cell)


## 视线：光穿过墙和烟之后还剩 SIGHT_MIN 以上
func ray_clear(target: Vector2, source: Vector2) -> bool:
	return ray_transmittance(target, source) >= SIGHT_MIN


## 双线性读烟浓度，和 GPU 采样 smoke_mask（filter_linear，边缘 clamp）一致
func _smoke_at(q: Vector2) -> float:
	var x := q.x / _cell - 0.5
	var y := q.y / _cell - 0.5
	var x0 := floori(x)
	var y0 := floori(y)
	var fx := x - x0
	var fy := y - y0
	var w := _map_size.x
	var h := _map_size.y
	var xa := clampi(x0, 0, w - 1)
	var xb := clampi(x0 + 1, 0, w - 1)
	var ya := clampi(y0, 0, h - 1)
	var yb := clampi(y0 + 1, 0, h - 1)
	var top := lerpf(_smoke_bytes[ya * w + xa], _smoke_bytes[ya * w + xb], fx)
	var bot := lerpf(_smoke_bytes[yb * w + xa], _smoke_bytes[yb * w + xb], fx)
	return lerpf(top, bot, fy) / 255.0


func _mask_at(q: Vector2) -> bool:
	var tx := floori((q.x + EDGE_BIAS) / _cell * MASK_RES)
	var ty := floori((q.y + EDGE_BIAS) / _cell * MASK_RES)
	if tx < 0 or ty < 0 or tx >= _mask_w or ty >= _mask_h:
		return true
	return _mask_bytes[ty * _mask_w + tx] >= 128


## 某一点（world 像素坐标）实际受到的光，也就是合成时乘到画面上的那个值：
## 每盏灯 = 颜色 × 亮度 × 衰减（和光照纹理同一条 Gradient）× 穿过墙和烟后剩下的比例（ray_transmittance）。
## sources_only：只算 is_source 的灯（河的反射光不算）；with_ambient：加上环境光；
## exclude：不算这一盏（比如算"站到这里会不会被看见"时，先不算玩家自己的提灯）。
func light_at(p: Vector2, sources_only := false, with_ambient := true, exclude: GridLight = null) -> Color:
	var sum := ambient if with_ambient else Color(0, 0, 0)
	for n in lights:
		if not is_instance_valid(n) or n.is_queued_for_deletion() or n == exclude:
			continue
		var l: GridLight = n
		if not l.enabled or l.energy <= 0.001 or l.radius <= 0.5 or (sources_only and not l.is_source):
			continue
		var d := p.distance_to(l.position)
		if d >= l.radius:
			continue
		var f := _falloff.sample(d / l.radius).a * l.energy
		if f <= 0.0:
			continue
		if l.shadows:
			f *= ray_transmittance(p, l.position)
			if f <= 0.0:
				continue
		sum.r += l.color.r * f
		sum.g += l.color.g * f
		sum.b += l.color.b * f
	sum.a = 1.0
	return sum


func _paint_cell(p: Vector2i) -> void:
	var r := Rect2i(p * MASK_RES, Vector2i(MASK_RES, MASK_RES))
	_mask_img.fill_rect(r, Color.BLACK)
	if not _is_wall.call(p):
		if _is_trunk.is_valid() and _is_trunk.call(p):
			# 树干：格子中间一个圆（按遮罩像素中心到格子中心的距离）
			for j in MASK_RES:
				for i in MASK_RES:
					var o := (Vector2(i, j) + Vector2(0.5, 0.5)) / MASK_RES - Vector2(0.5, 0.5)
					if o.length() <= _trunk_radius:
						_mask_img.set_pixel(r.position.x + i, r.position.y + j, Color.WHITE)
		return
	var ins := roundi(_inset * MASK_RES)
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := r.end.x
	var y1 := r.end.y
	if not _is_wall.call(p + Vector2i.LEFT):
		x0 += ins
	if not _is_wall.call(p + Vector2i.RIGHT):
		x1 -= ins
	if not _is_wall.call(p + Vector2i.UP):
		y0 += ins
	if not _is_wall.call(p + Vector2i.DOWN):
		y1 -= ins
	_mask_img.fill_rect(Rect2i(x0, y0, x1 - x0, y1 - y0), Color.WHITE)


## 在 main 的 _process 之后运行（子节点晚于父节点），这时 world 的位置和光源参数都已经更新好了
func _process(_delta: float) -> void:
	_root.scale = Vector2.ONE * BUFFER_SCALE
	_root.position = _world.position * BUFFER_SCALE
	_composite_mat.set_shader_parameter("ambient", Vector3(ambient.r, ambient.g, ambient.b))
	var tex_size := float(_light_tex.get_width())
	var alive: Array = []
	for l in lights:
		if not is_instance_valid(l) or l.is_queued_for_deletion():
			continue
		if l.follow != null:
			if not is_instance_valid(l.follow):
				l.queue_free()
				continue
			l.position = _world.to_local(l.follow.global_position) + l.follow_offset
		alive.append(l)
		var on: bool = l.enabled and l.energy > 0.001 and l.radius > 0.5
		l.visible = on
		if not on:
			continue
		l.scale = Vector2.ONE * (l.radius * 2.0 / tex_size)
		var mat: ShaderMaterial = l.material
		var c: Color = l.color
		var e: float = l.energy
		mat.set_shader_parameter("center", l.position)
		mat.set_shader_parameter("radius", l.radius)
		mat.set_shader_parameter("light_color", Vector3(c.r * e, c.g * e, c.b * e))
		mat.set_shader_parameter("shadows", l.shadows)
		mat.set_shader_parameter("soft", soft)
	lights = alive
