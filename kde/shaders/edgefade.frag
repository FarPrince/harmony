#version 440
// A scrolling view's top and bottom edges fading out, per pixel: eased (smoothstep) over [edge] pixels at each end.
// A view [above] pixels below its pane's top (under a header) still reaches full opacity [edge] pixels below the pane's
// top, as one that fills the pane does, but its top fade starts from nothing at its own top edge, so a row cut off
// there shows no straight edge.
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
    float a = clamp(min(y / max(edge - above, 1.0), (h - y) / max(edge, 1.0)), 0.0, 1.0);
    fragColor = texture(source, qt_TexCoord0) * (a * a * (3.0 - 2.0 * a) * qt_Opacity);
}
