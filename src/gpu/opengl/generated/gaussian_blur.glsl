#version 430

layout(binding = 0, std140) uniform GaussianUniforms
{
    vec2 gaussian_texel_size;
    vec2 gaussian_direction;
    vec4 gaussian_valid_uv;
    vec4 gaussian_packed[97];
} _34;

layout(binding = 0) uniform sampler2D SPIRV_Cross_Combinedsource_texturesource_sampler;

layout(location = 0) in vec2 input_uv;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec2 _204 = _34.gaussian_direction * _34.gaussian_texel_size;
    uint _206 = min(floatBitsToUint(_34.gaussian_packed[96].y), 384u);
    vec4 _303 = vec4(0.0);
    _303 = textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv, _34.gaussian_valid_uv.xy, _34.gaussian_valid_uv.zw), 0.0) * _34.gaussian_packed[0u].x;
    for (uint _302 = 1u; _302 <= _206; )
    {
        vec2 _223 = _204 * float(_302);
        _303 += ((textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv + _223, _34.gaussian_valid_uv.xy, _34.gaussian_valid_uv.zw), 0.0) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv - _223, _34.gaussian_valid_uv.xy, _34.gaussian_valid_uv.zw), 0.0)) * _34.gaussian_packed[_302 >> uint(2)][_302 & 3u]);
        _302++;
        continue;
    }
    _entryPointOutput = _303;
}

