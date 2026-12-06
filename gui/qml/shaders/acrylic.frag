#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    float cornerRadius;
    vec4 tint;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    // Sample in logical pixels so scrolling and scale changes preserve the blur radius.
    vec2 uv = qt_TexCoord0;
    vec2 stepSize = 9.0 / dimensions;
    vec3 blur = texture(source, uv).rgb * 0.25;
    blur += (texture(source, uv + vec2(stepSize.x, 0.0)).rgb
           + texture(source, uv - vec2(stepSize.x, 0.0)).rgb
           + texture(source, uv + vec2(0.0, stepSize.y)).rgb
           + texture(source, uv - vec2(0.0, stepSize.y)).rgb) * 0.125;
    blur += (texture(source, uv + stepSize).rgb + texture(source, uv - stepSize).rgb
           + texture(source, uv + vec2(stepSize.x, -stepSize.y)).rgb
           + texture(source, uv + vec2(-stepSize.x, stepSize.y)).rgb) * 0.0625;
    float luminance = dot(blur, vec3(0.2126, 0.7152, 0.0722));
    vec2 pixel = uv * dimensions;
    float grain = fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715)))) - 0.5;
    // Qt passes color uniforms with premultiplied alpha.
    vec3 color = mix(blur, vec3(luminance), 0.18) * (1.0 - tint.a) + tint.rgb + grain / 255.0;
    vec2 corner = abs(pixel - 0.5 * dimensions) - 0.5 * dimensions + cornerRadius;
    float distanceToEdge = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - cornerRadius;
    float coverage = 1.0 - smoothstep(-0.5 * fwidth(distanceToEdge), 0.5 * fwidth(distanceToEdge), distanceToEdge);
    fragColor = vec4(color, 1.0) * (coverage * qt_Opacity);
}
