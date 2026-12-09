// 玩家视野（FOV）：画进视野缓冲。和 light.gdshader 是同一套步进（同样的采样点、墙遮罩、烟），
// 只是"光源"换成玩家的眼睛、没有衰减、覆盖整张地图。
//   R = 只算墙的可见度（烟自己的画面用它：站在烟外看得见这团烟）
//   G = 算上墙和烟的可见度 = 透光率（其它东西都用它；>= 0.5 和 LightSystem.ray_clear 一致）
// 改阴影判定时，这里、light.gdshader、ray_transmittance() 三处一起改。
shader_type canvas_item;

uniform sampler2D wall_mask : filter_linear, repeat_disable;
uniform sampler2D wall_mask_hard : filter_nearest, repeat_disable;
uniform sampler2D smoke_mask : filter_linear, repeat_disable;
uniform vec2 map_px;
uniform float cell_px = 28.0;
uniform vec2 center;            // 眼睛的位置（world 坐标，像素）
uniform bool soft = true;
uniform bool enabled = true;    // 关掉 = 全图可见
uniform float step_px = 3.0;
uniform float edge_bias = 0.0137;
uniform float smoke_k = 1.5;
uniform float radius_cells = 7.0;  // 视野距离（格）：格子中心在这个距离内算看得到，边缘前后各 0.75 格渐变

varying vec2 wp;

void vertex() {
	wp = VERTEX;
}

float wall_at(vec2 q) {
	vec2 uv = (q + vec2(edge_bias)) / map_px;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x >= 1.0 || uv.y >= 1.0) {
		return 1.0;
	}
	if (soft) {
		return texture(wall_mask, uv).r;
	}
	return step(0.5, texture(wall_mask_hard, uv).r);
}

void fragment() {
	if (!enabled) {
		COLOR = vec4(1.0, 1.0, 0.0, 1.0);
	} else {
		vec2 d = center - wp;
		float dist = length(d) / cell_px;
		float range = 1.0 - smoothstep(radius_cells - 0.75, radius_cells + 0.75, dist);
		int n = range > 0.0 ? int(ceil(length(d) / step_px)) : 0;   // 超出距离：不用步进
		float vis = range;
		float smoke = 0.0;
		for (int i = 0; i < n; i++) {
			vec2 q = wp + d * (float(i) / float(n));
			vis *= 1.0 - wall_at(q);
			if (vis < 0.004) {
				break;
			}
			smoke += texture(smoke_mask, q / map_px).r;
		}
		float t = vis;
		if (n > 0) {
			t *= exp(-smoke_k * smoke * (length(d) / float(n)) / cell_px);
		}
		COLOR = vec4(vis, t, 0.0, 1.0);
	}
}
