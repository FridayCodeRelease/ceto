// Last pass: smooths edges, and everything you see through water when your head is in it.
uniform sampler2D sceneColor;
uniform sampler2D sceneDepth;
uniform float cameraUnder; // 0 above, 1 under, between = the waterline may cross the screen
out vec4 finalColor;

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

// FXAA, the short version: blur along an edge, and only there
vec3 smoothed(vec2 uv) {
    vec2 t = clip.zw;
    vec3 m = texture(sceneColor, uv).rgb;
    float nw = luma(texture(sceneColor, uv + vec2(-1, -1) * t).rgb), ne = luma(texture(sceneColor, uv + vec2(1, -1) * t).rgb);
    float sw = luma(texture(sceneColor, uv + vec2(-1, 1) * t).rgb), se = luma(texture(sceneColor, uv + vec2(1, 1) * t).rgb);
    float mm = luma(m), lo = min(mm, min(min(nw, ne), min(sw, se))), hi = max(mm, max(max(nw, ne), max(sw, se)));
    if (hi - lo < max(0.04, hi * 0.11)) return m;
    vec2 d = vec2(-((nw + ne) - (sw + se)), (nw + sw) - (ne + se));
    float k = 1.0 / (min(abs(d.x), abs(d.y)) + max((nw + ne + sw + se) * 0.03125, 0.0078125));
    d = clamp(d * k, -8.0, 8.0) * t;
    vec3 a = 0.5 * (texture(sceneColor, uv - d / 6.0).rgb + texture(sceneColor, uv + d / 6.0).rgb);
    vec3 b = a * 0.5 + 0.25 * (texture(sceneColor, uv - d * 0.5).rgb + texture(sceneColor, uv + d * 0.5).rgb);
    float lb = luma(b);
    return (lb < lo || lb > hi) ? a : b;
}

void main() {
    vec2 uv = gl_FragCoord.xy * clip.zw;
    vec3 ray = normalize(worldAt(uv, 1.0) - camPos);
    float under = cameraUnder, seam = 0.0;
    if (cameraUnder > 0.0 && cameraUnder < 1.0) {
        // where does the sea cut the lens?
        vec3 lens = camPos + ray * 0.14;
        float gap = seaHeight(lens.xz) - lens.y;
        under = smoothstep(-0.0015, 0.0015, gap);
        seam = 1.0 - smoothstep(0.0, 0.009, abs(gap));
    }
    if (under <= 0.0) {
        finalColor = vec4(smoothed(uv) * (1.0 - 0.45 * seam), 1.0);
        return;
    }
    vec2 wob = vec2(sin(uv.y * 21.0 + clock * 1.7), cos(uv.x * 17.0 + clock * 1.4)) * 0.0011;
    vec2 at = clamp(uv + wob * under, 0.001, 0.999);
    vec3 c = smoothed(at);
    float z = texture(sceneDepth, at).r;
    float dist = z < 1.0 ? length(worldAt(at, z) - camPos) : 1e4;
    float down = max(-camPos.y, 0.0);
    vec3 dim = exp(-ABSORB * down * 0.45);
    vec3 pass = exp(-(ABSORB * 0.50 + 0.010) * dist);
    vec3 tint = waterTint(ray) * exp(-ABSORB * vec3(0.25, 0.8, 0.5) * down * 0.45);
    vec3 wet = c * pass + tint * (1.0 - pass);

    // shafts of light: the same focused sunlight, seen from the side
    float reach = min(dist, 26.0), shaft = 0.0;
    float j = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    for (int i = 0; i < 8; i++) {
        float t = (float(i) + j) / 8.0;
        vec3 p = camPos + ray * reach * t;
        vec2 q = p.xz - sunDir.xz / sunDir.y * p.y;
        float n = textureLod(grad1, q / 31.0 + HALF_TEXEL, 1.0).x + textureLod(grad1, q.yx / 17.0 + clock * 0.004, 1.0).y;
        shaft += smoothstep(0.03, 0.16, n) * exp(-t * reach * 0.07) * smoothstep(0.3, -0.5, p.y);
    }
    float toSun = 0.35 + 0.9 * pow(max(dot(ray, sunDir), 0.0), 2.0);
    wet += vec3(0.50, 0.86, 0.74) * shaft / 8.0 * toSun * (reach / 26.0) * dim * (1.0 - 0.8 * smoothstep(0.5, 1.0, seaLevel));
    finalColor = vec4(mix(c, wet, under) * (1.0 - 0.45 * seam), 1.0);
}
