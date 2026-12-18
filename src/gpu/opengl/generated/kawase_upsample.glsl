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
    vec2 _255 = _39.kawase_texel_size * 0.5;
    vec2 _264 = mix(_39.kawase_valid_uv.xy - _255, _39.kawase_valid_uv.zw + _255, input_uv);
    vec2 _270 = _39.kawase_texel_size * (0.64999997615814208984375 * _39.kawase_offset_scale);
    float _273 = _270.x;
    float _296 = _270.y;
    float _322 = -_273;
    float _325 = -_296;
    _entryPointOutput = (((((((textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(_273 * (-2.0), 0.0), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(_273 * 2.0, 0.0), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(0.0, _296 * (-2.0)), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(0.0, _296 * 2.0), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0)) + (textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(_322, _325), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0) * 2.0)) + (textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(_273, _325), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0) * 2.0)) + (textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + vec2(_322, _296), _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0) * 2.0)) + (textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(_264 + _270, _39.kawase_valid_uv.xy, _39.kawase_valid_uv.zw), 0.0) * 2.0)) * vec4(0.083333335816860198974609375);
}

