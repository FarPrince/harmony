#version 440
// A scrolling view's top and bottom edges fading out, per pixel, eased (smoothstep). Measured in its pane, which the
// view may start [above] pixels below the top of: nothing shows above [band], the top fade runs from [band] to [edge],
// and the bottom one over the last [edge] pixels. Panes that share [band] and [edge] fade between the same lines.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float h;
    float edge;
    float band;
    float above;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    float y = qt_TexCoord0.y * h + above; // in the pane
    float a = clamp(min((y - band) / max(edge - band, 1.0), (h + above - y) / max(edge, 1.0)), 0.0, 1.0);
    fragColor = texture(source, qt_TexCoord0) * (a * a * (3.0 - 2.0 * a) * qt_Opacity);
}
