// 一个光源：画进光照缓冲（叠加混合）。
// 衰减来自精灵纹理（径向渐变）的 alpha；阴影是从当前像素朝光源一步步采样：
//   - 墙体遮罩：碰到墙就变暗（硬阴影 = 直接挡死）
//   - 烟浓度遮罩：把沿途的烟浓度累加起来（光学厚度），最后乘 exp(-smoke_k × 厚度)
//
// 注意：这里的判定和 light_system.gd 的 ray_transmittance() 一模一样（同样的采样点、
// 墙用最近邻 + 阈值 0.5、烟用双线性），游戏逻辑（法师视线、每格亮度）就是靠这一点和画面保持一致的。
// 改这里就要同步改 ray_transmittance()。
shader_type canvas_item;
render_mode blend_add;

uniform sampler2D wall_mask : filter_linear, repeat_disable;        // 柔和阴影用
uniform sampler2D wall_mask_hard : filter_nearest, repeat_disable;  // 硬阴影用（和 CPU 判定一致）
uniform sampler2D smoke_mask : filter_linear, repeat_disable;       // 每格一个像素的烟浓度（0~1）
uniform vec2 map_px;            // 地图像素尺寸（遮罩覆盖的范围）
uniform float cell_px = 28.0;   // 一格多少像素（烟的光学厚度按格算）
uniform vec2 center;            // 光源位置（world 坐标，像素）
uniform float radius;           // 光照半径（像素）
uniform vec3 light_color;       // 颜色 × 亮度，可以超过 1
uniform bool shadows = true;
uniform bool soft = true;       // 柔和阴影：遮罩线性插值，在硬边两侧各晕开约半格遮罩像素
uniform float step_px = 3.0;    // 步进距离，由 LightSystem.STEP_PX 传进来
uniform float edge_bias = 0.0137; // 由 LightSystem.EDGE_BIAS 传进来，见那里的说明
uniform float smoke_k = 2.5;    // 由 LightSystem.SMOKE_K 传进来：穿过一格满浓度的烟，光学厚度是多少

float wall_at(vec2 q) {
	vec2 uv = (q + vec2(edge_bias)) / map_px;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x >= 1.0 || uv.y >= 1.0) {
		return 1.0;             // 地图外当成墙
	}
	if (soft) {
		return texture(wall_mask, uv).r;
	}
	return step(0.5, texture(wall_mask_hard, uv).r);
}

void fragment() {
	float fall = texture(TEXTURE, UV).a;
	float vis = 1.0;
	if (shadows && fall > 0.002) {
		vec2 p = center + (UV * 2.0 - 1.0) * radius;
		vec2 d = center - p;
		int n = int(ceil(length(d) / step_px));
		float smoke = 0.0;      // 沿途烟浓度之和
		for (int i = 0; i < n; i++) {
			vec2 q = p + d * (float(i) / float(n));
			vis *= 1.0 - wall_at(q);
			if (vis < 0.004) {
				break;
			}
			smoke += texture(smoke_mask, q / map_px).r;
		}
		if (n > 0) {
			vis *= exp(-smoke_k * smoke * (length(d) / float(n)) / cell_px);
		}
	}
	COLOR = vec4(light_color * fall * vis, 1.0);
}
