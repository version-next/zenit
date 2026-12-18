#version 430

layout(binding = 0, std140) uniform KawaseUniforms
{
    vec2 kawase_texel_size;
    float kawase_offset_scale;
    float kawase_padding;
    vec4 kawase_valid_uv;
} _39;

layout(binding = 0) uniform sampler2D SPIRV_Cross_Combinedsource_texturesource_sampler;

layout(location = 0) in vec2 input_uv;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec2 _203 = _39.kawase_texel_size * 0.5;
    vec2 _212 = mix(_39.kawase_valid_uv.xy - _203, _39.kawase_valid_uv.zw + _203, input_uv);
    vec2 _218 = _39.kawase_texel_size * (0.75 * _39.kawase_offset_scale);
    float _227 = _218.x;
    float _228 = -_227;
    float _230 = _218.y;
    float _231 = -_230;
    _entryPointOutput = (((((textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_212, _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0) * 4.0) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_212 + vec2(_228, _231), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_212 + vec2(_227, _231), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_212 + vec2(_228, _230), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_212 + _218, _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) * vec4(0.125);
}

