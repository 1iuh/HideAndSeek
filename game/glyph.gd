extends Node2D
## 画一个居中在格子里的字符（@、M、火把 * 等）。会被 2D 光照影响。

var ch := "@"
var color := Color.WHITE
var bg := Color(0, 0, 0, 0)      # 不透明时先画格子底色，用来盖住地板的 "."
var cell := 28.0
var font_size := 26
var outline_size := 0                # > 0 时先画一圈描边（颜色同 color）


func set_look(new_ch: String, new_color: Color) -> void:
	ch = new_ch
	color = new_color
	queue_redraw()


func _draw() -> void:
	if bg.a > 0.0:
		draw_rect(Rect2(1, 1, cell - 2, cell - 2), bg)
	var font: Font = ThemeDB.fallback_font
	var size: Vector2 = font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var asc: float = font.get_ascent(font_size)
	var desc: float = font.get_descent(font_size)
	var pos := Vector2((cell - size.x) * 0.5, (cell - (asc + desc)) * 0.5 + asc)
	if outline_size > 0:
		draw_string_outline(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, outline_size, color)
	draw_string(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
