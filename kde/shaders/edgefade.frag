#version 440
// A scrolling view's top and bottom edges fading out, per pixel: eased (smoothstep) over [edge] pixels at each end.
// The top fade is measured from [above] pixels above the view (its pane's top edge), so a view under a header fades as
// one that fills the pane would.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float h;
    float edge;
    float above;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    float y = qt_TexCoord0.y * h;
    float a = clamp(min(y + above, h - y) / max(edge, 1.0), 0.0, 1.0);
    fragColor = texture(source, qt_TexCoord0) * (a * a * (3.0 - 2.0 * a) * qt_Opacity);
}
