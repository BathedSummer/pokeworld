shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

// Stage 2 ground: vertex colours come from ChunkPlanner (biome, path, wet
// margins, exposed rock). A restrained procedural stipple keeps the 2 m grid
// from looking like flat-shaded polygons while staying deterministic in
// world space, so adjacent chunks meet without seams.
uniform float brightness : hint_range(0.5, 1.8) = 1.16;
uniform float stipple_strength : hint_range(0.0, 0.3) = 0.075;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 base = COLOR.rgb;
	vec2 p = world_pos.xz;
	// Fine grass-like flecks, evaluated per 0.28 m cell in world space.
	vec2 cell = floor(p * 3.55);
	float hash = fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
	float fleck = step(0.86, hash) * 0.65 + step(hash, 0.08) * 0.35;
	// Only tint vegetated areas; sandy tracks and rock stay clean.
	float greenness = smoothstep(0.015, 0.10, base.g - base.r * 0.82);
	float variation = (fleck - 0.16) * stipple_strength * 2.2;
	float bands = sin(p.x * 0.19 + sin(p.y * 0.13) * 1.8) * sin(p.y * 0.21 + p.x * 0.07);
	vec3 tinted = base * brightness + vec3(0.055, 0.095, 0.025) * variation * greenness;
	tinted += vec3(0.028, 0.040, 0.008) * bands * greenness;
	ALBEDO = clamp(tinted, vec3(0.0), vec3(1.0));
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
}
