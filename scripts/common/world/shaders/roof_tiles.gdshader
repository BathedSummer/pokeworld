shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx, cull_disabled;

// Reusable stylised roof-tile material for low-poly buildings.
// Truncated hip meshes supply UVs in metres; tile_density controls the
// number of tiles per metre. Override the colour/seam uniforms per building.
uniform vec3 base_color : source_color = vec3(0.90, 0.52, 0.23);
uniform vec3 edge_color : source_color = vec3(0.48, 0.24, 0.16);
uniform vec3 highlight_color : source_color = vec3(0.99, 0.78, 0.42);
uniform vec2 tile_density = vec2(2.35, 2.05);
uniform float seam_x = 0.055;
uniform float seam_y = 0.15;
uniform float row_offset = 0.5;
uniform float curvature = 0.22;
uniform float roughness = 0.86;

void fragment() {
	vec2 coord = UV * tile_density;
	float row = floor(coord.y);
	coord.x += mod(row, 2.0) * row_offset;
	vec2 cell = fract(coord);
	float dx = abs(cell.x - 0.5) * 2.0;
	float edge_x = smoothstep(1.0 - seam_x * 2.0, 1.0, dx);
	float edge_y = 1.0 - smoothstep(0.0, seam_y, min(cell.y, 1.0 - cell.y));
	float seam = max(edge_x, edge_y);
	float bulge = 1.0 - curvature * dx * dx;
	vec3 col = mix(base_color * bulge, edge_color, seam * 0.92);
	float lip = smoothstep(0.45, 0.92, cell.y) * (1.0 - edge_x) * (1.0 - seam_y);
	col = mix(col, highlight_color, lip * 0.38);
	ALBEDO = col;
	ROUGHNESS = mix(roughness, 0.96, seam);
	METALLIC = 0.0;
}
