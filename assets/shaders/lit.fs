#version 330

// ceto lit shader — fragment stage: directional sun with shadow map + hemisphere ambient
// + distance fog. Albedo = texture * colDiffuse * vertexColor.

in vec3 fragPosition;
in vec2 fragTexCoord;
in vec3 fragNormal;
in vec4 fragColor;

uniform sampler2D texture0;
uniform vec4 colDiffuse;

uniform vec3 camPos;
uniform vec3 sunDir;       // towards the sun
uniform vec3 sunColor;
uniform vec3 ambSky;
uniform vec3 ambGround;
uniform vec3 fogColor;
uniform float fogDensity;
uniform float studio;         // 1 = item picture: no shadow map, no fog
uniform float wetLine;        // everything below this height is wet: darker
uniform float emissive;       // interaction highlight glow (0 = off)

uniform mat4 lightVP;          // sun view-projection (same matrix used for the shadow pass)
uniform sampler2D shadowMap;   // depth packed into RGB
uniform vec2 shadowTexel;      // 1/shadowMapSize

out vec4 finalColor;

float shadow_depth(vec2 uv)
{
    vec4 t = texture(shadowMap, uv);
    uint enc = uint(t.r * 255.0 + 0.5)
             | (uint(t.g * 255.0 + 0.5) << 8)
             | (uint(t.b * 255.0 + 0.5) << 16);
    return float(enc) / 16777215.0;
}

float sun_shadow(vec3 worldPos, float ndl)
{
    vec4 lp = lightVP * vec4(worldPos, 1.0);
    vec3 sc = (lp.xyz / lp.w) * 0.5 + 0.5;
    if (sc.z > 1.0 || sc.x < 0.0 || sc.x > 1.0 || sc.y < 0.0 || sc.y > 1.0)
        return 1.0; // outside the shadow frustum -> fully lit

    float bias = 0.00010 + 0.0007 * (1.0 - clamp(ndl, 0.0, 1.0));

    // Per-pixel rotation of the PCF kernel (interleaved gradient noise) to break up the
    // texel grid and hide the stepped shadow edge.
    float n = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    float ang = n * 6.2831853;
    float ca = cos(ang), sa = sin(ang);
    mat2 rot = mat2(ca, -sa, sa, ca);

    // 5x5 cone-weighted PCF
    float sum = 0.0;
    float wsum = 0.0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            vec2 o = rot * vec2(float(x), float(y)) * shadowTexel;
            float r2 = float(x * x + y * y);
            float w = max(0.0, 1.0 - r2 / 8.0); // cone falloff, corners ~0
            float dmap = shadow_depth(sc.xy + o);
            sum += ((sc.z - bias > dmap) ? 0.0 : 1.0) * w;
            wsum += w;
        }
    }
    return sum / wsum;
}

void main()
{
    vec4 texel = texture(texture0, fragTexCoord) * colDiffuse * fragColor;
    if (texel.a < 0.4) discard;        // alpha cutout (palm fronds, thatch, burlap)
    vec3 albedo = texel.rgb;

    if (studio < 0.5) albedo *= mix(0.66, 1.0, smoothstep(wetLine - 0.10, wetLine + 0.30, fragPosition.y));

    vec3 N = normalize(fragNormal);
    float ndl = max(dot(N, sunDir), 0.0);
    float sh = studio > 0.5 ? 1.0 : sun_shadow(fragPosition, ndl);

    // hemisphere ambient: sky above, warm bounce below
    vec3 ambient = mix(ambGround, ambSky, N.y * 0.5 + 0.5);
    if (studio > 0.5) ambient = vec3(0.78);
    vec3 lit = albedo * (ambient + sunColor * ndl * sh);
    lit += albedo * emissive * vec3(1.0, 0.85, 0.5); // highlight glow

    // exponential-squared distance fog towards the horizon colour
    float dist = length(fragPosition - camPos);
    float f = dist * fogDensity;
    float fog = clamp(1.0 - exp(-f * f), 0.0, 1.0);
    vec3 color = mix(lit, fogColor, studio > 0.5 ? 0.0 : fog);

    finalColor = vec4(color, texel.a);
}
