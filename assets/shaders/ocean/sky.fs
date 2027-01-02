// Background: drawn as one full-screen quad before anything else.
out vec4 finalColor;
void main() {
    vec2 uv = gl_FragCoord.xy * clip.zw;
    vec3 d = normalize(worldAt(uv, 1.0) - camPos);
    vec3 c = skyColor(d, true) + sunDisc(d);
    finalColor = vec4(c, 1.0);
}
