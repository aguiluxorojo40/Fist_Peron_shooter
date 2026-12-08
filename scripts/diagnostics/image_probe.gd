class_name ImageProbe
extends RefCounted
## Pure pixel measurements on an Image. No scene access, so it is unit-testable with synthetic images (ADR-0011).
## All returned coordinates are continuous pixel coordinates (a pixel i covers [i, i + 1), centre i + 0.5), the
## same convention as Camera3D.unproject_position, so predicted and measured values are directly comparable.


static func color_distance(a: Color, b: Color) -> float:
	return maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), absf(a.b - b.b))


static func luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


static func srgb_to_linear(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


static func _clip(img: Image, region: Rect2i) -> Rect2i:
	var bounds := Rect2i(Vector2i.ZERO, img.get_size())
	return bounds if region.size == Vector2i.ZERO else region.intersection(bounds)


## Centroid and bounding box of pixels whose every channel is within `tolerance` of `target`.
## Returns {found, count, x, y, bbox}. `count` is scaled by step^2 so it approximates the pixel area.
static func find_color(img: Image, target: Color, tolerance: float, region: Rect2i = Rect2i(), step: int = 1) -> Dictionary:
	var r := _clip(img, region)
	var s := maxi(step, 1)
	var n := 0
	var sx := 0.0
	var sy := 0.0
	var min_x := 1 << 30
	var min_y := 1 << 30
	var max_x := -1
	var max_y := -1
	var y := r.position.y
	while y < r.end.y:
		var x := r.position.x
		while x < r.end.x:
			if color_distance(img.get_pixel(x, y), target) <= tolerance:
				n += 1
				sx += x + 0.5
				sy += y + 0.5
				min_x = mini(min_x, x)
				min_y = mini(min_y, y)
				max_x = maxi(max_x, x)
				max_y = maxi(max_y, y)
			x += s
		y += s
	if n == 0:
		return {"found": false, "count": 0}
	return {
		"found": true,
		"count": n * s * s,
		"x": sx / n,
		"y": sy / n,
		"bbox": Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1),
	}


static func mean_color(img: Image, region: Rect2i = Rect2i(), step: int = 1) -> Color:
	var r := _clip(img, region)
	var s := maxi(step, 1)
	var n := 0
	var acc := Vector3.ZERO
	var y := r.position.y
	while y < r.end.y:
		var x := r.position.x
		while x < r.end.x:
			var c := img.get_pixel(x, y)
			acc += Vector3(c.r, c.g, c.b)
			n += 1
			x += s
		y += s
	if n == 0:
		return Color(0, 0, 0, 1)
	acc /= float(n)
	return Color(acc.x, acc.y, acc.z, 1.0)


## Standard deviation of luma: low on flat or well-filtered areas, high on noisy or aliased ones.
static func stddev_luma(img: Image, region: Rect2i = Rect2i(), step: int = 1) -> float:
	var r := _clip(img, region)
	var s := maxi(step, 1)
	var n := 0
	var sum := 0.0
	var sum_sq := 0.0
	var y := r.position.y
	while y < r.end.y:
		var x := r.position.x
		while x < r.end.x:
			var l := luma(img.get_pixel(x, y))
			sum += l
			sum_sq += l * l
			n += 1
			x += s
		y += s
	if n == 0:
		return 0.0
	var mean := sum / n
	return sqrt(maxf(sum_sq / n - mean * mean, 0.0))


## Fraction of sampled pixels whose largest channel difference exceeds `threshold`.
static func diff_fraction(a: Image, b: Image, threshold: float = 0.02, step: int = 2) -> float:
	if a.get_size() != b.get_size():
		return 1.0
	var s := maxi(step, 1)
	var n := 0
	var changed := 0
	var y := 0
	while y < a.get_height():
		var x := 0
		while x < a.get_width():
			if color_distance(a.get_pixel(x, y), b.get_pixel(x, y)) > threshold:
				changed += 1
			n += 1
			x += s
		y += s
	return float(changed) / float(maxi(n, 1))


## Like diff_fraction but restricted to a region (clipped to the image).
static func diff_fraction_in(a: Image, b: Image, region: Rect2i, threshold: float = 0.02) -> float:
	if a.get_size() != b.get_size():
		return 1.0
	var r := _clip(a, region)
	var n := 0
	var changed := 0
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			n += 1
			if color_distance(a.get_pixel(x, y), b.get_pixel(x, y)) > threshold:
				changed += 1
	return float(changed) / float(maxi(n, 1))


## Number of distinct colours after quantising each channel to `bits` bits: a cheap "how flat is this look" measure.
static func distinct_colors(img: Image, bits: int = 4, step: int = 4) -> int:
	var seen := {}
	var shift := 8 - clampi(bits, 1, 8)
	var y := 0
	while y < img.get_height():
		var x := 0
		while x < img.get_width():
			var c := img.get_pixel(x, y)
			var key := ((int(c.r * 255.0) >> shift) << 16) | ((int(c.g * 255.0) >> shift) << 8) | (int(c.b * 255.0) >> shift)
			seen[key] = true
			x += maxi(step, 1)
		y += maxi(step, 1)
	return seen.size()


## Angle in degrees between the line p1 -> p2 and the screen vertical (0 = perfectly vertical on screen).
static func angle_from_vertical_deg(p1: Vector2, p2: Vector2) -> float:
	return rad_to_deg(atan2(p2.x - p1.x, p2.y - p1.y))


## Focal length in pixels implied by a feature seen `offset_px` from the image centre at `angle_rad` off-axis.
static func implied_focal(offset_px: float, angle_rad: float) -> float:
	var t := tan(angle_rad)
	return INF if absf(t) < 1e-6 else offset_px / t


## Draws a cross on the image (used to annotate predicted/measured positions in screenshots).
static func draw_cross(img: Image, pos: Vector2, color: Color, arm: int = 8) -> void:
	var cx := int(pos.x)
	var cy := int(pos.y)
	for d in range(-arm, arm + 1):
		for p in [Vector2i(cx + d, cy), Vector2i(cx, cy + d)]:
			var q: Vector2i = p
			if q.x >= 0 and q.y >= 0 and q.x < img.get_width() and q.y < img.get_height():
				img.set_pixelv(q, color)
