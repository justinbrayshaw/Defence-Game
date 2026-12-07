shader_type canvas_item;

uniform vec4 tint_color : source_color = vec4(0.02, 0.03, 0.02, 1.0);
uniform float vignette_strength = 0.22;

void fragment() {
	vec2 d = (UV - vec2(0.5)) * 2.0;
	float r2 = dot(d, d);
	float vig = smoothstep(0.58, 1.92, r2) * vignette_strength;
	COLOR = vec4(tint_color.rgb, vig);
}
