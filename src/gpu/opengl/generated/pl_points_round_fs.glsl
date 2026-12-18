#version 430

struct PlDraw
{
    vec4 color;
    vec4 highlight;
    vec2 value_range;
    vec2 z_range;
    float size_px;
    uint shape;
    uint color_mode;
    uint stride;
    float alpha;
    float glow;
    uvec2 pad;
};

layout(binding = 1, std140) uniform PlDrawBlock
{
    PlDraw D;
} _56;

layout(location = 0) flat in vec4 input_color;
layout(location = 1) in vec2 input_uv;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    float _188 = 0.0;
    do
    {
        vec2 _153 = (input_uv * 2.0) - vec2(1.0);
        float _157 = 1.0 - dot(_153, _153);
        if (_157 < 0.0)
        {
            _188 = 0.0;
            break;
        }
        _188 = (_56.D.glow > 0.0) ? (_157 * _157) : 1.0;
        break;
    } while(false);
    if (_188 <= 0.0)
    {
        discard;
    }
    _entryPointOutput = input_color * _188;
}

