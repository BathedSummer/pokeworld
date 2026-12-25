extends SceneTree
func _initialize() -> void:
	var P = preload("res://scripts/world/chunk_planner.gd")
	var region: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/h01_region.json"))
	var center: Vector2i = Vector2i(4, 6)
	var totals := {"trees": 0, "rocks": 0, "flowers": 0, "signs": 0, "structures": 0, "shore": 0, "water": 0}
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var c: Vector2i = center + Vector2i(dx, dz)
			var p: Dictionary = P.plan_chunk(region, c)
			if c != Vector2i(4, 6):
				continue
			var parts: Array[String] = []
			for key in ["trees", "rocks", "flowers", "signs", "structures", "shore_walls"]:
				var arr: Array = p.get(key, [])
				var outkey: String = "shore" if key == "shore_walls" else key
				totals[outkey] += arr.size()
				parts.append("%s=%d" % [key, arr.size()])
			var w: Dictionary = p.get("water", {})
			if w.get("visible", false):
				totals["water"] += 1
			var terr: Dictionary = p.get("terrain", {})
			var raw_v: Variant = terr.get("vertices", [])
			var ymin := 99.0
			var ymax := -99.0
			if raw_v is PackedVector3Array:
				for v in raw_v:
					ymin = minf(ymin, v.y)
					ymax = maxf(ymax, v.y)
			if c == Vector2i(4, 6):
				print("TERRAIN_KEYS ", terr.keys())
				for kk in terr.keys():
					var vv: Variant = terr[kk]
					if vv is PackedVector3Array or vv is PackedInt32Array or vv is PackedColorArray or vv is PackedVector2Array:
						print("   ", kk, " type=", typeof(vv), " size=", vv.size(), " first=", vv[0])
					elif vv is Array:
						print("   ", kk, " Array size=", vv.size(), " first=", vv[0] if not vv.is_empty() else null)
					else:
						print("   ", kk, "=", vv)
				print("FULL WATER ", w)
				print("ROCKS ", p.get("rocks", []).slice(0, 2))
				print("FLOWERS ", p.get("flowers", []).slice(0, 2))
			print("CH(%d,%d) %s water=%s tri=%d y=[%.2f,%.2f] budget=%s" % [c.x, c.y, " ".join(parts), str(w.get("visible", false)), int(terr.get("triangle_count", 0)), ymin, ymax, str(p.get("budget", {}))])
			for s in p.get("structures", []):
				print("   STRUCT ", s)
			for s in p.get("signs", []):
				print("   SIGN ", s)
			if not p.get("structures", []).is_empty() or not p.get("signs", []).is_empty():
				for s in p.get("shore_walls", []):
					print("   SHORE ", s)
			if dx == -2 and dz == 0:
				print("TREE_SAMPLE ", p.get("trees", [])[0] if not p.get("trees", []).is_empty() else {})
				print("ROCK_SAMPLE ", p.get("rocks", [])[0] if not p.get("rocks", []).is_empty() else {})
				print("FLOWER_SAMPLE ", p.get("flowers", [])[0] if not p.get("flowers", []).is_empty() else {})
				print("WATER_KEYS ", w.keys())
				print("TOP_KEYS ", p.keys())
	print("TOTALS25 ", totals)
	quit()
