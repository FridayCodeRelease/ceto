#version 330

// ceto lit shader — vertex stage.
// Attribute/uniform names follow raylib's defaults so LoadShader auto-binds them.
// (raylib 6 skins animated meshes on the CPU, so no bone matrices are needed here.)

in vec3 vertexPosition;
in vec2 vertexTexCoord;
in vec3 vertexNormal;
in vec4 vertexColor;

uniform mat4 mvp;
uniform mat4 matModel;
uniform mat4 matNormal;   // transpose(inverse(model)) — set by raylib

out vec3 fragPosition;
out vec2 fragTexCoord;
out vec3 fragNormal;
out vec4 fragColor;

void main()
{
    fragPosition = (matModel * vec4(vertexPosition, 1.0)).xyz;
    fragNormal   = mat3(matNormal) * vertexNormal;
    fragTexCoord = vertexTexCoord;
    fragColor    = vertexColor;
    gl_Position  = mvp * vec4(vertexPosition, 1.0);
}
