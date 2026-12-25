shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, unshaded;

// Transparent stylised water used for the sea, the river and the town pond.
// The water plane sits at sea level; the terrain bed remains visible through
// it, producing gentle depth colour for free. Ripple bands, glints and the
// pond's shoreline foam are procedural in world space.
uniform vec4 shallow_color : source_color = vec4(0.25, 0.82, 0.84, 0.76);
uniform vec4 deep_color : source_color = vec4(0.10, 0.55, 0.70, 0.84);
uniform vec4 foam_color : source_color = vec4(0.93, 1.0, 0.98, 0.94);
uniform vec2 pond_center = vec2(121.0, 226.0);
uniform vec2 pond_radii = vec2(6.2, 4.4);

varying vec2 planar;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	planar = wp.xz;
}

void fragment() {
	vec2 p = planar;
	float t = TIME;
	float flow_a = sin(p.y * 1.45 + p.x * 0.46 + t * 0.78);
	float flow_b = sin(p.x * 1.62 - p.y * 0.58 - t * 0.55);
	float waves = 0.5 + 0.5 * flow_a * flow_b;
	float glint = pow(0.5 + 0.5 * sin(p.x * 2.35 + sin(p.y * 1.6 + t * 0.55) * 1.45 + t * 0.42), 4.0);
	vec3 col = mix(deep_color.rgb, shallow_color.rgb, 0.32 + 0.42 * waves + 0.18 * glint);
	float alpha = mix(shallow_color.a, deep_color.a, 0.34 + 0.25 * waves);

	// Long, soft current streaks crossing the river channel.
	float streak = smoothstep(0.88, 1.0, sin(p.y * 1.87 + sin(p.x * 0.56 + t * 0.48) * 1.55 - t * 0.42));
	float foam = streak * 0.26;

	// Town pond: elliptical foam ring with an animated scalloped edge.
	vec2 dp = (p - pond_center) / pond_radii;
	float pr = length(dp);
	float ang = atan(dp.y, dp.x);
	float wob = 0.5 + 0.5 * sin(ang * 19.0 + sin(pr * 32.0 - t * 1.6) * 1.4 + t * 0.8);
	float rim = smoothstep(0.935, 1.015, pr) * smoothstep(1.145, 1.035, pr);
	float inner = smoothstep(0.62, 1.02, pr) * smoothstep(1.04, 0.90, pr);
	foam += rim * (0.46 + 0.38 * wob) + inner * (0.13 + 0.13 * wob);
	// Concentric ripples drifting out from the middle of the pond.
	float rings = pow(max(0.0, sin(pr * 31.0 - t * 1.7 + sin(ang * 3.0) * 0.7)), 12.0);
	foam += rings * smoothstep(0.95, 0.25, pr) * 0.34;
	foam = clamp(foam, 0.0, 1.0);
	col = mix(col, foam_color.rgb, foam * 0.82);
	alpha = max(alpha, foam * foam_color.a);

	ALBEDO = col;
	ALPHA = alpha;
}
