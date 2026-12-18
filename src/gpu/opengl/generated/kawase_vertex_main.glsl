#version 430

layout(location = 0) out vec2 _entryPointOutput_uv;

void main()
{
    float _108 = (uint(gl_VertexID) == 1u) ? 3.0 : (-1.0);
    float _111 = (uint(gl_VertexID) == 2u) ? 3.0 : (-1.0);
    vec4 _116 = vec4(_108, _111, 0.0, 1.0);
    _116.y = -_111;
    gl_Position = _116;
    _entryPointOutput_uv = vec2((_108 + 1.0) * 0.5, (1.0 - _111) * 0.5);
    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;
}

