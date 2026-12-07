shader_type canvas_item;

varying vec2 v_right;
varying vec2 v_down;
varying vec4 v_modulate;

void vertex() {
	// Extract unit rotation axes directly from MODEL_MATRIX — zero per-frame GDScript uniform updates!
	vec2 rx = MODEL_MATRIX[0].xy;
	vec2 dy = MODEL_MATRIX[1].xy;
	v_right = (length(rx) > 0.0001) ? normalize(rx) : vec2(1.0, 0.0);
	v_down = (length(dy) > 0.0001) ? normalize(dy) : vec2(0.0, 1.0);
	v_modulate = COLOR;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	if (tex.a < 0.01) {
		discard;
	}
	// Local offset from sprite center (-1..1) mapped into world orientation
	vec2 local_p = (UV - vec2(0.5)) * 2.0;
	vec2 world_off = v_right * local_p.x + v_down * local_p.y;
	vec2 sun_2d = normalize(vec2(-0.68, -0.58));
	// Sunward side gets warm highlight (+15%), shadow side gets cool steel shade (-15%)
	float ndotl = clamp(dot(world_off, sun_2d) * 1.15, -1.0, 1.0);
	vec3 lit = tex.rgb * (1.0 + ndotl * 0.15);
	// Subtle metallic specular glint on bright sunward bevels
	float spec = max(0.0, ndotl) * smoothstep(0.45, 0.85, dot(tex.rgb, vec3(0.333)));
	lit += vec3(1.0, 0.96, 0.86) * spec * 0.10;
	COLOR = vec4(lit, tex.a) * v_modulate;
}
