// 烟雾的样子：画在 fx 层（光照合成之后），普通混合，会盖住后面的地面和角色。
// 形状 = 每格浓度（双线性放大）× 翻滚的噪声；颜色 = 灰色 × (环境光 + 光照缓冲)，再加一点底色，
// 所以靠近火把是暖色、在全黑处也是一团看得见的灰烟。挡光挡视线的计算不在这里，在 light.gdshader。
shader_type canvas_item;

uniform sampler2D density_tex : filter_linear, repeat_disable;  // 每格一个像素的浓度（画面用，已平滑过渡）
uniform sampler2D light_buf : filter_linear;                    // LightSystem.light_buffer
uniform sampler2D view_buf : filter_linear;                     // 玩家视野（fov.gd）：R = 只算墙的可见度
uniform vec3 ambient;
uniform vec2 map_px;
uniform float cell_px = 28.0;
uniform vec3 albedo = vec3(0.85, 0.86, 0.9);   // 烟的颜色
uniform vec3 base_glow = vec3(0.13, 0.13, 0.15);  // 全黑时也保留的一点灰，保证看得出是烟
uniform float scatter_cells = 1.6;               // 从多远的地方收集散射光（格）

varying vec2 wp;                // world 坐标（像素）

void vertex() {
	wp = VERTEX;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
			   mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.3, 9.1);
		a *= 0.5;
	}
	return v;
}

void fragment() {
	float d = texture(density_tex, wp / map_px).r;
	if (d < 0.004) {
		discard;
	}
	vec2 p = wp / cell_px;
	vec2 drift = vec2(TIME * 0.12, -TIME * 0.07);
	// 用一层噪声扭曲另一层噪声的坐标，得到翻滚、卷曲的烟团
	float warp = fbm(p * 0.5 - drift * 0.7);
	float n = fbm(p * 0.8 + drift + vec2(warp * 1.5, -warp));
	float puff = d * (0.55 + 0.9 * n);
	// 视野外不画。用只算墙的可见度：站在烟外看得见整团烟（烟后面的东西才被挡住）
	float a = smoothstep(0.04, 0.4, puff) * 0.93 * smoothstep(0.35, 0.65, texture(view_buf, SCREEN_UV).r);
	// 厚的地方亮、缝隙暗，看起来有体积
	float shade = mix(0.55, 1.15, smoothstep(0.3, 0.8, n));
	// 光照缓冲里烟内部的光已经被烟挡暗了。烟本身应该被附近的光照亮（散射），
	// 所以在周围一圈采样，取平均和中心的较大者
	vec2 px = SCREEN_PIXEL_SIZE * cell_px * scatter_cells;
	vec3 c0 = texture(light_buf, SCREEN_UV).rgb;
	vec3 ring = vec3(0.0);
	for (int k = 0; k < 8; k++) {
		float ang = float(k) * 0.785398 + 0.3;
		ring += texture(light_buf, SCREEN_UV + vec2(cos(ang), sin(ang)) * px).rgb;
	}
	vec3 light = ambient + max(c0, ring * (0.85 / 8.0));
	vec3 col = albedo * shade * light + base_glow * shade;
	COLOR = vec4(col, a);
}
