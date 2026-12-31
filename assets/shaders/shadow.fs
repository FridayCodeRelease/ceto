#version 330

// ceto shadow-map pass — fragment stage. Packs window-space depth (0..1) into 24 bits
// across RGB so it survives an 8-bit render target (the standard colour RT).

out vec4 finalColor;

void main()
{
    float d = clamp(gl_FragCoord.z, 0.0, 1.0);
    uint enc = uint(d * 16777215.0);
    finalColor = vec4(
        float(enc & 0xFFu) / 255.0,
        float((enc >> 8) & 0xFFu) / 255.0,
        float((enc >> 16) & 0xFFu) / 255.0,
        1.0
    );
}
