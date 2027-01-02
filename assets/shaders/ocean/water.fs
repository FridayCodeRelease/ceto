in vec3 wpos;
in vec2 rest;
uniform sampler2D sceneColor;  // everything solid, already drawn
uniform sampler2D sceneDepth;
uniform vec3 slopeVar;         // mean square slope of each cascade
uniform vec3 fogParams;        // density
uniform float crest;           // height of a tall wave
uniform float cameraUnder;
out vec4 finalColor;

float sat(float x) { return clamp(x, 0.0, 1.0); }

void main() {
    vec3 toCam = camPos - wpos;
    float dist = length(toCam);
    vec3 V = toCam / dist;
    vec2 uv = gl_FragCoord.xy * clip.zw;

    // ---- shape of the surface here ----
    vec2 shore = shoreAt(rest);
    vec3 damp = shoreDamp(shore.x);
    vec4 g = texture(grad0, rest / PATCH.x + HALF_TEXEL) * damp.x + texture(grad1, rest / PATCH.y + HALF_TEXEL) * damp.y;
    float f0 = texture(disp0, rest / PATCH.x + HALF_TEXEL).a * damp.x;
    float f1 = texture(disp1, rest / PATCH.y + HALF_TEXEL).a * damp.y;
    vec2 fine = vec2(0.0);
    if (dist < 220.0) {
        float k = 1.0 - smoothstep(120.0, 220.0, dist);
        vec4 g2 = texture(grad2, rest / PATCH.z + HALF_TEXEL) * damp.z * k;
        g += g2;
        // finest ripples: the chop again, smaller and turned
        fine = texture(grad2, mat2(0.6, 0.8, -0.8, 0.6) * rest / 4.3).xy * 0.45 * (1.0 - smoothstep(15.0, 60.0, dist)) * (0.35 + 0.65 * damp.z);
        // and, close by, the skin of the water: keeps the sun's reflection in small pieces
        if (dist < 30.0) fine += texture(grad2, mat2(0.28, -0.96, 0.96, 0.28) * rest / 1.31 + clock * 0.01).xy * 0.42 * (1.0 - smoothstep(6.0, 30.0, dist));
    }
    // ripples and foam left by things in the water
    vec2 rip = (wpos.xz - ripple.xy) * ripple.z;
    float wake = 0.0;
    vec2 ripSlope = vec2(0.0);
    vec2 edge = smoothstep(vec2(0.5), vec2(0.42), abs(rip - 0.5));
    if (edge.x * edge.y > 0.0) {
        float t = ripple.w;
        float e = edge.x * edge.y;
        ripSlope = vec2(texture(rippleMap, rip - vec2(t, 0)).x - texture(rippleMap, rip + vec2(t, 0)).x,
                        texture(rippleMap, rip - vec2(0, t)).x - texture(rippleMap, rip + vec2(0, t)).x) * (0.5 * ripple.z / t) * -e;
        wake = texture(rippleMap, rip).z * e;
    }
    // pinched water is steeper than the height map says
    vec2 slope = g.xy / max(1.0 + g.zw, 0.25) + fine + ripSlope;
    vec3 N = normalize(vec3(-slope.x, 1.0, -slope.y));
    float squeeze = -(g.z + g.w);
    float phase = rollerPhase(rest, shore.y);
    float inshore = smoothstep(-4.0, 1.0, shore.y) * (1.0 - smoothstep(9.0, 26.0, shore.y));

    // ---- seen from below ----
    if (cameraUnder > 0.5 && !gl_FrontFacing || camPos.y < wpos.y && dot(V, N) < 0.0) {
        N = -N;
        vec3 R = refract(-V, N, 1.333);
        float cosI = max(dot(V, N), 0.0);
        vec3 inside = waterTint(reflect(-V, N)) * 0.85;
        vec3 c = inside;
        if (dot(R, R) > 0.1) {
            // Snell's window: the whole sky squeezed into a bright disc overhead
            float through = 1.0 - pow(1.0 - sat((cosI - 0.66) / 0.34), 6.0);
            vec3 above = skyColor(vec3(R.x, abs(R.y), R.z), false) + sunDisc(normalize(R)) * 2.0;
            above += vec3(1.0, 0.93, 0.75) * pow(max(dot(R, sunDir), 0.0), 90.0) * 1.2;
            vec2 off = uv + N.xz * 0.09;
            float z = texture(sceneDepth, clamp(off, 0.001, 0.999)).r;
            if (z < 1.0 && worldAt(off, z).y > wpos.y) above = texture(sceneColor, off).rgb;
            c = mix(inside, above, through);
        }
        float shade = sat(f0 + f1 * 0.7 + wake + inshore * exp(-phase * 4.0));
        float lace = texture(foamMap, rest / 7.0).r;
        c = mix(c, c * 0.55 + vec3(0.16, 0.24, 0.24), smoothstep(1.0 - shade, 1.3 - shade, lace) * sat(shade * 4.0) * 0.8);
        finalColor = vec4(c, 1.0);
        return;
    }

    float NV = max(dot(N, V), 0.02);

    // ---- what is under it: bent, tinted by how much water is in the way ----
    float behind = texture(sceneDepth, uv).r;
    float here = linearDepth(gl_FragCoord.z);
    float straight = max(linearDepth(behind) - here, 0.0);
    vec2 bent = clamp(uv - (g.xy + (fine + ripSlope) * 0.35) * 0.11 * sat(straight * 0.6) / (1.0 + dist * 0.10), 0.001, 0.999);
    float z = texture(sceneDepth, bent).r;
    if (linearDepth(z) < here) { bent = uv; z = behind; } // that would pull in something in front of the water
    vec3 body;
    float sunUp = sat(sunDir.y * 1.4);
    // Two colours and a mask, as in Sea of Thieves. Deep water is dark; thin water at the tops of
    // waves glows with the light that has come through it, most of all when the sun is behind.
    float peak = sat(wpos.y / max(crest, 0.25) * 0.55 + 0.12) * sat(0.35 + squeeze * 1.6);
    float backlit = pow(max(dot(-V, normalize(vec3(sunDir.x, 0.12, sunDir.z))), 0.0), 3.0);
    float facing = sat(0.5 - 0.5 * dot(N, normalize(vec3(sunDir.x, 0.0, sunDir.z))));
    float glow = peak * (0.30 + 2.3 * backlit * facing) + 0.13 * NV * NV;
    vec3 deep = vec3(0.008, 0.088, 0.145), sub = vec3(0.045, 0.49, 0.44);
    body = mix(deep, sub, sat(glow) * 0.85) + sub * max(glow - 1.0, 0.0) * 0.25;
    body *= mix(1.0, 0.72, smoothstep(0.55, 1.0, seaLevel));

    vec3 color = body;
    float thick = 1e4;
    if (z < 1.0) {
        vec3 bed = worldAt(bent, z);
        thick = length(bed - wpos);
        vec3 pass = exp(-ABSORB * thick);
        if (pass.b > 0.01) {
            vec3 seen = litThroughWater(texture(sceneColor, bent).rgb, bed, wpos.y);
            // light scattered back by a little clear water is the turquoise of a lagoon
            vec3 lagoon = mix(body, vec3(0.10, 0.60, 0.58), exp(-max(wpos.y - bed.y, 0.0) * 0.17) * 0.72);
            color = seen * pass + lagoon * (1.0 - pass);
        }
    }

    // ---- reflection ----
    // waves too small or far to see individually still scatter the light: roughness
    float unseen = slopeVar.z * smoothstep(12.0, 120.0, dist) + slopeVar.y * smoothstep(120.0, 900.0, dist) + slopeVar.x * smoothstep(900.0, 4000.0, dist);
    float sigma = sqrt(unseen);
    float F = 0.02 + 0.98 * pow(1.0 - NV, 5.0 * exp(-2.69 * sigma)) / (1.0 + 22.7 * pow(sigma, 1.5));
    vec3 R = reflect(-V, N);
    R.y = abs(R.y) + sigma * 0.35;
    R = normalize(R);
    color = mix(color, skyColor(R, false), F);

    // the sun: a big soft disc rather than a point, so it breaks into fat glints
    vec3 C = dot(sunDir, R) * R - sunDir;
    vec3 L = normalize(sunDir + C * sat(0.020 / max(length(C), 1e-4)));
    vec3 H = normalize(V + L);
    float a2 = 0.0028 + 1.6 * unseen + fwidth(slope.x) * fwidth(slope.x) + fwidth(slope.y) * fwidth(slope.y);
    float nh = sat(dot(N, H));
    float D = a2 / max((nh * nh * (a2 - 1.0) + 1.0) * (nh * nh * (a2 - 1.0) + 1.0), 1e-5) / PI;
    float Fs = 0.02 + 0.98 * pow(1.0 - sat(dot(V, H)), 5.0);
    float glint = min(D * Fs * 0.25 / max(NV, 0.15), 0.95) * (1.0 - 0.85 * smoothstep(0.55, 1.0, seaLevel));
    color += vec3(1.0, 0.90, 0.68) * glint;

    // ---- foam ----
    float fresh = sat((0.40 + 0.20 * seaLevel - (1.0 + g.z) * (1.0 + g.w)) * 2.5);
    // each roller breaks in places and not in others
    float gap = texture(foamMap, rest / 130.0 + clock * 0.0009).b;
    float surf = inshore * (0.35 + 0.85 * smoothstep(0.15, 0.7, gap)) * (exp(-phase * 4.2) * 0.95 + smoothstep(0.94, 1.0, phase) * 0.7) * smoothstep(-0.05, 0.4, shore.x + 0.3);
    surf += (1.0 - smoothstep(0.0, 5.0, shore.y)) * (0.22 + 0.30 * gap);
    // anything that breaks the surface wears a collar of it
    float collar = behind < 1.0 ? 1.0 - smoothstep(0.0, mix(0.07, 0.55, smoothstep(1.0, 7.0, shore.y)), straight) : 0.0;
    float amount = sat(f0 * 0.95 + f1 * 0.75 + fresh * 0.6 + surf + wake);
    float lace = texture(foamMap, rest / 8.5).r;
    float bubbles = texture(foamMap, rest / 2.3).g;
    float pattern = mix(lace, bubbles, 0.38);
    pattern = mix(pattern, 0.5, smoothstep(150.0, 900.0, dist)); // far off it is only a shade
    amount = min(amount, 0.86); // always a few holes
    float grain = 0.5;
    if (dist < 45.0) { // up close it is made of bubbles
        float k = 1.0 - smoothstep(10.0, 45.0, dist);
        grain = mix(0.5, texture(foamMap, rest / 0.83).g, k);
        pattern = mix(pattern, grain, 0.30 * k);
    }
    float cover = smoothstep(1.0 - amount, 1.34 - amount, pattern) * sat(amount * 5.0);
    float line = collar * smoothstep(0.25, 0.75, collar + bubbles * 0.55 - 0.2);
    cover = max(cover, line * 0.9);
    // the sunken, faded part: a pale milkiness around the white
    color = mix(color, color * 0.72 + vec3(0.10, 0.22, 0.21), sat(amount * 0.75) * (1.0 - F));
    vec3 white = vec3(0.60, 0.70, 0.74) + vec3(0.42, 0.36, 0.27) * sat(dot(normalize(N + vec3(0.0, 0.6, 0.0)), sunDir));
    white *= (0.84 + 0.32 * grain) * mix(1.0, 0.74, smoothstep(0.55, 1.0, seaLevel));
    color = mix(color, white, cover * 0.93);

    // ---- haze, into exactly the sky behind it ----
    float fd = dist * fogParams.x;
    vec3 flatDir = normalize(vec3(-V.x, 0.004, -V.z));
    color = mix(color, skyBase(flatDir), 1.0 - exp(-fd * fd));

    // no hard edge where the sheet of water ends on the sand
    float alpha = behind < 1.0 ? smoothstep(0.0, 0.06, straight) : 1.0;
    color = mix(texture(sceneColor, uv).rgb, color, alpha);
    finalColor = vec4(color, 1.0);
}
