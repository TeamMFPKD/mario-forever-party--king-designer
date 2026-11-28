extends LineEdit

class_name UiLineEditInputBlocker

## 手机软键盘避让 + 焦点期间屏蔽玩家按键。
##
## 避让对象是 avoid_target_path 指向的面板（不是输入框自己）：键盘弹起时整块面板上移，
## 输入框停在键盘上方，同时不会出现"输入框独自上浮、发送按钮留在原地"的错位。
## 面板必须是 Control 的非容器子节点，容器会重排子节点位置，写 position 无效。
##
## 键盘高度用 DisplayServer 读，再除以视口缩放换算成 canvas 单位：
## 手机端走 CONTENT_SCALE_MODE_VIEWPORT（canvas 恒 1920×1080），键盘弹起不会让 canvas 变矮，
## 只能主动读高度。

const PLAYER_ACTIONS: Array[String] = ["move_up", "move_down", "move_left", "move_right", "move_fire", "move_jump", "restart", "photo"]
## 与 GameRoomSize 固定下来的 canvas 高度一致
const CANVAS_HEIGHT: float = 1080.0
## 面板至少留多少 px 在屏幕内，避免键盘极高时整块被推出可视区
const MIN_VISIBLE_HEIGHT: float = 180.0
const SLIDE_TIME: float = 0.12

@export var avoid_target_path: NodePath

var _saved_events: Dictionary = {}
var _target: Control
var _base_position: Vector2
var _base_ready: bool = false
var _last_keyboard: float = -1.0
var _tween: Tween
var _poll: Timer
## 桌面调试用：>= 0 时替代真实键盘高度；-1 表示读真实值
var _debug_keyboard: float = -1.0


func _ready() -> void:
	# Godot 内置右键菜单默认 16px，这里让它跟随本控件的字号（见 TextContextMenu）
	TextContextMenu.apply(self)
	focus_entered.connect(_on_focus_entered)
	focus_exited.connect(_on_focus_exited)
	tree_exiting.connect(_restore_inputs)

	if avoid_target_path != NodePath():
		_target = get_node_or_null(avoid_target_path) as Control

	_poll = get_node_or_null("KeyboardPoll") as Timer
	if _poll != null:
		_poll.timeout.connect(_on_poll)
		_poll.stop()


func _on_focus_entered() -> void:
	_block()
	_capture_base()
	_last_keyboard = -1.0
	if _poll != null:
		_poll.start()
	_on_poll()


func _on_focus_exited() -> void:
	# 同一面板内从一个输入框切到另一个时不复位，避免面板先弹回再上移的抖动。
	await get_tree().process_frame
	if not is_inside_tree():
		return
	var focus_owner: Control = get_viewport().gui_get_focus_owner()
	if focus_owner is UiLineEditInputBlocker \
			and (focus_owner as UiLineEditInputBlocker)._target == _target:
		return
	if _poll != null:
		_poll.stop()
	_last_keyboard = -1.0
	_slide_to(_base_position)
	_restore_inputs()


## 记录面板的"无键盘"基准位置；面板被重新布局过（换语言、改字号）时也靠它复位。
func _capture_base() -> void:
	if _target == null or _base_ready:
		return
	_base_position = _target.position
	_base_ready = true


func _on_poll() -> void:
	var keyboard: float = _keyboard_height()
	if is_equal_approx(keyboard, _last_keyboard):
		return
	_last_keyboard = keyboard
	_apply_keyboard(keyboard)


func _keyboard_height() -> float:
	if _debug_keyboard >= 0.0:
		return _debug_keyboard
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return 0.0
	var scale_y: float = get_viewport_transform().get_scale().y
	if scale_y <= 0.0:
		return 0.0
	return float(DisplayServer.virtual_keyboard_get_height()) / scale_y


func _apply_keyboard(keyboard: float) -> void:
	if _target == null or not _base_ready:
		return
	# 面板底边被键盘顶掉多少就上移多少；上限保证面板不会被整块推出屏幕。
	var covered: float = maxf(0.0, _base_position.y + _target.size.y - (CANVAS_HEIGHT - keyboard))
	var max_shift: float = maxf(0.0, _target.size.y - MIN_VISIBLE_HEIGHT)
	_slide_to(_base_position - Vector2(0.0, minf(covered, max_shift)))


func _slide_to(target_position: Vector2) -> void:
	if _target == null:
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_target, "position:y", target_position.y, SLIDE_TIME)


## 调试用：桌面端没有真实软键盘，用它模拟某档键盘高度（canvas 单位）验证布局。
func debug_set_keyboard_height(height: float) -> void:
	_debug_keyboard = maxf(0.0, height)
	_last_keyboard = -1.0
	_capture_base()
	_on_poll()


func _block() -> void:
	_saved_events.clear()
	for action: String in PLAYER_ACTIONS:
		var key_events: Array[InputEvent] = []
		for event: InputEvent in InputMap.action_get_events(StringName(action)):
			if event is InputEventKey:
				key_events.append(event)
				InputMap.action_erase_event(StringName(action), event)
		if not key_events.is_empty():
			_saved_events[action] = key_events


func _restore_inputs() -> void:
	for action: String in _saved_events:
		var events: Array[InputEvent] = _saved_events[action]
		for event: InputEvent in events:
			InputMap.action_add_event(StringName(action), event)
	_saved_events.clear()
