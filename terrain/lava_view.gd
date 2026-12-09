extends Node2D
## 岩浆的辉光和 "~" 纹路。放在自发光的 fx 层（在光照合成之后，不被压暗），用叠加混合，
## 所以岩浆在黑暗里也是亮的。翻涌比河水慢得多，偶尔冒一个气泡 "o"。
## 暗红色的岩壳底色由 map_view.gd 画在普通层。

var cells: Array = []        # Array[Vector2i]
var cell := 28.0
var font_size := 26
var t := 0.0


func _process(delta: float) -> void:
	t += delta
	queue_redraw()


func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	var asc: float = font.get_ascent(font_size)
	var desc: float = font.get_descent(font_size)
	for k in cells:
		var p: Vector2i = k
		var origin := Vector2(p) * cell
		# 热度：两层慢速波叠在一起，看起来像岩浆在缓慢翻涌
		var heat := 0.5 + 0.25 * sin(p.x * 1.1 + p.y * 0.7 + t * 0.8) + 0.25 * sin(p.x * 0.5 - p.y * 1.3 - t * 0.55)
		# 冷的地方是暗红的岩壳，热的地方从橙到黄白
		var hot := Color(0.75, 0.16, 0.03).lerp(Color(1.0, 0.5, 0.1), heat).lerp(Color(1.0, 0.8, 0.35), heat * heat * heat)
		draw_rect(Rect2(origin, Vector2(cell, cell)), Color(hot, 0.12 + 0.5 * heat * heat))

		var off := Vector2(sin(t * 0.6 + p.y * 1.7 + p.x * 0.9) * cell * 0.08, 0.0)
		_glyph(font, "~", origin + off, font_size, asc, desc, Color(1.0, 0.7, 0.3, 0.2 + 0.6 * heat * heat))

		# 气泡：每格各自的周期，鼓起来再破掉
		var sd := float(p.x * 7 + p.y * 13)
		var phase := fmod(t * 0.35 + sd * 0.137, 1.0)
		if phase < 0.12:
			var a := phase / 0.12
			var fs := int(font_size * (0.4 + 0.35 * a))
			var bo := origin + Vector2(cell * (0.2 + 0.6 * fmod(sd * 0.31, 1.0)) - cell * 0.5, -cell * 0.15 * a)
			_glyph(font, "o", bo, fs, font.get_ascent(fs), font.get_descent(fs), Color(1.0, 0.9, 0.6, 0.9 * (1.0 - a)))


func _glyph(font: Font, ch: String, origin: Vector2, fs: int, asc: float, desc: float, col: Color) -> void:
	var size: Vector2 = font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := origin + Vector2((cell - size.x) * 0.5, (cell - (asc + desc)) * 0.5 + asc)
	draw_string(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
