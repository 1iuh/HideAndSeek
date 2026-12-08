// fx 层上自发光的东西（岩浆、闪电电弧）用的材质：叠加混合，视野外不画。
shader_type canvas_item;
render_mode blend_add;

uniform sampler2D view_buf : filter_linear;

void fragment() {
	COLOR.a *= smoothstep(0.35, 0.65, texture(view_buf, SCREEN_UV).g);
}
