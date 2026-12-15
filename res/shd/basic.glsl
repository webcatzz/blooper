@vs vs
in vec2 vert_pos;
in vec2 vert_uv;
out vec2 frag_uv;

layout(binding = 0) uniform vert_uniform {
	vec2 scale_mult;
};

void main() {
	vec2 pos = vert_pos * scale_mult * 2 - 1;
    gl_Position = vec4(pos.x, -pos.y, 0.0, 1.0);
	frag_uv = vert_uv;
}
@end

@fs fs
in vec2 frag_uv;
out vec4 frag_color;

struct Color {
	vec4 value;
};

layout(binding = 0) uniform texture2D tex;
layout(binding = 0) uniform sampler smp;
layout(binding = 1) readonly buffer color_buffer {
	Color colors[];
};
layout(binding = 2) uniform palette_uniform {
	ivec4 palette[17];
};

void main() {
	float value = texture(sampler2D(tex, smp), frag_uv / textureSize(sampler2D(tex, smp), 0)).r;
	uint index = uint(value * 256);
    frag_color = colors[palette[index][0]].value;
}
@end

@program basic vs fs