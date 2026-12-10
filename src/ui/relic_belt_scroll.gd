class_name UiRelicBeltScroll
extends MobileScroll.TapScroll


func _get_minimum_size() -> Vector2:
	# The scroll viewport must not inherit the entire belt's content width.
	return Vector2(72, 54)
