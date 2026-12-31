#version 330

// ceto shadow-map pass — vertex stage. Renders casters from the sun's ortho camera.
// `mvp` is set by raylib from the light view/projection we install before the pass.

in vec3 vertexPosition;
uniform mat4 mvp;

void main()
{
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
