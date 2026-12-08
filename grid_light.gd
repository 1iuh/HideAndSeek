extends Sprite2D
## 一个光源。由 light_system.gd 创建和管理，画在光照缓冲里，不在 world 里。
## 位置用 world 坐标（像素）；要跟着某个节点走就设 follow，跟随的节点被删掉时光也会自动删掉。
## 每帧由 LightSystem 把下面这些属性同步给 shader。

var color := Color.WHITE
var energy := 1.0
var radius := 100.0             # 照射半径（像素）
var enabled := true
var shadows := true
var is_source := true           # false = 不算光源（比如河的反射光），河在统计照到自己的光时会跳过它
var follow: Node2D = null       # 跟随的节点（在 world 里）
var follow_offset := Vector2.ZERO
