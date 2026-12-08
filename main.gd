extends Node2D
## ASCII 逐像素光照 + 火球法师演示（Godot 4.3+）
##
## 光照（自己做的光照缓冲，见 light_system.gd，不用 Godot 的 2D 光源）：
##   - 火把、水晶、火球、爆炸、闪电都是 GridLight，画进一张光照缓冲，最后整屏 画面 × (环境光 + 光照)
##   - 阴影来自墙体遮罩：朝向地板的一面向内缩 0.35 格，这样墙的迎光面也能被照亮
##   - 光源数量没有每个节点 16 盏的上限；地形改变用 set_wall()
##   - 逻辑按格子走，画面用 Tween 平滑移动，所以光和影会从 @ 身上扫过去
##
## 敌人（法师 M）：
##   - 看到你（视线不被墙挡、距离 ≤ 10）就开始蓄力一回合，手上亮起光（红 = 火球，蓝 = 闪电）
##   - 下一回合还能看到你就出手，火球和闪电轮流用；看不到就举着法术等你露头
##   - 撞它一下可以打断蓄力，撞三下击倒它
##
## 操作：方向键 / WASD 移动，空格 原地等待，L 提灯，M 平滑移动，K 柔和阴影

const MapView = preload("res://map_view.gd")
const Glyph = preload("res://glyph.gd")
const WaterView = preload("res://water_view.gd")
const LavaView = preload("res://lava_view.gd")
const LightSystem = preload("res://light_system.gd")
const GridLight = preload("res://grid_light.gd")
const Smoke = preload("res://smoke.gd")
const Fov = preload("res://fov.gd")

const CELL := 28.0
const FONT_SIZE := 26
const OCCLUDER_INSET := 0.35        # 墙的遮挡向内缩多少格
const MAP_CHUNK := Vector2i(11, 7)  # 地图按这个大小切块画：地形改变时只重画所在的那一块
const AMBIENT := Color(0.09, 0.09, 0.15)
const FLOOR_BG := Color(0.18, 0.15, 0.125)
const ENEMY_RANGE := 10.0
const STEALTH_LIT := 0.3            # 潜行：你所在格的光照亮度低于这个值，法师就看不见你（贴身除外）
const MARKER_MAX_ALPHA := 0.45      # 全黑时 @ 轮廓的不透明度
const MARKER_FADE_LUM := 0.6        # 光照亮度到这个值时，@ 轮廓完全消失
const SMOKE_BOMBS := 3              # 每局几颗烟雾弹
const FIREBALL_SPEED := 8.0         # 格/秒
const PLAYER_MAX_HP := 10
const GOD_MODE := true             # 无敌：受到攻击不扣血，方便看效果
const RIVER_TINT := Color(0.18, 0.45, 1.0)  # 河反射出去的光偏向这个颜色
const RIVER_TINT_MIX := 0.8         # 0 = 完全是照过来的光的颜色，1 = 完全是河的蓝色
const RIVER_LIGHT_RADIUS := 3.6     # 格
const RIVER_REFLECT := 0.45         # 河把照到它身上的光反射多少到岸上
const RIVER_REFLECT_MAX := 1.1
const RIVER_LIGHT_SPACING := 3      # 每隔几列放一个反射光
const LAVA_LIGHT := Color(1.0, 0.36, 0.08)
const LAVA_LIGHT_RADIUS := 4.2      # 格
const LAVA_LIGHT_ENERGY := 1.15
const LAVA_LIGHT_SPACING := 2

# "#" 墙  "." 地板  "@" 出生点  "T" 火把  "B" 蓝色水晶  "E" 法师  "~" 河水（不能走）  "=" 桥  "^" 岩浆（不能走）
const MAP := [
	"############################################",
	"#.........#..............#.................#",
	"#.........#.E............#.................#",
	"#...T.....#....#....#....#.....######......#",
	"#.........#..............#.....#....#......#",
	"#.........................T....#..B.#......#",
	"#.........#.......E......#.....#....#......#",
	"#.........#....#....#....#.....##.###......#",
	"#.........#..............#.................#",
	"#####.#####..............#........T........#",
	"#.........#######.########~~~~~==~~~~~.....#",
	"#.........#.........#~~~~~~~~~~==~~~~~~~=~~#",
	"#.........#.........#~~~~~#####..#####~~=~~#",
	"#....@..............#.....#..........#.....#",
	"#.........#....T....#.....#....T.....#.....#",
	"#.........#.........#.....#..........#.....#",
	"#.........#.........#.....############.....#",
	"#####.#########.#####......................#",
	"#.....^^^.#.........#......T...............#",
	"#..^^^^^^^#.........#......................#",
	"############################################",
]

var walls := {}                     # Vector2i -> true
var water := {}                     # Vector2i -> true，河水：挡路，但不挡光、不挡视线
var river_lights: Array = []        # [{light, x, cell}]，平时熄灭，被别的光照到才亮
var lava := {}                      # Vector2i -> true，岩浆：挡路，不挡光、不挡视线，自己发光
var lava_lights: Array = []         # [{light, seed}]
var map_size := Vector2i.ZERO
var world: Node2D
var world_origin := Vector2.ZERO
var light_tex: GradientTexture2D
var add_mat: CanvasItemMaterial     # 叠加混合，用于火球核心和火星
var noise := FastNoiseLite.new()
var t := 0.0
var shake_left := 0.0

var lights: LightSystem
var smoke: Smoke                    # 烟雾（smoke.gd）：挡光、挡视线
var fov: Fov                        # 玩家视野和地图记忆（fov.gd），O 键开关
var smoke_bombs := SMOKE_BOMBS
var map_rows: Array = []            # Array[String]，地图画面用的数据（所有 MapView 共用这一份）
var map_views: Array = []           # [MapView]，按 MAP_CHUNK 切块
var flickers: Array = []            # [{light, energy, pos, seed, calm}]

# 玩家
var player: Glyph
var player_spawn := Vector2i.ZERO
var player_cell := Vector2i.ZERO
var player_hp := PLAYER_MAX_HP
var player_dead := false
var player_marker: Glyph            # 暗处时显示的淡 @ 轮廓（fx 层），见 _update_player_marker
var lantern: GridLight
var smooth_move := true
var move_time := 0.15
var moving := false
var has_queued := false
var queued := Vector2i.ZERO

# 敌人：地图上每个 E 一个法师，各自有自己的状态
class Mage:
	var glyph: Glyph
	var spawn := Vector2i.ZERO
	var cell := Vector2i.ZERO
	var hp := 3
	var alive := true
	var charging := false
	var cd := 0
	var respawn := 0
	var charge_light: GridLight     # 蓄力光，跟着这个法师
	var charge_t := 0.0
	var next := "fire"              # 下一招："fire" 火球 / "bolt" 闪电，轮流使用
	var seen := true                # 玩家现在看不看得见它（画面用，带一点滞后防闪烁）

const MAGE_COLOR := Color(1.0, 0.48, 0.42)
const CAST_GAP := 0.18              # 几个法师同一回合出手时，前一个放完到下一个开始的停顿（秒）

var mages: Array[Mage] = []
var cast_queue: Array = []          # 这一回合要放的法术 [[Mage, "fire"/"bolt"]]，一个放完再放下一个

# 火球
var busy := false                   # 法术在播放时不接受输入
var fireball_light: GridLight

# HUD
var hud: Label
var log_label: Label
var hp_label: Label
var light_label: Label              # 玩家所在处的光照（逻辑算出来的值，和画面一致）

# V 键：法师视野（调试）。红框 = 站这里会被发现；淡框 = 在法师视线内，但够暗、藏得住
var vision_on := false
var vision_view: Node2D
var vision_cells: Array = []        # [[Vector2i, 会不会被发现]]
var vision_dirty := true

var fx_root: Node2D                 # 自发光特效（闪电电弧、岩浆、河面波纹）在光照合成层之上，不被压暗


# ---------------------------------------------------------------- 搭建场景

func _ready() -> void:
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.frequency = 1.0
	light_tex = _make_light_texture()
	add_mat = CanvasItemMaterial.new()
	add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

	map_size = Vector2i(MAP[0].length(), MAP.size())
	var clean := map_rows
	var light_cells: Array = []
	var mage_spawns: Array[Vector2i] = []
	for y in MAP.size():
		var row: String = MAP[y]
		var out := ""
		for x in row.length():
			var c: String = row[x]
			var p := Vector2i(x, y)
			if c == "#":
				walls[p] = true
			elif c == "@":
				player_spawn = p
			elif c == "E":
				mage_spawns.append(p)
			elif c == "T" or c == "B":
				light_cells.append([p, c])
			elif c == "~":
				water[p] = true
			elif c == "^":
				lava[p] = true
			out += c if c in ["#", "~", "=", "^"] else "."
		clean.append(out)

	world = Node2D.new()
	add_child(world)
	world_origin = ((get_viewport_rect().size - Vector2(map_size) * CELL) * 0.5).floor()
	world.position = world_origin

	# 画布层次：world（默认层 0）→ 光照合成（1）→ fx 自发光特效（2）→ HUD（3）
	lights = LightSystem.new()
	add_child(lights)
	lights.ambient = AMBIENT
	lights.setup(world, map_size, CELL, _is_wall, OCCLUDER_INSET, light_tex, 1)

	var fx_layer := CanvasLayer.new()
	fx_layer.layer = 2
	fx_layer.follow_viewport_enabled = true
	add_child(fx_layer)
	fx_root = Node2D.new()
	fx_root.position = world_origin
	fx_layer.add_child(fx_root)

	fov = Fov.new()
	add_child(fov)                  # 在 lights 之后：每帧在它之后更新
	fov.setup(lights, world, map_size, CELL)

	# 地图切块画：地形改变时只重画所在的那一块
	for cy in range(0, map_size.y, MAP_CHUNK.y):
		for cx in range(0, map_size.x, MAP_CHUNK.x):
			var mv: MapView = MapView.new()
			mv.map = map_rows
			mv.cell = CELL
			mv.font_size = FONT_SIZE
			mv.region = Rect2i(Vector2i(cx, cy), MAP_CHUNK)
			world.add_child(mv)
			map_views.append(mv)

	_build_river()
	_build_lava()
	smoke = Smoke.new()
	smoke.setup(map_size, CELL, _is_wall, lights)
	smoke.material.set_shader_parameter("view_buf", fov.view_buffer)
	fx_root.add_child(smoke)        # 在河、岩浆之上；之后加的 @ 轮廓在烟之上，方便在烟里找到自己

	for lc in light_cells:
		var p: Vector2i = lc[0]
		if lc[1] == "T":
			_add_static_light(p, Color(1.0, 0.6, 0.27), 7.5, 1.5, false, Color(1.0, 0.72, 0.4))
		else:
			_add_static_light(p, Color(0.38, 0.6, 1.0), 6.0, 1.3, true, Color(0.7, 0.8, 1.0))

	# 敌人
	for sp in mage_spawns:
		var m := Mage.new()
		m.spawn = sp
		m.glyph = _make_glyph("M", MAGE_COLOR)
		world.add_child(m.glyph)
		m.charge_light = _make_light(Color(1.0, 0.33, 0.14), 2.5, 0.0)
		m.charge_light.follow = m.glyph
		m.charge_light.follow_offset = Vector2(CELL, CELL) * 0.5
		m.charge_light.enabled = false
		mages.append(m)
	vision_view = Node2D.new()
	vision_view.visible = false
	vision_view.draw.connect(_draw_vision)
	fx_root.add_child(vision_view)

	# 玩家
	player = _make_glyph("@", Color(1.0, 0.97, 0.9))
	world.add_child(player)
	# 暗处的 @ 轮廓：画在自发光层，只是给玩家看的标记（不发光、不影响潜行），越亮越淡
	player_marker = _make_glyph("@", Color(1.0, 0.9, 0.7))
	player_marker.bg = Color(0, 0, 0, 0)
	player_marker.outline_size = 4
	player_marker.material = add_mat
	player_marker.modulate.a = 0.0
	fx_root.add_child(player_marker)
	lantern = _make_light(Color(1.0, 0.88, 0.7), 5.0, 1.0)
	lantern.follow = player
	lantern.follow_offset = Vector2(CELL, CELL) * 0.5
	lantern.enabled = false
	fov.viewer = player
	fov.viewer_offset = Vector2(CELL, CELL) * 0.5

	_build_hud()
	_reset()


func _make_glyph(ch: String, col: Color) -> Glyph:
	var g: Glyph = Glyph.new()
	g.ch = ch
	g.color = col
	g.bg = FLOOR_BG
	g.cell = CELL
	g.font_size = FONT_SIZE
	return g


func _make_light_texture() -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.18, 0.45, 0.75, 1.0])
	g.colors = PackedColorArray([
		Color(1, 1, 1, 1.0),
		Color(1, 1, 1, 0.82),
		Color(1, 1, 1, 0.42),
		Color(1, 1, 1, 0.12),
		Color(1, 1, 1, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 512
	tex.height = 512
	return tex


## 光源都由 LightSystem 管理（画在光照缓冲里，不在 world 里），位置用 world 坐标
func _make_light(col: Color, radius_cells: float, energy: float) -> GridLight:
	return lights.add_light(col, radius_cells, energy)


func _add_static_light(p: Vector2i, col: Color, radius_cells: float, energy: float, calm: bool, glyph_col: Color) -> void:
	var center := (Vector2(p) + Vector2(0.5, 0.5)) * CELL
	var l := _make_light(col, radius_cells, energy)
	l.position = center
	flickers.append({"light": l, "energy": energy, "pos": center, "seed": randf() * 1000.0, "calm": calm})
	var g: Glyph = _make_glyph("*", glyph_col)
	g.bg = Color(0, 0, 0, 0)
	g.position = Vector2(p) * CELL
	world.add_child(g)


func _is_wall(p: Vector2i) -> bool:
	if p.x < 0 or p.y < 0 or p.x >= map_size.x or p.y >= map_size.y:
		return true
	return walls.has(p)


## 改变地形：把一格变成墙或地板（只处理墙和普通地板，不处理河、岩浆和格子上的角色）。
## 会同步更新地图画面和光照的墙体遮罩，阴影立刻跟着变。
func set_wall(p: Vector2i, on: bool) -> void:
	if p.x < 0 or p.y < 0 or p.x >= map_size.x or p.y >= map_size.y or _is_wall(p) == on:
		return
	if on:
		walls[p] = true
	else:
		walls.erase(p)
	var row: String = map_rows[p.y]
	map_rows[p.y] = row.substr(0, p.x) + ("#" if on else ".") + row.substr(p.x + 1)
	for mv in map_views:
		if mv.region.has_point(p):
			mv.queue_redraw()
	lights.update_cell(p)
	if on:
		smoke.clear_cell(p)
	vision_dirty = true


## 河：河床画在 world 里（被光照正常压暗）；波纹画在 fx 层，shader 读光照缓冲，
## 被光照到的地方才亮（没光时几乎看不见）。
## 再沿河每隔几列放一个"反射光"，平时熄灭，亮度由 _update_river 按照到河上的光实时计算
func _build_river() -> void:
	if water.is_empty():
		return
	var wv: WaterView = WaterView.new()
	wv.cells = water.keys()
	wv.cell = CELL
	wv.font_size = FONT_SIZE
	wv.light_buffer = lights.light_buffer
	wv.view_buffer = fov.view_buffer
	wv.ambient = AMBIENT
	fx_root.add_child(wv)

	for spot in _liquid_light_spots(water, RIVER_LIGHT_SPACING):
		var l := _make_light(RIVER_TINT, RIVER_LIGHT_RADIUS, 0.0)
		l.is_source = false             # 反射光不算光源，不然河会自己照亮自己
		l.enabled = false
		l.position = spot[0]
		river_lights.append({"light": l, "x": spot[0].x / CELL, "cell": spot[1]})


## 岩浆：自己发光。翻涌的辉光画在 fx 层（不被环境光压暗，叠加混合），
## 暗红色的岩壳底色由 map_view.gd 画在普通层；再沿岩浆放几个缓慢起伏的暖色光源照亮四周
func _build_lava() -> void:
	if lava.is_empty():
		return
	var lv: LavaView = LavaView.new()
	lv.cells = lava.keys()
	lv.cell = CELL
	lv.font_size = FONT_SIZE
	lv.material = fov.masked_add_material()
	fx_root.add_child(lv)

	for spot in _liquid_light_spots(lava, LAVA_LIGHT_SPACING):
		var l := _make_light(LAVA_LIGHT, LAVA_LIGHT_RADIUS, LAVA_LIGHT_ENERGY)
		l.position = spot[0]
		lava_lights.append({"light": l, "seed": randf() * 1000.0})


## 沿一片液体（河、岩浆）按列放光源的位置：每隔 spacing 列取一列，放在这一列液面的中心。
## 返回 [[像素坐标 Vector2, 所在格 Vector2i], ...]
func _liquid_light_spots(cells: Dictionary, spacing: int) -> Array:
	var cols := {}                  # x -> [y, ...]
	for k in cells.keys():
		var p: Vector2i = k
		if not cols.has(p.x):
			cols[p.x] = []
		cols[p.x].append(p.y)
	var xs: Array = cols.keys()
	xs.sort()
	var spots: Array = []
	var last_x := -1000
	for x in xs:
		if x - last_x < spacing and x != xs[-1]:
			continue
		last_x = x
		var ys: Array = cols[x]
		var cy := 0.0
		for y in ys:
			cy += y
		cy = cy / ys.size() + 0.5
		spots.append([Vector2(x + 0.5, cy) * CELL, Vector2i(x, floori(cy))])
	return spots


## 每帧：算每个反射光位置实际收到多少光（LightSystem.light_at，和画面同一套计算），
## 按比例把光反射回岸上，颜色偏蓝
func _update_river(delta: float) -> void:
	for r in river_lights:
		var rl: GridLight = r["light"]
		var inc := lights.light_at(rl.position, true, false)   # 只算真正的光源，不含环境光
		var sum := maxf(inc.r, maxf(inc.g, inc.b))
		var col := Color(inc.r, inc.g, inc.b) / sum if sum > 0.001 else RIVER_TINT
		var x: float = r["x"]
		var target := minf(sum * RIVER_REFLECT, RIVER_REFLECT_MAX)
		target *= 0.85 + 0.15 * sin(x * 0.8 - t * 2.4)       # 沿水流方向起伏
		if sum > 0.001:
			rl.color = col.lerp(RIVER_TINT, RIVER_TINT_MIX)
		rl.energy = lerpf(rl.energy, target, 1.0 - exp(-delta * 12.0))
		rl.enabled = rl.energy > 0.01


func _build_hud() -> void:
	var layer := CanvasLayer.new()   # 在光照合成层之上，不受光照影响
	layer.layer = 3
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(16, 8)
	hud.add_theme_color_override("font_color", Color(0.75, 0.7, 0.62))
	layer.add_child(hud)
	hp_label = Label.new()
	hp_label.position = Vector2(16, 688)
	hp_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.42))
	layer.add_child(hp_label)
	log_label = Label.new()
	log_label.position = Vector2(140, 688)
	log_label.add_theme_color_override("font_color", Color(1.0, 0.8, 0.62))
	layer.add_child(log_label)
	light_label = Label.new()
	light_label.position = Vector2(960, 688)
	light_label.add_theme_color_override("font_color", Color(0.75, 0.7, 0.62))
	layer.add_child(light_label)
	_update_hud()


func _update_hud() -> void:
	hud.text = "方向键/WASD 移动   空格 等待   F 烟雾弹[%d]   L 提灯[%s]   O 视野[%s]   M 平滑移动[%s]   K 柔和阴影[%s]   V 法师视野[%s]" % [
		smoke_bombs,
		"开" if lantern.enabled else "关",
		"开" if fov.enabled else "关",
		"开" if smooth_move else "关",
		"开" if lights.soft else "关",
		"开" if vision_on else "关",
	]
	hp_label.text = "HP 无敌" if GOD_MODE else "HP %d / %d" % [max(player_hp, 0), PLAYER_MAX_HP]


func _say(text: String) -> void:
	log_label.text = text


func _reset() -> void:
	player_cell = player_spawn
	player.position = Vector2(player_cell) * CELL
	player.set_look("@", Color(1.0, 0.97, 0.9))
	player_hp = PLAYER_MAX_HP
	player_dead = false
	moving = false
	has_queued = false
	smoke_bombs = SMOKE_BOMBS
	smoke.clear()
	fov.forget()
	for m in mages:
		_respawn_mage(m)
	cast_queue.clear()
	_update_hud()
	bolt_t = -1.0
	busy = false
	_say("去找法师 M。它只看得见亮处的你：走暗处，或者按 F 扔烟雾弹挡住它的视线。开提灯会暴露自己。")


func _respawn_mage(m: Mage) -> void:
	m.cell = m.spawn
	m.glyph.position = Vector2(m.cell) * CELL
	m.glyph.set_look("M", MAGE_COLOR)
	m.hp = 3
	m.alive = true
	m.charging = false
	m.cd = 1
	m.next = "fire"
	m.charge_light.enabled = false
	vision_dirty = true


# ---------------------------------------------------------------- 每帧

func _process(delta: float) -> void:
	t += delta
	for f in flickers:
		var l: GridLight = f["light"]
		var s: float = f["seed"]
		var base: float = f["energy"]
		if f["calm"]:
			l.energy = base * (1.0 + 0.05 * sin(t * 2.0 + s))
		else:
			l.energy = base * (1.0 + 0.14 * noise.get_noise_2d(t * 6.0, s))
			var pos: Vector2 = f["pos"]
			l.position = pos + Vector2(
				noise.get_noise_2d(t * 3.0, s + 50.0),
				noise.get_noise_2d(t * 3.0, s + 90.0)) * CELL * 0.08
	lantern.energy = 1.0 + 0.03 * sin(t * 9.0)
	_update_river(delta)
	# 岩浆光：缓慢、厚重地起伏（比火把慢得多）
	for lv in lava_lights:
		var ll: GridLight = lv["light"]
		ll.energy = LAVA_LIGHT_ENERGY * (0.85 + 0.15 * sin(t * 0.9 + lv["seed"]) + 0.1 * noise.get_noise_2d(t * 0.7, lv["seed"]))

	# 法师蓄力：红光慢慢变大、跳动
	for m in mages:
		if m.charge_light.enabled:
			m.charge_t += delta
			var a: float = min(1.0, m.charge_t / 0.4)
			m.charge_light.energy = (0.9 + 0.3 * sin(t * 13.0)) * a
			m.charge_light.radius = (1.8 + 1.2 * a + 0.25 * sin(t * 11.0)) * CELL

	# 火球本身闪烁
	if is_instance_valid(fireball_light):
		fireball_light.energy = 1.8 * (1.0 + 0.12 * sin(t * 31.0) + 0.08 * sin(t * 17.0))

	_update_bolt(delta)
	_update_mage_visibility(delta)

	# 画面震动
	if shake_left > 0.0:
		shake_left -= delta
		var k: float = max(shake_left, 0.0) / 0.26 * CELL * 0.18
		world.position = world_origin + Vector2(randf_range(-k, k), randf_range(-k, k))
	else:
		world.position = world_origin
	fx_root.position = world.position

	if vision_on and vision_dirty:
		_compute_vision()
	_update_light_label()


## 玩家所在处的光照：逻辑上的值（light_at），也就是画面上乘到这一格中心的那个值
## 右下角：你所在格的光照（和潜行判定同一个值），以及法师现在能不能发现你
func _update_light_label() -> void:
	var lum := _cell_lum(player_cell, true)
	_update_player_marker(lum)
	var word := "漆黑" if lum < 0.2 else ("昏暗" if lum < STEALTH_LIT else "明亮")
	var status := ""
	if mages.any(func(m: Mage): return m.alive and _in_mage_sight(m, player_cell)):
		status = "  · 法师看得见你！" if _mage_sees_player() else "  · 藏在暗处"
	light_label.text = "光照 %.2f（%s）%s" % [lum, word, status]
	light_label.add_theme_color_override("font_color",
		Color(1.0, 0.45, 0.35) if status.begins_with("  · 法师") else Color(0.75, 0.7, 0.62))


## 暗处的 @ 轮廓：跟着 @ 的画面位置走，所在格越暗越明显，亮到 MARKER_FADE_LUM 就看不见
func _update_player_marker(lum: float) -> void:
	player_marker.position = player.position
	player_marker.modulate.a = MARKER_MAX_ALPHA * clampf(1.0 - lum / MARKER_FADE_LUM, 0.0, 1.0)


## 法师视野：范围内每一格用和敌人 AI 完全相同的判定，所有活着的法师合在一起。
## [格子, 站这里会不会被（任一法师）发现]；提灯开着时你走到哪亮到哪，所以视线内都会被发现
func _compute_vision() -> void:
	vision_dirty = false
	vision_cells.clear()
	var seen := {}                  # Vector2i -> 会不会被发现
	var r := ceili(ENEMY_RANGE)
	for m in mages:
		if not m.alive:
			continue
		for y in range(m.cell.y - r, m.cell.y + r + 1):
			for x in range(m.cell.x - r, m.cell.x + r + 1):
				var c := Vector2i(x, y)
				if seen.get(c, false) or _is_wall(c) or not _in_mage_sight(m, c):
					continue
				seen[c] = _near(m, c) or _cell_lum(c, true) >= STEALTH_LIT
	for c in seen:
		vision_cells.append([c, seen[c]])
	vision_view.queue_redraw()


func _draw_vision() -> void:
	for v in vision_cells:
		var r := Rect2(Vector2(v[0]) * CELL, Vector2(CELL, CELL)).grow(-4.0)
		if v[1]:
			vision_view.draw_rect(r, Color(1.0, 0.3, 0.25, 0.8), false, 2.0)   # 站这里会被发现
		else:
			vision_view.draw_rect(r.grow(-4.0), Color(0.6, 0.6, 0.75, 0.35), false, 1.0)  # 视线内，但够暗


# ---------------------------------------------------------------- 输入和回合

func _unhandled_input(event) -> void:
	if not (event is InputEventKey) or not event.pressed:
		return
	var k: int = event.keycode
	if k in [KEY_LEFT, KEY_A]:
		act(Vector2i.LEFT)
	elif k in [KEY_RIGHT, KEY_D]:
		act(Vector2i.RIGHT)
	elif k in [KEY_UP, KEY_W]:
		act(Vector2i.UP)
	elif k in [KEY_DOWN, KEY_S]:
		act(Vector2i.DOWN)
	elif k in [KEY_SPACE, KEY_PERIOD]:
		act(Vector2i.ZERO)
	elif event.echo:
		return
	elif k == KEY_L:
		lantern.enabled = not lantern.enabled
		vision_dirty = true
		_update_hud()
	elif k == KEY_M:
		smooth_move = not smooth_move
		_update_hud()
	elif k == KEY_K:
		lights.soft = not lights.soft
		_update_hud()
	elif k == KEY_F:
		throw_smoke()
	elif k == KEY_O:
		fov.enabled = not fov.enabled
		_update_hud()
	elif k == KEY_V:
		vision_on = not vision_on
		vision_view.visible = vision_on
		vision_dirty = true
		_update_hud()


## 玩家的一个回合：移动、撞击攻击、或原地等待（d == ZERO），然后轮到敌人
func act(d: Vector2i) -> void:
	if player_dead:
		_reset()
		return
	if busy:
		return
	if moving:
		queued = d
		has_queued = true
		return
	if d != Vector2i.ZERO:
		var n := player_cell + d
		var target := _mage_at(n)
		if target:
			_hit_mage(target)
		elif _is_wall(n):
			return
		elif water.has(n):
			_say("河水太急，过不去。从桥 = 上走。")
			return
		elif lava.has(n):
			_say("岩浆烫得吓人，还是别踩了。")
			return
		else:
			_move_player(n)
	_end_turn()


## 在脚下扔一颗烟雾弹（算一回合）
func throw_smoke() -> void:
	if player_dead:
		_reset()
		return
	if busy or moving:
		return
	if smoke_bombs <= 0:
		_say("烟雾弹用完了。")
		return
	smoke_bombs -= 1
	smoke.emit(player_cell)
	_update_hud()
	_say("你在脚下摔碎一颗烟雾弹，浓烟滚滚冒了出来。")
	_end_turn()


## 玩家行动之后：烟先扩散一回合，再轮到敌人（所以敌人看到的是新的烟）
func _end_turn() -> void:
	smoke.step_turn()
	_enemy_turn()


func _move_player(n: Vector2i) -> void:
	player_cell = n                              # 逻辑：立刻到新格子
	var target := Vector2(n) * CELL
	if not smooth_move:
		player.position = target
		return
	moving = true                                # 画面：补间滑过去
	var tw := create_tween()
	tw.tween_property(player, "position", target, move_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.finished.connect(_on_move_done)


func _on_move_done() -> void:
	moving = false
	if has_queued:
		has_queued = false
		act(queued)


func _mage_at(c: Vector2i) -> Mage:
	for m in mages:
		if m.alive and m.cell == c:
			return m
	return null


func _hit_mage(m: Mage) -> void:
	m.hp -= 1
	_flash(m.glyph, Color.WHITE, MAGE_COLOR, 0.16)
	_burst(_cell_center(m.cell), 12, Color(1.0, 0.95, 0.85), 90.0)
	if m.hp <= 0:
		m.alive = false
		m.charging = false
		m.charge_light.enabled = false
		m.respawn = 12
		m.glyph.set_look("%", Color(0.48, 0.23, 0.19))
		_say("你击倒了法师。它过一会儿会再出现。")
	elif m.charging:
		m.charging = false
		m.charge_light.enabled = false
		m.cd = 1
		_say("你打断了法师的吟唱！")
	else:
		_say("你击中了法师（剩余 %d）。" % m.hp)


## 所有法师依次行动（逻辑上同一时刻决定）；要放的法术进 cast_queue，画面上一个放完再放下一个。
## 同一回合几个法师都有话说时，只显示最要紧的一句。
func _enemy_turn() -> void:
	var best := [-1, ""]            # [优先级, 消息]
	for m in mages:
		var r := _mage_turn(m)
		if r[0] > best[0]:
			best = r
	vision_dirty = true             # 光会变（法术、火把闪烁），每回合刷新一次视野图
	if best[0] >= 0:
		_say(best[1])
	if not cast_queue.is_empty():
		_next_cast()


## 一个法师的回合，返回 [优先级, 消息]（-1 = 没话说）
func _mage_turn(m: Mage) -> Array:
	if not m.alive:
		m.respawn -= 1
		if m.respawn <= 0 and Vector2(player_cell - m.spawn).length() > 5.0 and _mage_at(m.spawn) == null:
			_respawn_mage(m)
			return [1, "法师又出现了。"]
		return [-1, ""]
	if m.cd > 0:
		m.cd -= 1
	var see := _mage_sees(m)
	if m.charging:
		if see:
			# 出手。蓄力光留着，轮到它放的时候才熄灭，所以看得出下一个是谁
			m.charging = false
			m.cd = 1
			cast_queue.append([m, m.next])
			m.next = "bolt" if m.next == "fire" else "fire"
			return [-1, ""]
		return [2, "法师举着火球，等你露头……" if m.next == "fire" else "法师手上电光噼啪作响，等你露头……"]
	if see and m.cd == 0:
		m.charging = true
		m.charge_t = 0.0
		m.charge_light.energy = 0.0
		# 蓄力光的颜色提示下一招：红 = 火球，蓝 = 闪电
		m.charge_light.color = Color(1.0, 0.33, 0.14) if m.next == "fire" else Color(0.45, 0.62, 1.0)
		m.charge_light.enabled = true
		return [3, "法师 M 发现你了，开始吟唱%s！躲到墙后或暗处，或者冲上去打断它。" % ("火球术" if m.next == "fire" else "闪电术")]
	if _in_mage_sight(m, player_cell):
		return [0, "法师朝你这边看了看，没发现藏在暗处的你。"]
	return [-1, ""]


## 放队列里的下一个法术；放完（火球炸开 / 闪电熄灭）由 _cast_done 接着调用。队列空了才解除 busy
func _next_cast() -> void:
	if cast_queue.is_empty() or player_dead:
		cast_queue.clear()
		busy = false
		return
	busy = true
	var c: Array = cast_queue.pop_front()
	var m: Mage = c[0]
	m.charge_light.enabled = false
	var more := "（还有一个！）" if not cast_queue.is_empty() else ""
	if c[1] == "fire":
		_say("火球飞过来了！" + more)
		_fire(m)
	else:
		_say("闪电劈了过来！" + more)
		_cast_bolt(m)


func _cast_done() -> void:
	if cast_queue.is_empty():
		busy = false
	else:
		get_tree().create_timer(CAST_GAP).timeout.connect(_next_cast)


# ---------------------------------------------------------------- 潜行

## 法师在不在玩家眼里：和"法师看你"同一条规则——在你的视线内、它那一格够亮（STEALTH_LIT），或者贴身。
## 视野关掉时总是看得见。只影响画面（逻辑里没有东西依赖玩家看没看见），加 0.04 的滞后防止火光闪烁时一闪一闪。
func _update_mage_visibility(delta: float) -> void:
	for m in mages:
		if not fov.enabled or _near(m, player_cell):
			m.seen = true
		elif not _los(player_cell, m.cell):
			m.seen = false
		else:
			var lum := _lum_from_player(m.cell)
			if lum >= STEALTH_LIT:
				m.seen = true
			elif lum < STEALTH_LIT - 0.04:
				m.seen = false
		m.glyph.modulate.a = move_toward(m.glyph.modulate.a, 1.0 if m.seen else 0.0, delta * 8.0)


## 格子 c 中心的亮度，提灯按玩家现在的逻辑位置算（衰减 + 穿过墙和烟）
func _lum_from_player(c: Vector2i) -> float:
	var p := _cell_center(c)
	var col := lights.light_at(p, false, true, lantern)
	if lantern.enabled:
		var pc := _cell_center(player_cell)
		var d := p.distance_to(pc)
		if d < lantern.radius:
			var f: float = lights._falloff.sample(d / lantern.radius).a * lantern.energy * lights.ray_transmittance(p, pc)
			col += lantern.color * f
	return 0.3 * col.r + 0.59 * col.g + 0.11 * col.b


## 格子 c 是否在法师 m 的视线内（距离 + 视线，不管亮不亮）
func _in_mage_sight(m: Mage, c: Vector2i) -> bool:
	return Vector2(c - m.cell).length() <= ENEMY_RANGE and _los(m.cell, c)


func _near(m: Mage, c: Vector2i) -> bool:
	return absi(c.x - m.cell.x) <= 1 and absi(c.y - m.cell.y) <= 1


## 法师 m 能不能发现你：在视线内，并且你站的地方够亮（或者就贴在它身边）。
## 亮度用 _cell_lum，和画面上这一格中心的光照是同一个值。
func _mage_sees(m: Mage) -> bool:
	if not m.alive or not _in_mage_sight(m, player_cell):
		return false
	if _near(m, player_cell):
		return true                 # 贴身：再暗也会被发现
	return _cell_lum(player_cell, true) >= STEALTH_LIT


## 有没有任何一个法师看得见你
func _mage_sees_player() -> bool:
	return mages.any(_mage_sees)


## 一格中心的光照亮度（亮度 = 0.3R + 0.59G + 0.11B，含环境光）。
## with_lantern：提灯开着时把它算在这一格上（提灯在你手里，你站哪它就照哪）；
## 不按提灯当前画面位置算，是因为走路补间时提灯会比逻辑位置慢一步。
func _cell_lum(c: Vector2i, with_lantern: bool) -> float:
	var col := lights.light_at(_cell_center(c), false, true, lantern)
	if with_lantern and lantern.enabled:
		col += lantern.color * lantern.energy     # 衰减曲线在中心是 1
	return 0.3 * col.r + 0.59 * col.g + 0.11 * col.b


## 站在 from 格子中心能不能看到 to 格子中心。
## 和光照用同一套判定（LightSystem.ray_clear）：等价于"在 from 放一盏灯，能不能照到 to 的中心"，
## 所以法师视线的形状和画面上（硬阴影的）光影形状一致。
func _los(from: Vector2i, to: Vector2i) -> bool:
	return lights.ray_clear(_cell_center(to), _cell_center(from))


func _cell_center(p: Vector2i) -> Vector2:
	return (Vector2(p) + Vector2(0.5, 0.5)) * CELL


# ---------------------------------------------------------------- 火球

func _fire(m: Mage) -> void:
	busy = true
	var from := _cell_center(m.cell)
	var to := Vector2(player_cell) * CELL + Vector2(CELL, CELL) * 0.5
	var delay := (move_time if moving else 0.0) + 0.06   # 等玩家这一步走完再出手
	get_tree().create_timer(delay).timeout.connect(func(): _spawn_fireball(from, to))


func _spawn_fireball(from: Vector2, to: Vector2) -> void:
	var dir := (to - from).normalized()
	var fb := Node2D.new()
	fb.position = from
	world.add_child(fb)

	# 发光的核心：用光照纹理本身当一个小光球，叠加混合
	var core := Sprite2D.new()
	core.texture = light_tex
	core.scale = Vector2.ONE * (CELL * 1.1 / 512.0)
	core.modulate = Color(1.0, 0.78, 0.45)
	core.material = add_mat
	fb.add_child(core)

	# 火球的光：跟着火球移动、投射阴影
	fireball_light = _make_light(Color(1.0, 0.46, 0.16), 4.6, 1.8)
	fireball_light.follow = fb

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
	trail.material = add_mat
	fb.add_child(trail)

	var dur := from.distance_to(to) / (FIREBALL_SPEED * CELL)
	var tw := create_tween()
	tw.tween_property(fb, "position", to, dur)
	tw.finished.connect(func(): _explode(fb, trail, to))


func _explode(fb: Node2D, trail: CPUParticles2D, pos: Vector2) -> void:
	# 火球消失，但让拖尾粒子自然消散
	if is_instance_valid(fireball_light):
		fireball_light.queue_free()
	fireball_light = null
	for c in fb.get_children():
		if c is Sprite2D:
			c.queue_free()
	trail.emitting = false
	get_tree().create_timer(0.6).timeout.connect(fb.queue_free)

	# 爆炸闪光：一个很亮的光源，迅速变大、变暗
	var boom := _make_light(Color(1.0, 0.6, 0.25), 3.2, 2.6)
	boom.position = pos
	var tw := create_tween().set_parallel(true)
	tw.tween_property(boom, "energy", 0.0, 0.65).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(boom, "radius", boom.radius * 1.9, 0.65) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(boom.queue_free)

	_burst(pos, 30, Color(1.0, 0.68, 0.3), 160.0)
	shake_left = 0.26

	var hit_cell := Vector2i(floori(pos.x / CELL), floori(pos.y / CELL))
	if hit_cell == player_cell:
		_hurt("火球", Color(1.0, 0.42, 0.24))
	else:
		_say("火球砸在墙上炸开了。")
	_cast_done()


func _burst(pos: Vector2, count: int, col: Color, speed: float) -> void:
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
	p.material = add_mat
	p.emitting = true
	world.add_child(p)
	get_tree().create_timer(1.0).timeout.connect(p.queue_free)


func _fade_gradient(col: Color) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 1.0])
	g.colors = PackedColorArray([col, Color(col.r, col.g * 0.5, col.b * 0.3, 0.0)])
	return g


func _flash(g: Glyph, flash_col: Color, normal_col: Color, secs: float) -> void:
	g.set_look(g.ch, flash_col)
	get_tree().create_timer(secs).timeout.connect(_unflash.bind(g, normal_col))


func _unflash(g: Glyph, normal_col: Color) -> void:
	if g.ch != "%" and not (g == player and player_dead):
		g.set_look(g.ch, normal_col)


# ---------------------------------------------------------------- 闪电

const BOLT_DUR := 0.52

var bolt_t := -1.0                  # 闪电开始后的时间；-1 表示没有闪电
var bolt_from := Vector2.ZERO
var bolt_to := Vector2.ZERO
var bolt_lights: Array[GridLight] = []
var bolt_lines: Array[Line2D] = []
var bolt_regen := 0.0


func _cast_bolt(m: Mage) -> void:
	busy = true
	var from := _cell_center(m.cell)
	var to := Vector2(player_cell) * CELL + Vector2(CELL, CELL) * 0.5
	var delay := (move_time if moving else 0.0) + 0.06
	get_tree().create_timer(delay).timeout.connect(func(): _start_bolt(from, to))


func _start_bolt(from: Vector2, to: Vector2) -> void:
	bolt_from = from
	bolt_to = to
	bolt_t = 0.0
	bolt_regen = 0.0
	# 沿着电弧放一串冷白色光源：整条路径周围都会被照亮，柱子会投出好几条影子
	var k: int = max(1, roundi(from.distance_to(to) / CELL / 1.8))
	for i in range(k + 1):
		var is_end := i == k
		var l := _make_light(Color(0.82, 0.88, 1.0) if is_end else Color(0.6, 0.75, 1.0), 5.2 if is_end else 4.6, 0.0)
		l.position = from.lerp(to, float(i) / k)
		l.set_meta("end", is_end)
		bolt_lights.append(l)
	# 命中
	_burst(to, 24, Color(0.8, 0.88, 1.0), 140.0)
	shake_left = 0.2
	_hurt("闪电", Color(0.74, 0.84, 1.0))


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
	if bolt_t < 0.0:
		return
	bolt_t += delta
	var a := bolt_t / BOLT_DUR
	if a >= 1.0:
		for l in bolt_lights:
			l.queue_free()
		bolt_lights.clear()
		_clear_bolt_lines()
		bolt_t = -1.0
		lights.ambient = AMBIENT
		_cast_done()
		return
	var be := _bolt_envelope(a)
	for l in bolt_lights:
		l.energy = (2.6 if l.get_meta("end") else 2.0) * be
	# 环境光也一起闪一下：整个房间被照亮的感觉
	lights.ambient = AMBIENT.lerp(Color(0.42, 0.47, 0.66), be * 0.6)
	bolt_regen -= delta
	if bolt_regen <= 0.0:
		bolt_regen = randf_range(0.045, 0.075)
		_build_bolt_lines()
	for ln in bolt_lines:
		ln.modulate.a = be


func _clear_bolt_lines() -> void:
	for ln in bolt_lines:
		ln.queue_free()
	bolt_lines.clear()


## 重新随机一条折线电弧（加 2~3 条分叉），每层画三遍：外层光晕、中层、白色内芯
func _build_bolt_lines() -> void:
	_clear_bolt_lines()
	var d := bolt_to - bolt_from
	var len_cells := d.length() / CELL
	var u := d.normalized()
	var perp := Vector2(-u.y, u.x)
	var n: int = max(5, ceili(len_cells * 2.4))
	var main := PackedVector2Array()
	for i in range(n + 1):
		var tt := float(i) / n
		var off := 0.0 if (i == 0 or i == n) else randf_range(-0.4, 0.4) * sin(PI * tt)
		main.append(bolt_from + d * tt + perp * off * CELL)
	var paths: Array = [[main, 1.0]]
	for j in range(2 + (1 if randf() < 0.5 else 0)):
		var p: Vector2 = main[int(n * randf_range(0.2, 0.75))]
		var ang := u.angle() + (1.0 if randf() < 0.5 else -1.0) * randf_range(0.45, 0.95)
		var blen := randf_range(1.0, 2.6) * CELL
		var br := PackedVector2Array([p])
		for i in range(4):
			p += Vector2.from_angle(ang) * blen / 4.0 + Vector2(randf_range(-0.12, 0.12), randf_range(-0.12, 0.12)) * CELL
			br.append(p)
		paths.append([br, 0.55])
	var layers := [[0.5, Color(0.43, 0.59, 1.0, 0.3)], [0.18, Color(0.73, 0.82, 1.0, 0.85)], [0.06, Color(1, 1, 1, 1)]]
	for layer in layers:
		for path in paths:
			var ln := Line2D.new()
			ln.points = path[0]
			ln.width = CELL * float(layer[0]) * float(path[1])
			ln.default_color = layer[1]
			ln.joint_mode = Line2D.LINE_JOINT_ROUND
			ln.begin_cap_mode = Line2D.LINE_CAP_ROUND
			ln.end_cap_mode = Line2D.LINE_CAP_ROUND
			ln.material = fov.masked_add_material()
			fx_root.add_child(ln)
			bolt_lines.append(ln)


## 受到攻击（无敌模式下只闪色、不扣血）
func _hurt(what: String, flash_col: Color) -> void:
	var dmg := 2 + (1 if randf() < 0.4 else 0)
	if GOD_MODE:
		_flash(player, flash_col, Color(1.0, 0.97, 0.9), 0.38)
		_say("%s命中！（无敌，%d 点伤害没有扣掉）" % [what, dmg])
		return
	player_hp -= dmg
	_update_hud()
	if player_hp <= 0:
		player_dead = true
		player.set_look("@", Color(0.42, 0.23, 0.19))
		_say("你被%s击倒了。按任意方向键重新开始。" % what)
	else:
		_flash(player, flash_col, Color(1.0, 0.97, 0.9), 0.38)
		_say("%s命中！受到 %d 点伤害。" % [what, dmg])
