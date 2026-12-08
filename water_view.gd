extends Node2D
## 河面的 "~" 波纹。画在 fx 层（光照合成之后），叠加混合；shader 读光照缓冲，
## 把照到水面的光染蓝、放大 GAIN 倍，所以火把、提灯、火球一靠近，水面就泛起光来，没光时几乎看不见。
## 河床的深蓝底色由 map_view.gd 画在 world 里；把光反射到岸上的部分在 main.gd 的 _update_river。

const GAIN := 2.6
const TINT := Color(0.3, 0.6, 1.0)  # 照到水面的光会被染成这个蓝色
const TINT_MIX := 0.75              # 0 = 保留光原本的颜色，1 = 完全染蓝

const SHADER := """
shader_type canvas_item;
render_mode blend_add;
uniform sampler2D light_buf : filter_linear;
uniform sampler2D view_buf : filter_linear;  // 玩家视野（fov.gd），视野外不画
uniform vec3 ambient;
uniform float gain = 2.6;
uniform vec3 tint = vec3(0.3, 0.6, 1.0);
uniform float tint_mix = 0.75;
void fragment() {
	// 光照缓冲里是照到这里的光（不含环境光）。先按亮度把光染蓝（橙色火把照过来也是蓝的），再放大
	vec3 lc = texture(light_buf, SCREEN_UV).rgb;
	float lum = dot(lc, vec3(0.3, 0.59, 0.11));
	vec3 lit = mix(lc, tint * lum * 1.5, tint_mix) * gain + ambient;
	float v = smoothstep(0.35, 0.65, texture(view_buf, SCREEN_UV).g);
	COLOR = vec4(COLOR.rgb * lit * COLOR.a * v, 1.0);
}
"""

var cells: Array = []        # Array[Vector2i]
var cell := 28.0
var font_size := 26
var light_buffer: Texture2D  # LightSystem.light_buffer
var view_buffer: Texture2D   # Fov.view_buffer
var ambient := Color(0.1, 0.1, 0.1)
var t := 0.0


func _ready() -> void:
	var sh := Shader.new()
	sh.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("light_buf", light_buffer)
	mat.set_shader_parameter("view_buf", view_buffer)
	mat.set_shader_parameter("ambient", Vector3(ambient.r, ambient.g, ambient.b))
	mat.set_shader_parameter("gain", GAIN)
	mat.set_shader_parameter("tint", Vector3(TINT.r, TINT.g, TINT.b))
	mat.set_shader_parameter("tint_mix", TINT_MIX)
	material = mat


func _process(delta: float) -> void:
	t += delta
	queue_redraw()


func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	var size: Vector2 = font.get_string_size("~", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var asc: float = font.get_ascent(font_size)
	var desc: float = font.get_descent(font_size)
	var base := Vector2((cell - size.x) * 0.5, (cell - (asc + desc)) * 0.5 + asc)
	for k in cells:
		var p: Vector2i = k
		var origin := Vector2(p) * cell
		# 主波纹：沿 x 往右流；闪光：更快、更碎的高光
		var wave := 0.5 + 0.5 * sin(p.x * 0.9 + p.y * 0.5 - t * 2.4)
		var glint := pow(0.5 + 0.5 * sin(p.x * 2.3 - p.y * 1.7 + t * 4.3), 6.0)
		# 水面本身：被照到时整格泛蓝
		draw_rect(Rect2(origin, Vector2(cell, cell)), Color(0.06, 0.25, 0.75, 0.3 + 0.1 * wave))
		var off := Vector2(sin(t * 1.8 + p.y * 1.3 + p.x * 0.4) * cell * 0.1, (wave - 0.5) * cell * 0.12)
		var col := Color(0.2, 0.55, 1.0).lerp(Color(0.75, 0.9, 1.0), glint)
		col.a = minf(1.0, 0.45 + 0.3 * wave + 0.4 * glint)
		draw_string(font, origin + base + off, "~", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)
