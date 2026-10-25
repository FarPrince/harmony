#version 440
// An image cropped to fill its item (as fillMode PreserveAspectCrop) with rounded corners, antialiased.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    float radius;
    float srcAspect;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    vec2 uv = qt_TexCoord0;
    float itemAspect = size.x / max(size.y, 1.0);
    if (srcAspect > itemAspect) {
        float f = itemAspect / srcAspect;
        uv.x = 0.5 + (uv.x - 0.5) * f;
    } else if (srcAspect > 0.0) {
        float f = srcAspect / itemAspect;
        uv.y = 0.5 + (uv.y - 0.5) * f;
    }
    vec2 p = qt_TexCoord0 * size;
    vec2 q = abs(p - size * 0.5) - (size * 0.5 - vec2(radius));
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    float a = clamp(0.5 - d, 0.0, 1.0);
    fragColor = texture(source, uv) * (a * qt_Opacity);
}
