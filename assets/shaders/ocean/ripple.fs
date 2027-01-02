// One step of the local water sheet around the camera: a plain wave equation plus foam that
// spreads and fades. red = height, green = last height, blue = foam.
uniform sampler2D last;
uniform ivec2 shift;  // the window follows the camera in whole texels
uniform vec2 rate;    // foam kept per step, ripple kept per step
out vec4 finalColor;
vec4 at(ivec2 p) {
    ivec2 n = textureSize(last, 0);
    if (p.x < 0 || p.y < 0 || p.x >= n.x || p.y >= n.y) return vec4(0.0);
    return texelFetch(last, p, 0);
}
void main() {
    ivec2 p = ivec2(gl_FragCoord.xy) + shift;
    vec4 c = at(p), sum = at(p + ivec2(1, 0)) + at(p - ivec2(1, 0)) + at(p + ivec2(0, 1)) + at(p - ivec2(0, 1));
    float h = (c.r + (c.r - c.g) * 0.992 + 0.045 * (sum.r - 4.0 * c.r)) * rate.y;
    float foam = mix(c.b, sum.b * 0.25, 0.10) * rate.x;
    finalColor = vec4(clamp(h, -0.6, 0.6), c.r, clamp(foam - 0.0004, 0.0, 1.0), 1.0);
}
