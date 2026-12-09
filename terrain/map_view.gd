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

const FOREST_THICKET_BG := Color(0.05, 0.1, 0.06)
const FOREST_THICKET_FG := Color(0.3, 0.55, 0.3)
const FOREST_GRASS_BG := Color(0.085, 0.12, 0.075)
const FOREST_GRASS_FG := Color(0.4, 0.58, 0.32)
const FOREST_TREE_FG := Color(0.55, 0.9, 0.45)
const FOREST_PATH_BG := Color(0.12, 0.11, 0.085)
const FOREST_PATH_FG := Color(0.5, 0.45, 0.36)
const GRASS_CHARS := [".", ".", ",", "'", "\"", ".", ",", "."]

var map: Array = []          # Array[String]，含 "." 地板、"#" 墙、"~" 河、"=" 桥、"^" 岩浆；森林还有 "t" 树、":" 土路
var style := "dungeon"       # "dungeon" 地牢 / "forest" 森林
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
			if style == "forest" and _draw_forest(font, c, x, y, r):
				continue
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


## 森林的地块；返回 false 表示交给通用的画法（河、桥）
func _draw_forest(font: Font, c: String, x: int, y: int, r: Rect2) -> bool:
	var h := hash(Vector2i(x, y))                 # 每格固定的随机数：草的样子、颜色深浅
	var k := float(h % 1000) / 1000.0
	match c:
		"#":
			draw_rect(r, FOREST_THICKET_BG)
			_glyph(font, "#", r.position, _shade(FOREST_THICKET_FG, 0.8 + 0.4 * k))   # 密林：和墙一样整格挡死，用 "#"
		"t":
			draw_rect(r, FOREST_GRASS_BG)
			_glyph(font, "♣", r.position, _shade(FOREST_TREE_FG, 0.85 + 0.3 * k))
		":":
			draw_rect(r, FOREST_PATH_BG)
			_glyph(font, ".", r.position, FOREST_PATH_FG)
		"~", "=", "^":
			return false
		_:
			draw_rect(r, FOREST_GRASS_BG)
			_glyph(font, GRASS_CHARS[(h >> 10) % GRASS_CHARS.size()], r.position, _shade(FOREST_GRASS_FG, 0.75 + 0.5 * k))
	return true


## 颜色乘一个亮度系数（不动透明度）
func _shade(c: Color, f: float) -> Color:
	return Color(c.r * f, c.g * f, c.b * f, c.a)


func _glyph(font: Font, ch: String, origin: Vector2, col: Color) -> void:
	var size: Vector2 = font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var asc: float = font.get_ascent(font_size)
	var desc: float = font.get_descent(font_size)
	var pos := origin + Vector2((cell - size.x) * 0.5, (cell - (asc + desc)) * 0.5 + asc)
	draw_string(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)
