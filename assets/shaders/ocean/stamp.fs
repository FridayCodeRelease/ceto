// Something touching the water: an oval, pushed down or up, leaving foam.
in vec2 fragTexCoord;
uniform vec2 strength; // height (m), foam
out vec4 finalColor;
void main() {
    vec2 d = fragTexCoord * 2.0 - 1.0;
    float r = length(d);
    if (r > 1.0) discard;
    float s = 1.0 - r * r;
    finalColor = vec4(strength.x * s * s, 0.0, strength.y * s, 1.0);
}
