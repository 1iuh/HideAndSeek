// 全屏合成：画面 × (环境光 + 光照缓冲)。
// 放在 world 之上、fx（自发光特效）和 HUD 之下的 CanvasLayer 里。
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform sampler2D light_buf : filter_linear;
uniform vec3 ambient;

void fragment() {
	vec3 scene = texture(screen_tex, SCREEN_UV).rgb;
	vec3 light = ambient + texture(light_buf, SCREEN_UV).rgb;
	COLOR = vec4(scene * light, 1.0);
}
