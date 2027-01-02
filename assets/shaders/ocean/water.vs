// One patch of sea, drawn many times at many sizes. Far edges of a patch melt into the next
// coarser grid (CDLOD), so there are no cracks and nothing pops.
in vec3 vertexPosition;
uniform vec3 patchAt; // corner x, corner z, size
uniform mat4 mvp;
uniform float lodRange, cells;
out vec3 wpos;
out vec2 rest;

void main() {
    float size = patchAt.z;
    vec2 corner = patchAt.xy;
    vec2 g = floor(vertexPosition.xz * cells + 0.5);
    float cell = size / cells;
    vec2 p = corner + g * cell;
    float d = length(vec3(p.x - camPos.x, camPos.y, p.y - camPos.z));
    float morph = clamp((d / (size * lodRange) - 0.82) / 0.17, 0.0, 1.0);
    p -= fract(g * 0.5) * 2.0 * cell * morph;
    float w = cell * (1.0 + morph);
    vec3 lod = max(log2(w * 128.0 / PATCH), 0.0);
    vec3 o = seaOffset(p, lod);
    rest = p;
    wpos = vec3(p.x + o.x, o.y, p.y + o.z);
    vec2 r = (wpos.xz - ripple.xy) * ripple.z;
    if (d < 60.0 && r.x > 0.0 && r.y > 0.0 && r.x < 1.0 && r.y < 1.0) wpos.y += clamp(textureLod(rippleMap, r, 0.0).x, -0.14, 0.14) * smoothstep(0.8, 3.0, d); // not on the lens
    gl_Position = mvp * vec4(wpos, 1.0);
}
