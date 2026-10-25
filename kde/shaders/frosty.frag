#version 440
// The frosty Now playing background in one pass: two copies of the blurred cover, each moved, turned and grown about
// the centre (the first opaque, the second at 55 %), under a dark veil that deepens toward the bottom. The motion is
// worked out once per step on the CPU: per pixel there are two small matrix products and two texture reads.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 m1;      // the first copy: inverse turn-and-grow (2×2, column-major), in item pixels
    vec4 m2;      // the second copy
    vec4 off;     // where each copy's centre has moved to (xy, zw), in item pixels
    vec2 size;
    vec2 crop;    // the part of the image that fills the item (PreserveAspectCrop)
    float grey;
};
layout(binding = 1) uniform sampler2D source;

vec2 place(vec2 p, vec4 m, vec2 d) {
    vec2 q = p - size * 0.5 - d;
    q = vec2(m.x * q.x + m.z * q.y, m.y * q.x + m.w * q.y);
    return 0.5 + q / size * crop;
}

void main() {
    vec2 p = qt_TexCoord0 * size;
    vec3 a = texture(source, place(p, m1, off.xy)).rgb;
    vec3 b = texture(source, place(p, m2, off.zw)).rgb;
    vec3 col = mix(a, b, 0.55) * (1.0 - mix(0.28, 0.58, qt_TexCoord0.y));
    col = mix(col, vec3(dot(col, vec3(0.333))), grey);
    fragColor = vec4(col, 1.0) * qt_Opacity;
}
