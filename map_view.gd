extends Node2D
## 把整张地图画出来：地板 "." 和墙 "#"，每格先画底色再画字符。
## 画在 world 里，之后由光照合成层（light_system.gd）乘上光照。
## 地图切成几块（region），每块一个 MapView 节点：地形改变时只重画那一块。

const FLOOR_BG := Color(0.18, 0.15, 0.125)
const FLOOR_FG := Color(0.64, 0.59, 0.54)
const WALL_BG := Color(0.29, 0.24, 0.2)
const WALL_FG := Color(0.89, 0.82, 0.74)
const WATER_BG := Color(0.02, 0.06, 0.17)    # 河床；"~" 波纹由 water_view.gd 画
const LAVA_BG := Color(0.3, 0.07, 0.02)      # 岩壳；发光的部分由 lava_view.gd 在自发光层画
const BRIDGE_BG := Color(0.27, 0.18, 0.11)
const BRIDGE_FG := Color(0.8, 0.62, 0.42)

var map: Array = []          # Array[String]，含 "." 地板、"#" 墙、"~" 河、"=" 桥、"^" 岩浆
var cell := 28.0
var font_size := 26
var region := Rect2i(0, 0, 1 << 20, 1 << 20)   # 只画这块范围内的格子（格子坐标）


func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	for y in range(region.position.y, mini(region.end.y, map.size())):
		var row: String = map[y]
		for x in range(region.position.x, mini(region.end.x, row.length())):
			var c: String = row[x]
			var r := Rect2(x * cell, y * cell, cell, cell)
			match c:
				"#":
					draw_rect(r, WALL_BG)
					_glyph(font, "#", r.position, WALL_FG)
				"~":
					draw_rect(r, WATER_BG)
				"^":
					draw_rect(r, LAVA_BG)
				"=":
					draw_rect(r, BRIDGE_BG)
					_glyph(font, "=", r.position, BRIDGE_FG)
				_:
					draw_rect(r, FLOOR_BG)
					_glyph(font, ".", r.position, FLOOR_FG)


func _glyph(font: Font, ch: String, origin: Vector2, col: Color) -> void:
	var size: Vector2 = font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var asc: float = font.get_ascent(font_size)
	var desc: float = font.get_descent(font_size)
	var pos := origin + Vector2((cell - size.x) * 0.5, (cell - (asc + desc)) * 0.5 + asc)
	draw_string(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)
