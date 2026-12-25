shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

// Animated, self-contained pond surface. The disc mesh carries planar UVs in
// [0,1]^2; no external texture is required. TIME drives gentle overlapping
// ripples, a moving crest highlight and a soft foam ring at the bank.
uniform vec3 deep_color : source_color = vec3(0.07, 0.36, 0.56);
uniform vec3 shallow_color : source_color = vec3(0.20, 0.72, 0.80);
uniform vec3 highlight_color : source_color = vec3(0.69, 0.94, 0.95);
uniform vec3 foam_color : source_color = vec3(0.90, 0.99, 0.95);
uniform float wave_speed = 1.0;
uniform float ripple_contrast = 0.30;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = clamp(length(p), 0.0, 1.0);
	vec2 w = world_pos.xz;
	float t = TIME * wave_speed;
	float a = sin(w.x * 3.1 + t * 1.55 + sin(w.y * 2.5 + t * 0.55) * 1.2);
	float b = sin(w.y * 4.4 - t * 1.20 + sin(w.x * 2.0 + t * 0.45) * 1.1);
	float c = sin((w.x + w.y * 0.8) * 4.4 + t * 0.9);
	float ripples = pow(clamp(a * b * 0.5 + 0.5, 0.0, 1.0), 2.2);
	float crest = pow(clamp(c * 0.5 + 0.5, 0.0, 1.0), 16.0);
	vec3 col = mix(deep_color, shallow_color, smoothstep(0.12, 0.98, r) * 0.92);
	col = mix(col, highlight_color, clamp(ripples * ripple_contrast + crest * 0.32, 0.0, 1.0));
	float angle = atan(p.y, p.x);
	float foam_band = smoothstep(0.84, 0.955, r) * (1.0 - smoothstep(0.965, 0.998, r));
	float foam = foam_band * (0.52 + 0.34 * sin(angle * 11.0 + t * 1.1) + 0.10 * sin(angle * 23.0 - t * 1.7));
	col = mix(col, foam_color, clamp(foam, 0.0, 0.62));
	ALBEDO = col;
	ROUGHNESS = 0.16;
	SPECULAR = 0.72;
	METALLIC = 0.0;
	EMISSION = highlight_color * crest * 0.12;
}
