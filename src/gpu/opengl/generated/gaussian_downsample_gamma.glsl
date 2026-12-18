#version 430

layout(binding = 0, std140) uniform GaussianAreaUniforms
{
    vec2 area_source_size;
    vec2 area_output_size;
    float area_input_gamma;
    float area_padding0;
    float area_padding1;
    float area_padding2;
} _39;

layout(binding = 0) uniform sampler2D SPIRV_Cross_Combinedsource_texturesource_sampler;

layout(location = 0) in vec2 input_uv;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec2 _196 = _39.area_source_size / _39.area_output_size;
    vec2 _204 = floor(input_uv * _39.area_output_size) * _196;
    vec2 _207 = _204 + _196;
    ivec2 _210 = ivec2(floor(_204));
    vec4 _290 = vec4(0.0);
    _290 = vec4(0.0);
    vec4 _293 = vec4(0.0);
    for (int _289 = 0; _289 < 4; _290 = _293, _289++)
    {
        _293 = _290;
        vec4 _296 = vec4(0.0);
        for (int _291 = 0; _291 < 4; _293 = _296, _291++)
        {
            vec2 _226 = vec2(_210 + ivec2(_291, _289));
            vec2 _236 = max(min(_226 + vec2(1.0), _207) - max(_226, _204), vec2(0.0));
            float _241 = _236.x * _236.y;
            if (_241 > 0.0)
            {
                _296 = _293 + (textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, (_226 + vec2(0.5)) / _39.area_source_size, 0.0) * _241);
            }
            else
            {
                _296 = _293;
            }
        }
    }
    _entryPointOutput = _290 / vec4(_196.x * _196.y);
}

