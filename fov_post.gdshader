// 玩家视野的后处理：画在 fx 层之后、HUD 之前，读整个画面（光照、岩浆、河面、烟、闪电都已经画好）。
//   视野内：原样
//   视野外、去过：实时画面压暗、去饱和、偏冷（看得到哪里有光，但看不到人，法师的显示由 main.gd 控制）
//   没去过：黑
// 视野边缘在 3×3 个点上取平均，过渡大约 edge_px 宽，不会切得太硬。
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform sampler2D view_buf : filter_linear;                      // fov.gd 的视野缓冲（G = 可见度）
uniform sampler2D memory_tex : filter_linear, repeat_disable;    // 每格一个像素，R = 去过；线性采样让迷雾边缘柔和
uniform vec2 world_pos;         // world 节点在屏幕上的位置（含震屏）
uniform vec2 map_px;
uniform vec2 canvas_size;       // 画布尺寸（1280×720）。不能用 SCREEN_PIXEL_SIZE：Retina / 拉大窗口时那是真实像素
uniform float edge_px = 10.0;   // 视野边缘渐变的半宽（像素）
uniform float dim = 0.45;       // 视野外的亮度
uniform float desat = 0.3;      // 视野外去掉多少饱和度
uniform vec3 tint = vec3(0.82, 0.9, 1.2);  // 视野外偏冷

void fragment() {
	vec3 c = texture(screen_tex, SCREEN_UV).rgb;
	vec2 px = edge_px / canvas_size;
	float v = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			v += texture(view_buf, SCREEN_UV + vec2(float(i), float(j)) * px).g;
		}
	}
	v = smoothstep(0.3, 0.7, v / 9.0);
	vec2 muv = (SCREEN_UV * canvas_size - world_pos) / map_px;
	float mem = 0.0;
	if (muv.x >= 0.0 && muv.y >= 0.0 && muv.x < 1.0 && muv.y < 1.0) {
		mem = smoothstep(0.2, 0.8, texture(memory_tex, muv).r);
	}
	float lum = dot(c, vec3(0.3, 0.59, 0.11));
	// 越亮的东西（岩浆、火把附近）越保留原色，只有暗部去饱和、偏冷
	float bright = smoothstep(0.25, 0.8, lum);
	vec3 outside = mix(c, vec3(lum), desat * (1.0 - bright)) * mix(tint, vec3(1.0), bright) * dim * mem;
	COLOR = vec4(mix(outside, c, v), 1.0);
}
