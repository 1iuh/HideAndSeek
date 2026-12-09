// 地图记忆：每格一个像素，画进一个从不清空的 SubViewport，所以只增不减。
// 一格里有任一采样点"在视野内并且够亮"，这一格就记住（墙格的采样点会落在墙面那一条上）。
shader_type canvas_item;

uniform sampler2D view_buf : filter_linear;
uniform sampler2D light_buf : filter_linear;
uniform vec3 ambient;
uniform vec2 world_pos;         // world 节点在屏幕上的位置（含震屏）
uniform vec2 screen_size;
uniform float cell_px = 28.0;
uniform float min_lum = 0.15;   // 够这么亮才算"看清了"

varying vec2 cpos;              // 格子坐标（这个 SubViewport 一格一个像素）

void vertex() {
	cpos = VERTEX;
}

void fragment() {
	vec2 c = floor(cpos);
	float seen = 0.0;
	for (int j = 0; j < 3; j++) {
		for (int i = 0; i < 3; i++) {
			vec2 w = (c + vec2(float(i), float(j)) / 3.0 + 1.0 / 6.0) * cell_px;
			vec2 uv = (w + world_pos) / screen_size;
			float v = texture(view_buf, uv).g;
			vec3 l = ambient + texture(light_buf, uv).rgb;
			if (v >= 0.5 && dot(l, vec3(0.3, 0.59, 0.11)) >= min_lum) {
				seen = 1.0;
			}
		}
	}
	COLOR = vec4(1.0, 1.0, 1.0, seen);  // 普通混合：seen = 0 时什么都不变
}
