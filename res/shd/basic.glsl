@block scale_block
// Should be kept in sync with the renderer implementation.
#define SCALE 3
@end

@vs vs
in vec2 vert_pos_px;
in vec2 vert_uv_px;
out vec2 frag_uv_px;

layout(binding = 0) uniform scale_uniform {
    vec2 scale;
};

void main() {
    vec2 pos = vert_pos_px * scale * 2 - 1;
    gl_Position = vec4(pos.x, -pos.y, 0.0, 1.0);
    frag_uv_px = vert_uv_px;
}
@end

@fs fs
@include_block scale_block
in vec2 frag_uv_px;
out vec4 frag_color;

layout(origin_upper_left) in vec4 gl_FragCoord;

struct Color {
    vec4 value;
};

layout(binding = 0) uniform texture2D tex;
layout(binding = 0) uniform sampler smp;

layout(binding = 1) uniform repeat_uniform {
    vec2 repeat_offset;
    vec2 repeat_size;
};

layout(binding = 1) readonly buffer color_buffer {
    Color colors[];
};

layout(binding = 2) uniform palette_uniform {
    ivec4 palette[17];
};

layout(binding = 3) uniform dither_uniform {
    int dither_bitmask;
};

void main() {
    vec2 uv_px = repeat_offset + mod(frag_uv_px - repeat_offset, repeat_size);
    vec2 uv = uv_px / textureSize(sampler2D(tex, smp), 0);

    float value = texture(sampler2D(tex, smp), uv).r;
    uint index = uint(value * 256);
    frag_color = colors[palette[index][0]].value;

    uint uv_px_bitmask = 1 << ((uint(gl_FragCoord.x / SCALE) % 2) + 2 * (uint(gl_FragCoord.y / SCALE) % 2));
    bool passes_dither = (uint(dither_bitmask) & uv_px_bitmask) != 0;
    frag_color.a *= float(passes_dither);
}
@end

@program basic vs fs
