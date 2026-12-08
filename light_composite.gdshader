// 全屏合成：画面 × (环境光 + 光照缓冲)，再按玩家视野（fov.gd）处理：
//   视野内 → 正常光照；视野外但记得 → 暗灰色的记忆；没见过 → 黑。
// 放在 world 之上、fx（自发光特效）和 HUD 之下的 CanvasLayer 里。
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform sampler2D light_buf : filter_linear;
uniform vec3 ambient;
uniform bool has_view = false;  // 没接视野时 = 全图可见
uniform sampler2D view_buf : filter_linear;                       // fov.gd 的视野缓冲（G = 可见度）
uniform sampler2D memory_tex : filter_nearest, repeat_disable;    // 每格一个像素，R = 记得这一格
uniform vec2 world_pos;         // world 节点在屏幕上的位置（含震屏）
uniform vec2 map_px;
uniform vec3 memory_color = vec3(0.3, 0.32, 0.42);  // 记忆里的地图：画面亮度 × 这个颜色

void fragment() {
	vec3 scene = texture(screen_tex, SCREEN_UV).rgb;
	vec3 light = ambient + texture(light_buf, SCREEN_UV).rgb;
	vec3 lit = scene * light;
	if (has_view) {
		float v = smoothstep(0.35, 0.65, texture(view_buf, SCREEN_UV).g);
		vec2 muv = (SCREEN_UV / SCREEN_PIXEL_SIZE - world_pos) / map_px;
		float mem = 0.0;
		if (muv.x >= 0.0 && muv.y >= 0.0 && muv.x < 1.0 && muv.y < 1.0) {
			mem = step(0.5, texture(memory_tex, muv).r);
		}
		vec3 remembered = vec3(dot(scene, vec3(0.3, 0.59, 0.11))) * memory_color * mem;
		lit = mix(remembered, lit, v);
	}
	COLOR = vec4(lit, 1.0);
}
