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
    vec2 _218 = _34.gaussian_direction * _34.gaussian_texel_size;
    uint _292 = floatBitsToUint(_34.gaussian_packed[96].y);
    vec4 _347 = vec4(0.0);
    _347 = textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv, _34.gaussian_valid_uv.xy, _34.gaussian_valid_uv.zw), 0.0) * _34.gaussian_packed[0u].x;
    for (uint _346 = 1u; _346 <= min(_292, 384u); )
    {
        uint _247 = _346 + 1u;
        float _249 = (_346 < _292) ? _34.gaussian_packed[_247 >> uint(2)][_247 & 3u] : 0.0;
        float _252 = _34.gaussian_packed[_346 >> uint(2)][_346 & 3u] + _249;
        vec2 _261 = _218 * (float(_346) + (_249 / max(_252, 9.9999996826552253889678874634872e-21)));
        _347 += ((textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv + _261, _34.gaussian_valid_uv.xy, _34.gaussian_valid_uv.zw), 0.0) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv - _261, _34.gaussian_valid_uv.xy, _34.gaussian_valid_uv.zw), 0.0)) * _252);
        _346 += 2u;
        continue;
    }
    _entryPointOutput = _347;
}

