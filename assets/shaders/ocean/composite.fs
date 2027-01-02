// Copies the solid world, with its depth, into the picture the water is drawn on, and lights
// what is under the sea when the camera is down there with it.
uniform sampler2D sceneColor;
uniform sampler2D sceneDepth;
uniform float cameraUnder; // 1 = at least partly under
out vec4 finalColor;
void main() {
    ivec2 at = ivec2(gl_FragCoord.xy);
    vec3 c = texelFetch(sceneColor, at, 0).rgb;
    float z = texelFetch(sceneDepth, at, 0).r;
    if (cameraUnder > 0.0 && z < 1.0) {
        vec3 p = worldAt(gl_FragCoord.xy * clip.zw, z);
        c = litThroughWater(c, p, seaOffset(p.xz, vec3(0.0)).y);
    }
    finalColor = vec4(c, 1.0);
    gl_FragDepth = z;
}
