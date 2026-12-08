extends Node
## 玩家视野（FOV）和地图记忆。
##
##   1. 视野缓冲：和光照缓冲同样大小、同样跟着 world 偏移的 SubViewport，里面画一块覆盖整张地图的矩形，
##      view.gdshader 从每个像素朝玩家的眼睛步进（和光源的阴影是同一套判定），得出这里看不看得见。
##   2. 合成（light_composite.gdshader）：视野内正常显示光照；视野外显示记忆（暗灰）或全黑。
##   3. 记忆：一个每格一像素、从不清空的 SubViewport。每帧把"在视野内并且够亮（MEMORY_LIT）"的格子画成白色。
##   4. fx 层上自发光的东西用 masked_add_material()，或者在自己的 shader 里读 view_buffer，视野外不画。
##
## 游戏逻辑（你看不看得见某个法师）在 main.gd 的 _player_sees：同样的视线判定（ray_clear）+ 亮度。

const VIEW_SHADER = preload("res://view.gdshader")
const MEMORY_SHADER = preload("res://fov_memory.gdshader")
const FX_MASKED_SHADER = preload("res://fx_masked.gdshader")
const MEMORY_LIT := 0.15            # 一格要这么亮（含环境光）、并且在视野内，才会被记住

var enabled := true:                # O 键切换；关掉 = 全图可见（记忆照样累积）
	set(v):
		enabled = v
		if _view_mat:
			_view_mat.set_shader_parameter("enabled", v)
var viewer: Node2D                  # 眼睛跟着这个节点（玩家）
var viewer_offset := Vector2.ZERO
var view_buffer: ViewportTexture    # R = 只算墙的可见度，G = 算上烟的可见度

var _lights                         # LightSystem
var _world: Node2D
var _cell := 28.0
var _view_sub: SubViewport
var _view_root: Node2D
var _view_mat: ShaderMaterial
var _mem_sub: SubViewport
var _mem_mat: ShaderMaterial
var _composite: ShaderMaterial
var _masked_add: ShaderMaterial


func setup(lights, world: Node2D, map_size: Vector2i, cell: float) -> void:
	_lights = lights
	_world = world
	_cell = cell
	var map_px := Vector2(map_size) * cell

	_view_sub = SubViewport.new()
	_view_sub.size = lights.buffer_size()
	_view_sub.transparent_bg = true     # 地图外 = 0 = 看不见
	_view_sub.disable_3d = true
	_view_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_view_sub)
	_view_root = Node2D.new()
	_view_sub.add_child(_view_root)
	var area := Node2D.new()
	area.draw.connect(func(): area.draw_rect(Rect2(Vector2.ZERO, map_px), Color.WHITE))
	_view_mat = ShaderMaterial.new()
	_view_mat.shader = VIEW_SHADER
	lights.apply_march_params(_view_mat)
	area.material = _view_mat
	_view_root.add_child(area)
	view_buffer = _view_sub.get_texture()

	_mem_sub = SubViewport.new()
	_mem_sub.size = map_size
	_mem_sub.transparent_bg = true
	_mem_sub.disable_3d = true
	_mem_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_mem_sub.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	add_child(_mem_sub)
	var mem_area := Node2D.new()
	mem_area.draw.connect(func(): mem_area.draw_rect(Rect2(Vector2.ZERO, Vector2(map_size)), Color.WHITE))
	_mem_mat = ShaderMaterial.new()
	_mem_mat.shader = MEMORY_SHADER
	_mem_mat.set_shader_parameter("view_buf", view_buffer)
	_mem_mat.set_shader_parameter("light_buf", lights.light_buffer)
	_mem_mat.set_shader_parameter("cell_px", cell)
	_mem_mat.set_shader_parameter("min_lum", MEMORY_LIT)
	_mem_mat.set_shader_parameter("screen_size", get_viewport().get_visible_rect().size)
	mem_area.material = _mem_mat
	_mem_sub.add_child(mem_area)

	_composite = lights.composite_material()
	_composite.set_shader_parameter("has_view", true)
	_composite.set_shader_parameter("view_buf", view_buffer)
	_composite.set_shader_parameter("memory_tex", _mem_sub.get_texture())
	_composite.set_shader_parameter("map_px", map_px)

	_masked_add = ShaderMaterial.new()
	_masked_add.shader = FX_MASKED_SHADER
	_masked_add.set_shader_parameter("view_buf", view_buffer)


## 叠加混合、视野外不画的材质（fx 层的岩浆、闪电电弧用）
func masked_add_material() -> ShaderMaterial:
	return _masked_add


## 忘掉整张地图（重新开始时）
func forget() -> void:
	_mem_sub.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE


## 在 LightSystem 之后运行（main 里比它晚加），world 的位置已经更新好
func _process(_delta: float) -> void:
	var s: float = _lights.BUFFER_SCALE
	_view_root.scale = Vector2.ONE * s
	_view_root.position = _world.position * s
	if viewer:
		_view_mat.set_shader_parameter("center", _world.to_local(viewer.global_position) + viewer_offset)
	_view_mat.set_shader_parameter("soft", _lights.soft)
	var a: Color = _lights.ambient
	_mem_mat.set_shader_parameter("ambient", Vector3(a.r, a.g, a.b))
	_mem_mat.set_shader_parameter("world_pos", _world.position)
	_composite.set_shader_parameter("world_pos", _world.position)
