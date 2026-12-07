shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform vec2 viewport_size = vec2(1280.0, 720.0);
// Each vec4 = (screen_uv_x, screen_uv_y, current_radius_uv_x, strength)
uniform int wave_count = 0;
uniform vec4 waves[4];

void fragment() {
	vec2 uv = SCREEN_UV;
	float aspect = viewport_size.x / max(1.0, viewport_size.y);
	vec2 disp = vec2(0.0);
	float chroma = 0.0;
	for (int i = 0; i < 4; i++) {
		if (i >= wave_count) {
			break;
		}
		vec4 w = waves[i];
		vec2 diff = uv - w.xy;
		diff.y /= aspect;
		float d = length(diff);
		float band = 0.032;
		float ring = exp(-pow((d - w.z) / band, 2.0));
		vec2 dir = (d > 0.0001) ? (diff / d) : vec2(0.0);
		disp += dir * ring * w.w;
		chroma += ring * w.w;
	}
	vec2 sample_uv = clamp(uv - disp, vec2(0.001), vec2(0.999));
	vec3 col = texture(screen_tex, sample_uv).rgb;
	// Subtle bright shock-front rim
	col += vec3(1.0, 0.92, 0.78) * clamp(chroma * 6.5, 0.0, 0.18);
	COLOR = vec4(col, 1.0);
}
