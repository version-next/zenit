#version 430
#extension GL_ARB_derivative_control : require
#if defined(GL_EXT_control_flow_attributes)
#extension GL_EXT_control_flow_attributes : require
#define SPIRV_CROSS_FLATTEN [[flatten]]
#define SPIRV_CROSS_BRANCH [[dont_flatten]]
#define SPIRV_CROSS_UNROLL [[unroll]]
#define SPIRV_CROSS_LOOP [[dont_unroll]]
#else
#define SPIRV_CROSS_FLATTEN
#define SPIRV_CROSS_BRANCH
#define SPIRV_CROSS_UNROLL
#define SPIRV_CROSS_LOOP
#endif

struct GradientStop
{
    vec4 color;
    float position;
    float _pad0;
    float _pad1;
    float _pad2;
};

const uint _648[256] = uint[](0u, 128u, 32u, 160u, 8u, 136u, 40u, 168u, 2u, 130u, 34u, 162u, 10u, 138u, 42u, 170u, 192u, 64u, 224u, 96u, 200u, 72u, 232u, 104u, 194u, 66u, 226u, 98u, 202u, 74u, 234u, 106u, 48u, 176u, 16u, 144u, 56u, 184u, 24u, 152u, 50u, 178u, 18u, 146u, 58u, 186u, 26u, 154u, 240u, 112u, 208u, 80u, 248u, 120u, 216u, 88u, 242u, 114u, 210u, 82u, 250u, 122u, 218u, 90u, 12u, 140u, 44u, 172u, 4u, 132u, 36u, 164u, 14u, 142u, 46u, 174u, 6u, 134u, 38u, 166u, 204u, 76u, 236u, 108u, 196u, 68u, 228u, 100u, 206u, 78u, 238u, 110u, 198u, 70u, 230u, 102u, 60u, 188u, 28u, 156u, 52u, 180u, 20u, 148u, 62u, 190u, 30u, 158u, 54u, 182u, 22u, 150u, 252u, 124u, 220u, 92u, 244u, 116u, 212u, 84u, 254u, 126u, 222u, 94u, 246u, 118u, 214u, 86u, 3u, 131u, 35u, 163u, 11u, 139u, 43u, 171u, 1u, 129u, 33u, 161u, 9u, 137u, 41u, 169u, 195u, 67u, 227u, 99u, 203u, 75u, 235u, 107u, 193u, 65u, 225u, 97u, 201u, 73u, 233u, 105u, 51u, 179u, 19u, 147u, 59u, 187u, 27u, 155u, 49u, 177u, 17u, 145u, 57u, 185u, 25u, 153u, 243u, 115u, 211u, 83u, 251u, 123u, 219u, 91u, 241u, 113u, 209u, 81u, 249u, 121u, 217u, 89u, 15u, 143u, 47u, 175u, 7u, 135u, 39u, 167u, 13u, 141u, 45u, 173u, 5u, 133u, 37u, 165u, 207u, 79u, 239u, 111u, 199u, 71u, 231u, 103u, 205u, 77u, 237u, 109u, 197u, 69u, 229u, 101u, 63u, 191u, 31u, 159u, 55u, 183u, 23u, 151u, 61u, 189u, 29u, 157u, 53u, 181u, 21u, 149u, 255u, 127u, 223u, 95u, 247u, 119u, 215u, 87u, 253u, 125u, 221u, 93u, 245u, 117u, 213u, 85u);

struct Uniforms
{
    vec2 viewport_size;
    float scale_factor;
    uint clip_shape_kind;
    vec4 clip_rect;
    vec4 clip_radii;
    uint clip_fill_rule;
    uint clip_point_count;
    uint clip_contour_count;
    uint clip_pad;
    uvec4 clip_polygon_end_points[2];
    vec4 clip_polygon_points[16];
    uint frame_seed;
    uint raster_clip_pos;
};

struct ShadowParam
{
    vec4 color;
    float blur;
    float offset_x;
    float offset_y;
    float _pad;
};

struct InstanceData
{
    vec4 rect;
    vec4 rect_clip;
    vec4 fill_color;
    vec4 border_color;
    vec4 shadow_color;
    vec4 gradient_to_color;
    vec4 corner_radii;
    float border_width;
    float shadow_blur;
    float shadow_offset_x;
    float shadow_offset_y;
    uint shape_type;
    uint packed_flags;
    float noise_scale;
    float noise_intensity;
    vec4 border_widths;
    uint gradient_stop_offset;
    uint gradient_stop_count;
    uint shadow2_index;
    uint _ext_reserved;
};

layout(binding = 0, std140) uniform Params
{
    Uniforms uniforms;
} _1788;

layout(binding = 3, std430) readonly buffer shadow_params
{
    ShadowParam _data[];
} shadow_params_1;

layout(binding = 2, std430) readonly buffer grad_stops
{
    GradientStop _data[];
} grad_stops_1;

layout(binding = 1, std430) readonly buffer instances
{
    InstanceData _data[];
} instances_1;

layout(location = 0) in vec2 input_local_pos;
layout(location = 1) in vec2 input_size;
layout(location = 2) in vec2 input_uv;
layout(location = 3) in vec2 input_screen_pos;
layout(location = 4) in vec4 input_rect_clip;
layout(location = 5) flat in uint input_instance_id;
layout(location = 6) flat in vec4 input_solid_fill;
layout(location = 7) flat in vec4 input_solid_border;
layout(location = 8) flat in vec4 input_solid_radii;
layout(location = 10) flat in vec3 input_solid_metrics;
layout(location = 11) flat in uint input_solid_shape;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    uint _6817 = 0u;
    uint _6818 = 0u;
    uint _6819 = 0u;
    uint _6820 = 0u;
    vec4 _6821 = vec4(0.0);
    float _6822 = 0.0;
    float _6823 = 0.0;
    uint _6824 = 0u;
    float _6826 = 0.0;
    float _6827 = 0.0;
    float _6828 = 0.0;
    float _6829 = 0.0;
    vec4 _6830 = vec4(0.0);
    vec4 _6831 = vec4(0.0);
    vec4 _6832 = vec4(0.0);
    vec4 _6833 = vec4(0.0);
    vec4 _6835 = vec4(0.0);
    vec4 _7243 = vec4(0.0);
    if ((input_solid_shape & 2147483648u) != 0u)
    {
        _7243 = input_solid_fill;
        _6835 = vec4(0.0);
        _6833 = vec4(0.0);
        _6832 = vec4(0.0);
        _6831 = vec4(0.0);
        _6830 = input_solid_radii;
        _6829 = 0.0;
        _6828 = input_solid_border.x;
        _6827 = input_solid_metrics.y;
        _6826 = input_solid_metrics.z;
        _6824 = input_solid_shape & 268435456u;
        _6823 = input_solid_border.y;
        _6822 = 0.0;
        _6821 = vec4(0.0);
        _6820 = 0u;
        _6819 = 0u;
        _6818 = 0u;
        _6817 = 0u;
    }
    else
    {
        vec4 _3186 = instances_1._data[input_instance_id].shadow_color;
        _3186.w = 0.0;
        _7243 = _3186;
        _6835 = instances_1._data[input_instance_id].rect;
        _6833 = instances_1._data[input_instance_id].fill_color;
        _6832 = instances_1._data[input_instance_id].border_color;
        _6831 = instances_1._data[input_instance_id].gradient_to_color;
        _6830 = instances_1._data[input_instance_id].corner_radii;
        _6829 = instances_1._data[input_instance_id].border_width;
        _6828 = instances_1._data[input_instance_id].shadow_blur;
        _6827 = instances_1._data[input_instance_id].shadow_offset_x;
        _6826 = instances_1._data[input_instance_id].shadow_offset_y;
        _6824 = instances_1._data[input_instance_id].packed_flags & 3u;
        _6823 = instances_1._data[input_instance_id].noise_scale;
        _6822 = instances_1._data[input_instance_id].noise_intensity;
        _6821 = instances_1._data[input_instance_id].border_widths;
        _6820 = instances_1._data[input_instance_id].gradient_stop_offset;
        _6819 = instances_1._data[input_instance_id].gradient_stop_count;
        _6818 = instances_1._data[input_instance_id].shadow2_index;
        _6817 = instances_1._data[input_instance_id]._ext_reserved;
    }
    vec4 _6980 = vec4(0.0);
    do
    {
        vec4 _3464 = _6830 * _1788.uniforms.scale_factor;
        float _3479 = _6829 * _1788.uniforms.scale_factor;
        float _3483 = _6828 * _1788.uniforms.scale_factor;
        vec2 _3490 = vec2(_6827, _6826) * _1788.uniforms.scale_factor;
        bool _4362 = input_local_pos.y < 0.0;
        float _4364 = _3464.x;
        float _4366 = _3464.w;
        float _4372 = _3464.y;
        float _4374 = _3464.z;
        float _4376 = (input_local_pos.x < 0.0) ? (_4362 ? _4364 : _4366) : (_4362 ? _4372 : _4374);
        vec2 _4383 = (abs(input_local_pos) - input_size) + vec2(_4376);
        float _4395 = (min(max(_4383.x, _4383.y), 0.0) + length(max(_4383, vec2(0.0)))) - _4376;
        float _4610 = dFdxFine(_4395);
        float _4612 = dFdyFine(_4395);
        float _3558 = max(length(vec2(_4610, _4612)) * 0.5, 0.5);
        float _4623 = -_3558;
        float _4625 = smoothstep(_3558, _4623, _4395);
        bvec2 _4632 = bvec2(_1788.uniforms.raster_clip_pos != 0u);
        vec2 _4633 = vec2(_4632.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4632.y ? gl_FragCoord.xy.y : input_screen_pos.y);
        float _6851 = 0.0;
        do
        {
            if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
            {
                _6851 = 1.0;
                break;
            }
            vec2 _4711 = abs(_4633 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1788.uniforms.scale_factor)) - ((input_rect_clip.zw * _1788.uniforms.scale_factor) * 0.5);
            float _4724 = min(max(_4711.x, _4711.y), 0.0) + length(max(_4711, vec2(0.0)));
            float _4697 = max((abs(dFdxFine(_4724)) + abs(dFdyFine(_4724))) * 0.5, 0.5);
            _6851 = smoothstep(_4697, -_4697, _4724);
            break;
        } while(false);
        float _6891 = 0.0;
        do
        {
            if (_1788.uniforms.clip_shape_kind == 0u)
            {
                _6891 = 1.0;
                break;
            }
            vec2 _4784 = (_1788.uniforms.clip_rect.xy + (_1788.uniforms.clip_rect.zw * 0.5)) * _1788.uniforms.scale_factor;
            vec2 _4791 = (_1788.uniforms.clip_rect.zw * _1788.uniforms.scale_factor) * 0.5;
            float _6889 = 0.0;
            if (_1788.uniforms.clip_shape_kind == 1u)
            {
                vec4 _4800 = _1788.uniforms.clip_radii * _1788.uniforms.scale_factor;
                vec2 _4803 = _4633 - _4784;
                bool _4957 = _4803.y < 0.0;
                float _4971 = (_4803.x < 0.0) ? (_4957 ? _4800.x : _4800.w) : (_4957 ? _4800.y : _4800.z);
                vec2 _4978 = (abs(_4803) - _4791) + vec2(_4971);
                _6889 = (min(max(_4978.x, _4978.y), 0.0) + length(max(_4978, vec2(0.0)))) - _4971;
            }
            else
            {
                float _6890 = 0.0;
                if (_1788.uniforms.clip_shape_kind == 2u)
                {
                    _6890 = length((_4633 - _4784) / max(_4791, vec2(0.001000000047497451305389404296875))) - 1.0;
                }
                else
                {
                    if (_1788.uniforms.clip_shape_kind == 3u)
                    {
                        uint _4824 = min(_1788.uniforms.clip_point_count, 32u);
                        uint _4827 = min(_1788.uniforms.clip_contour_count, 8u);
                        if ((_4824 < 3u) || (_4827 == 0u))
                        {
                            _6891 = 1.0;
                            break;
                        }
                        vec2 _4842 = _4633 - (_1788.uniforms.clip_rect.xy * _1788.uniforms.scale_factor);
                        bool _6872 = false;
                        do
                        {
                            if (_1788.uniforms.clip_fill_rule == 0u)
                            {
                                bool _6871 = false;
                                _6871 = false;
                                uint _5041 = 0u;
                                bool _6993 = false;
                                for (uint _6870 = 0u, _6881 = 0u; _6870 < _4827; _6881 = _5041, _6871 = _6993, _6870++)
                                {
                                    _5041 = min(_1788.uniforms.clip_polygon_end_points[_6870 / 4u][_6870 % 4u], _4824);
                                    if (_5041 <= (_6881 + 1u))
                                    {
                                        _6993 = _6871;
                                        continue;
                                    }
                                    bool _6884 = false;
                                    _6884 = _6871;
                                    bool _6998 = false;
                                    for (uint _6882 = _6881; _6882 < _5041; _6884 = _6998, _6882++)
                                    {
                                        uint _5057 = _6882 + 1u;
                                        uint _5063 = (_5057 < _5041) ? _5057 : _6881;
                                        uint _5156 = _6882 / 2u;
                                        bvec2 _5166 = bvec2((_6882 % 2u) == 0u);
                                        vec2 _5069 = vec2(_5166.x ? _1788.uniforms.clip_polygon_points[_5156].xy.x : _1788.uniforms.clip_polygon_points[_5156].zw.x, _5166.y ? _1788.uniforms.clip_polygon_points[_5156].xy.y : _1788.uniforms.clip_polygon_points[_5156].zw.y) * _1788.uniforms.scale_factor;
                                        uint _5172 = _5063 / 2u;
                                        bvec2 _5182 = bvec2((_5063 % 2u) == 0u);
                                        vec2 _5075 = vec2(_5182.x ? _1788.uniforms.clip_polygon_points[_5172].xy.x : _1788.uniforms.clip_polygon_points[_5172].zw.x, _5182.y ? _1788.uniforms.clip_polygon_points[_5172].xy.y : _1788.uniforms.clip_polygon_points[_5172].zw.y) * _1788.uniforms.scale_factor;
                                        float _5077 = _5075.y;
                                        float _5079 = _5069.y;
                                        float _5080 = _5077 - _5079;
                                        float _5092 = _4842.y;
                                        float _5105 = _5069.x;
                                        if (((_5079 > _5092) != (_5077 > _5092)) && (_4842.x < ((((_5075.x - _5105) * (_5092 - _5079)) / ((abs(_5080) < 9.9999997473787516355514526367188e-05) ? ((_5080 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5080)) + _5105)))
                                        {
                                            _6998 = !_6884;
                                        }
                                        else
                                        {
                                            _6998 = _6884;
                                        }
                                    }
                                    _6993 = _6884;
                                }
                                _6872 = _6871;
                                break;
                            }
                            int _6853 = 0;
                            _6853 = 0;
                            uint _5212 = 0u;
                            int _6981 = 0;
                            for (uint _6852 = 0u, _6854 = 0u; _6852 < _4827; _6854 = _5212, _6853 = _6981, _6852++)
                            {
                                _5212 = min(_1788.uniforms.clip_polygon_end_points[_6852 / 4u][_6852 % 4u], _4824);
                                if (_5212 <= (_6854 + 1u))
                                {
                                    _6981 = _6853;
                                    continue;
                                }
                                int _6857 = 0;
                                _6857 = _6853;
                                int _6988 = 0;
                                for (uint _6855 = _6854; _6855 < _5212; _6857 = _6988, _6855++)
                                {
                                    uint _5228 = _6855 + 1u;
                                    uint _5234 = (_5228 < _5212) ? _5228 : _6854;
                                    uint _5349 = _6855 / 2u;
                                    bvec2 _5359 = bvec2((_6855 % 2u) == 0u);
                                    vec2 _5240 = vec2(_5359.x ? _1788.uniforms.clip_polygon_points[_5349].xy.x : _1788.uniforms.clip_polygon_points[_5349].zw.x, _5359.y ? _1788.uniforms.clip_polygon_points[_5349].xy.y : _1788.uniforms.clip_polygon_points[_5349].zw.y) * _1788.uniforms.scale_factor;
                                    uint _5365 = _5234 / 2u;
                                    bvec2 _5375 = bvec2((_5234 % 2u) == 0u);
                                    vec2 _5246 = vec2(_5375.x ? _1788.uniforms.clip_polygon_points[_5365].xy.x : _1788.uniforms.clip_polygon_points[_5365].zw.x, _5375.y ? _1788.uniforms.clip_polygon_points[_5365].xy.y : _1788.uniforms.clip_polygon_points[_5365].zw.y) * _1788.uniforms.scale_factor;
                                    float _5248 = _5240.y;
                                    float _5250 = _4842.y;
                                    if (_5248 <= _5250)
                                    {
                                        float _5254 = _5246.y;
                                        int _6989 = 0;
                                        if (_5254 > _5250)
                                        {
                                            float _5262 = _5240.x;
                                            int _6990 = 0;
                                            if ((((_5246.x - _5262) * (_5250 - _5248)) - ((_4842.x - _5262) * (_5254 - _5248))) > 0.0)
                                            {
                                                _6990 = _6857 + 1;
                                            }
                                            else
                                            {
                                                _6990 = _6857;
                                            }
                                            _6989 = _6990;
                                        }
                                        else
                                        {
                                            _6989 = _6857;
                                        }
                                        _6988 = _6989;
                                    }
                                    else
                                    {
                                        float _5291 = _5246.y;
                                        int _6991 = 0;
                                        if (_5291 <= _5250)
                                        {
                                            float _5299 = _5240.x;
                                            int _6992 = 0;
                                            if ((((_5246.x - _5299) * (_5250 - _5248)) - ((_4842.x - _5299) * (_5291 - _5248))) < 0.0)
                                            {
                                                _6992 = _6857 - 1;
                                            }
                                            else
                                            {
                                                _6992 = _6857;
                                            }
                                            _6991 = _6992;
                                        }
                                        else
                                        {
                                            _6991 = _6857;
                                        }
                                        _6988 = _6991;
                                    }
                                }
                                _6981 = _6857;
                            }
                            _6872 = _6853 != 0;
                            break;
                        } while(false);
                        float _6874 = 0.0;
                        uint _6875 = 0u;
                        _6875 = 0u;
                        _6874 = uintBitsToFloat(0x7f800000u /* inf */);
                        uint _4859 = 0u;
                        float _6994 = 0.0;
                        for (uint _6873 = 0u; _6873 < _4827; _6875 = _4859, _6874 = _6994, _6873++)
                        {
                            _4859 = min(_1788.uniforms.clip_polygon_end_points[_6873 / 4u][_6873 % 4u], _4824);
                            if (_4859 <= (_6875 + 1u))
                            {
                                _6994 = _6874;
                                continue;
                            }
                            float _6878 = 0.0;
                            _6878 = _6874;
                            for (uint _6876 = _6875; _6876 < _4859; )
                            {
                                uint _4875 = _6876 + 1u;
                                uint _4881 = (_4875 < _4859) ? _4875 : _6875;
                                uint _5389 = _6876 / 2u;
                                bvec2 _5399 = bvec2((_6876 % 2u) == 0u);
                                vec2 _4887 = vec2(_5399.x ? _1788.uniforms.clip_polygon_points[_5389].xy.x : _1788.uniforms.clip_polygon_points[_5389].zw.x, _5399.y ? _1788.uniforms.clip_polygon_points[_5389].xy.y : _1788.uniforms.clip_polygon_points[_5389].zw.y) * _1788.uniforms.scale_factor;
                                uint _5405 = _4881 / 2u;
                                bvec2 _5415 = bvec2((_4881 % 2u) == 0u);
                                vec2 _5424 = (vec2(_5415.x ? _1788.uniforms.clip_polygon_points[_5405].xy.x : _1788.uniforms.clip_polygon_points[_5405].zw.x, _5415.y ? _1788.uniforms.clip_polygon_points[_5405].xy.y : _1788.uniforms.clip_polygon_points[_5405].zw.y) * _1788.uniforms.scale_factor) - _4887;
                                _6878 = min(_6878, length(_4842 - (_4887 + (_5424 * clamp(dot(_4842 - _4887, _5424) / max(dot(_5424, _5424), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                _6876++;
                                continue;
                            }
                            _6994 = _6878;
                        }
                        float _4918 = max(length(vec2(dFdxFine(_4633.x), dFdyFine(_4633.y))) * 0.5, 0.75);
                        _6891 = smoothstep(_4918, -_4918, _6872 ? (-_6874) : _6874);
                        break;
                    }
                    _6890 = 1.0;
                }
                _6889 = _6890;
            }
            float _4940 = max((abs(dFdxFine(_6889)) + abs(dFdyFine(_6889))) * 0.5, 0.5);
            _6891 = smoothstep(_4940, -_4940, _6889);
            break;
        } while(false);
        float _4649 = _6851 * _6891;
        SPIRV_CROSS_BRANCH
        if ((((true && (_6824 == 0u)) && (_6829 == 0.0)) && all(equal(_6821, vec4(0.0)))) && (_7243.w == 0.0))
        {
            float _3626 = _6833.w * _4625;
            vec4 _3641 = vec4(_6833.xyz * _3626, _3626) * _4649;
            if (_3641.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _6980 = _3641;
            break;
        }
        vec4 _3652 = _6821 * _1788.uniforms.scale_factor;
        float _3654 = _3652.x;
        float _3656 = _3652.y;
        float _3659 = _3652.z;
        float _3662 = _3652.w;
        bool _3680 = _4625 > 0.0;
        float _6932 = 0.0;
        if (true && (((((_3654 + _3656) + _3659) + _3662) > 0.0) && true))
        {
            vec4 _3749 = max(_3464 - vec4(max(_3654, _3662), max(_3654, _3656), max(_3659, _3656), max(_3659, _3662)), vec4(0.0));
            vec2 _3753 = input_local_pos - vec2((_3662 - _3656) * 0.5, (_3654 - _3659) * 0.5);
            bool _5454 = _3753.y < 0.0;
            float _5468 = (_3753.x < 0.0) ? (_5454 ? _3749.x : _3749.w) : (_5454 ? _3749.y : _3749.z);
            vec2 _5475 = (abs(_3753) - max(vec2(input_size.x - ((_3656 + _3662) * 0.5), input_size.y - ((_3654 + _3659) * 0.5)), vec2(0.0))) + vec2(_5468);
            _6932 = _4625 - smoothstep(_3558, _4623, (min(max(_5475.x, _5475.y), 0.0) + length(max(_5475, vec2(0.0)))) - _5468);
        }
        else
        {
            float _6933 = 0.0;
            if (true && (_3479 > 0.0))
            {
                _6933 = _4625 - smoothstep(_3558, _4623, _4395 + _3479);
            }
            else
            {
                _6933 = 0.0;
            }
            _6932 = _6933;
        }
        uint _3850 = _6824 & 255u;
        uint _3854 = (_6824 >> 8u) & 255u;
        uint _3858 = (_6824 >> 16u) & 255u;
        bool _3862 = (_6824 & 33554432u) != 0u;
        vec4 _7251 = vec4(0.0);
        _7251 = vec4(0.0);
        vec4 _7269 = vec4(0.0);
        SPIRV_CROSS_LOOP
        for (uint _6912 = 0u; _6912 < 2u; _7251 = _7269, _6912++)
        {
            bool _3870 = _6912 == 0u;
            if (true && (_3870 ? (_3483 > 0.0) : _3862))
            {
                vec2 _6955 = vec2(0.0);
                vec2 _6957 = vec2(0.0);
                vec4 _6960 = vec4(0.0);
                vec4 _6966 = vec4(0.0);
                float _6970 = 0.0;
                if (_3870)
                {
                    float _3896 = ((_6824 & 268435456u) != 0u) ? (_6823 * _1788.uniforms.scale_factor) : 0.0;
                    _6970 = _3483;
                    _6966 = _7243;
                    _6960 = max(_3464 + vec4(_3896), vec4(0.0));
                    _6957 = max(input_size + vec2(_3896), vec2(0.0));
                    _6955 = _3490;
                }
                else
                {
                    _6970 = shadow_params_1._data[_6818].blur * _1788.uniforms.scale_factor;
                    _6966 = shadow_params_1._data[_6818].color;
                    _6960 = _3464;
                    _6957 = input_size;
                    _6955 = vec2(shadow_params_1._data[_6818].offset_x, shadow_params_1._data[_6818].offset_y) * _1788.uniforms.scale_factor;
                }
                vec2 _3961 = input_local_pos - _6955;
                bool _5594 = _3961.y < 0.0;
                float _5608 = (_3961.x < 0.0) ? (_5594 ? _6960.x : _6960.w) : (_5594 ? _6960.y : _6960.z);
                vec2 _5615 = (abs(_3961) - _6957) + vec2(_5608);
                float _3978 = _6966.w * (smoothstep(_6970, -_6970, (min(max(_5615.x, _5615.y), 0.0) + length(max(_5615, vec2(0.0)))) - _5608) * (1.0 - _4625));
                _7269 = _7251 + (vec4(_6966.xyz * _3978, _3978) * (1.0 - _7251.w));
            }
            else
            {
                _7269 = _7251;
            }
        }
        vec4 _7265 = vec4(0.0);
        if (true && _3680)
        {
            vec4 _7247 = vec4(0.0);
            if (_3850 > 0u)
            {
                float _6913 = 0.0;
                if (_3850 == 4u)
                {
                    vec2 _4019 = vec2(0.5 + _6827, 0.5 + _6826);
                    float _6914 = 0.0;
                    if ((_6824 & 536870912u) != 0u)
                    {
                        _6914 = length((input_uv - _4019) / max(vec2(_6823, _6822), vec2(9.9999997473787516355514526367188e-05)));
                    }
                    else
                    {
                        _6914 = length(input_uv - _4019) * 2.0;
                    }
                    _6913 = _6914;
                }
                else
                {
                    float _6915 = 0.0;
                    if (_3850 == 5u)
                    {
                        _6915 = fract(((atan(input_uv.y - 0.5, input_uv.x - 0.5) - uintBitsToFloat(_6817)) * 0.15915493667125701904296875) + 0.5);
                    }
                    else
                    {
                        float _4080 = ((_6828 * 2.0) + abs(_6827)) + abs(_6826);
                        vec2 _4101 = clamp(((input_uv * (_6835.zw + vec2(_4080 * 2.0))) - vec2(_4080)) / max(_6835.zw, vec2(0.001000000047497451305389404296875)), vec2(0.0), vec2(1.0));
                        float _6916 = 0.0;
                        if (_3850 == 1u)
                        {
                            _6916 = _4101.y;
                        }
                        else
                        {
                            float _6917 = 0.0;
                            if (_3850 == 2u)
                            {
                                _6917 = _4101.x;
                            }
                            else
                            {
                                _6917 = (_4101.x + _4101.y) * 0.5;
                            }
                            _6916 = _6917;
                        }
                        _6915 = _6916;
                    }
                    _6913 = _6915;
                }
                uint _4127 = (_6824 >> 26u) & 3u;
                float _6918 = 0.0;
                if (_4127 == 1u)
                {
                    _6918 = fract(_6913);
                }
                else
                {
                    float _6919 = 0.0;
                    if (_4127 == 2u)
                    {
                        float _4139 = mod(abs(_6913), 2.0);
                        _6919 = (_4139 > 1.0) ? (2.0 - _4139) : _4139;
                    }
                    else
                    {
                        _6919 = clamp(_6913, 0.0, 1.0);
                    }
                    _6918 = _6919;
                }
                vec4 _7244 = vec4(0.0);
                if (_6819 > 0u)
                {
                    vec4 _6924 = vec4(0.0);
                    do
                    {
                        if (_6819 == 0u)
                        {
                            _6924 = vec4(0.0);
                            break;
                        }
                        if (_6819 > 16u)
                        {
                            _6924 = vec4(1.0, 0.0, 1.0, 1.0);
                            break;
                        }
                        if (_6819 == 1u)
                        {
                            _6924 = grad_stops_1._data[_6820].color;
                            break;
                        }
                        uint _5722 = (_6820 + _6819) - 1u;
                        float _5728 = clamp(_6918, grad_stops_1._data[_6820].position, grad_stops_1._data[_5722].position);
                        vec4 _6921 = vec4(0.0);
                        _6921 = grad_stops_1._data[_5722].color;
                        bool _7278 = false;
                        vec4 _6999 = vec4(0.0);
                        uint _6920 = 0u;
                        bool _6922 = false;
                        for (; _6920 < (_6819 - 1u); _6922 = _7278, _6921 = _6999, _6920++)
                        {
                            uint _5744 = _6820 + _6920;
                            uint _5760 = _5744 + 1u;
                            bool _5784 = ((!_6922) && (_5728 >= grad_stops_1._data[_5744].position)) && (_5728 <= grad_stops_1._data[_5760].position);
                            if (_5784)
                            {
                                float _5790 = grad_stops_1._data[_5760].position - grad_stops_1._data[_5744].position;
                                vec4 _5808 = mix(vec4(grad_stops_1._data[_5744].color.xyz * grad_stops_1._data[_5744].color.w, grad_stops_1._data[_5744].color.w), vec4(grad_stops_1._data[_5760].color.xyz * grad_stops_1._data[_5760].color.w, grad_stops_1._data[_5760].color.w), vec4((_5790 > 9.9999999747524270787835121154785e-07) ? ((_5728 - grad_stops_1._data[_5744].position) / _5790) : 0.0));
                                float _5847 = _5808.w;
                                vec4 _5860 = vec4(_5808.xyz / vec3(_5847), _5847);
                                bvec4 _5861 = bvec4(_5847 > 9.9999999747524270787835121154785e-07);
                                _6999 = vec4(_5861.x ? _5860.x : vec4(0.0).x, _5861.y ? _5860.y : vec4(0.0).y, _5861.z ? _5860.z : vec4(0.0).z, _5861.w ? _5860.w : vec4(0.0).w);
                            }
                            else
                            {
                                _6999 = _6921;
                            }
                            _7278 = _5784 ? true : _6922;
                        }
                        _6924 = _6921;
                        break;
                    } while(false);
                    _7244 = _6924;
                }
                else
                {
                    vec4 _4172 = mix(vec4(_6833.xyz * _6833.w, _6833.w), vec4(_6831.xyz * _6831.w, _6831.w), vec4(_6918));
                    float _5892 = _4172.w;
                    vec4 _5905 = vec4(_4172.xyz / vec3(_5892), _5892);
                    bvec4 _5906 = bvec4(_5892 > 9.9999999747524270787835121154785e-07);
                    _7244 = vec4(_5906.x ? _5905.x : vec4(0.0).x, _5906.y ? _5905.y : vec4(0.0).y, _5906.z ? _5905.z : vec4(0.0).z, _5906.w ? _5905.w : vec4(0.0).w);
                }
                vec3 _4185 = clamp(_7244.xyz + vec3((float(_648[((uint(input_screen_pos.y) & 15u) * 16u) + (uint(input_screen_pos.x) & 15u)]) - 127.5) * 1.5378700481960549950599670410156e-05), vec3(0.0), vec3(1.0));
                vec4 _7182 = _7244;
                _7182.x = _4185.x;
                _7182.y = _4185.y;
                _7182.z = _4185.z;
                _7247 = _7182;
            }
            else
            {
                _7247 = _6833;
            }
            vec4 _7248 = vec4(0.0);
            if ((_3854 > 0u) && (_6823 > 0.0))
            {
                float _6925 = 0.0;
                if (_3854 == 1u)
                {
                    float _5950 = float(_3858);
                    vec2 _5956 = ((input_local_pos / vec2(_1788.uniforms.scale_factor)) / vec2(max(_6823, 0.001000000047497451305389404296875))) + vec2(_5950 * 17.299999237060546875, _5950 * 31.700000762939453125);
                    vec2 _5958 = floor(_5956);
                    vec2 _5960 = fract(_5956);
                    vec2 _5968 = (_5960 * _5960) * (vec2(3.0) - (_5960 * 2.0));
                    uint _6011 = uint(abs(_5958.y) * 1000.0) * 2654435761u;
                    uint _6023 = (_6011 ^ 61u) ^ (_6011 >> 16u);
                    uint _6027 = _6023 + (_6023 << 3u);
                    uint _6033 = (_6027 ^ (_6027 >> 4u)) * 668265261u;
                    uint _6013 = uint(abs(_5958.x) * 1000.0) ^ (_6033 ^ (_6033 >> 15u));
                    uint _6045 = (_6013 ^ 61u) ^ (_6013 >> 16u);
                    uint _6049 = _6045 + (_6045 << 3u);
                    uint _6055 = (_6049 ^ (_6049 >> 4u)) * 668265261u;
                    vec2 _5972 = _5958 + vec2(1.0, 0.0);
                    uint _6079 = uint(abs(_5972.y) * 1000.0) * 2654435761u;
                    uint _6091 = (_6079 ^ 61u) ^ (_6079 >> 16u);
                    uint _6095 = _6091 + (_6091 << 3u);
                    uint _6101 = (_6095 ^ (_6095 >> 4u)) * 668265261u;
                    uint _6081 = uint(abs(_5972.x) * 1000.0) ^ (_6101 ^ (_6101 >> 15u));
                    uint _6113 = (_6081 ^ 61u) ^ (_6081 >> 16u);
                    uint _6117 = _6113 + (_6113 << 3u);
                    uint _6123 = (_6117 ^ (_6117 >> 4u)) * 668265261u;
                    vec2 _5975 = _5958 + vec2(0.0, 1.0);
                    uint _6147 = uint(abs(_5975.y) * 1000.0) * 2654435761u;
                    uint _6159 = (_6147 ^ 61u) ^ (_6147 >> 16u);
                    uint _6163 = _6159 + (_6159 << 3u);
                    uint _6169 = (_6163 ^ (_6163 >> 4u)) * 668265261u;
                    uint _6149 = uint(abs(_5975.x) * 1000.0) ^ (_6169 ^ (_6169 >> 15u));
                    uint _6181 = (_6149 ^ 61u) ^ (_6149 >> 16u);
                    uint _6185 = _6181 + (_6181 << 3u);
                    uint _6191 = (_6185 ^ (_6185 >> 4u)) * 668265261u;
                    vec2 _5978 = _5958 + vec2(1.0);
                    uint _6215 = uint(abs(_5978.y) * 1000.0) * 2654435761u;
                    uint _6227 = (_6215 ^ 61u) ^ (_6215 >> 16u);
                    uint _6231 = _6227 + (_6227 << 3u);
                    uint _6237 = (_6231 ^ (_6231 >> 4u)) * 668265261u;
                    uint _6217 = uint(abs(_5978.x) * 1000.0) ^ (_6237 ^ (_6237 >> 15u));
                    uint _6249 = (_6217 ^ 61u) ^ (_6217 >> 16u);
                    uint _6253 = _6249 + (_6249 << 3u);
                    uint _6259 = (_6253 ^ (_6253 >> 4u)) * 668265261u;
                    float _5983 = _5968.x;
                    _6925 = mix(mix(float(_6055 ^ (_6055 >> 15u)) * 2.3283064365386962890625e-10, float(_6123 ^ (_6123 >> 15u)) * 2.3283064365386962890625e-10, _5983), mix(float(_6191 ^ (_6191 >> 15u)) * 2.3283064365386962890625e-10, float(_6259 ^ (_6259 >> 15u)) * 2.3283064365386962890625e-10, _5983), _5968.y) - 0.5;
                }
                else
                {
                    float _6926 = 0.0;
                    if (_3854 == 2u)
                    {
                        uint _4226 = _3858 ^ (_1788.uniforms.frame_seed & 255u);
                        vec2 _6280 = floor(input_screen_pos) + vec2(float(_4226 & 255u) * 3.7000000476837158203125, float((_4226 >> 8u) & 255u) * 5.099999904632568359375);
                        uint _6301 = uint(abs(_6280.y) * 1000.0) * 2654435761u;
                        uint _6313 = (_6301 ^ 61u) ^ (_6301 >> 16u);
                        uint _6317 = _6313 + (_6313 << 3u);
                        uint _6323 = (_6317 ^ (_6317 >> 4u)) * 668265261u;
                        uint _6303 = uint(abs(_6280.x) * 1000.0) ^ (_6323 ^ (_6323 >> 15u));
                        uint _6335 = (_6303 ^ 61u) ^ (_6303 >> 16u);
                        uint _6339 = _6335 + (_6335 << 3u);
                        uint _6345 = (_6339 ^ (_6339 >> 4u)) * 668265261u;
                        _6926 = (float(_6345 ^ (_6345 >> 15u)) * 2.3283064365386962890625e-10) - 0.5;
                    }
                    else
                    {
                        _6926 = 0.0;
                    }
                    _6925 = _6926;
                }
                float _4237 = _6925 * _6822;
                _7248 = clamp(_7247 + vec4(_4237, _4237, _4237, 0.0), vec4(0.0), vec4(1.0));
            }
            else
            {
                _7248 = _7247;
            }
            float _4251 = _7248.w * _4625;
            _7265 = _7251 + (vec4(_7248.xyz * _4251, _4251) * (1.0 - _7251.w));
        }
        else
        {
            _7265 = _7251;
        }
        vec4 _7266 = vec4(0.0);
        if ((true && ((_6824 & 16777216u) != 0u)) && _3680)
        {
            vec2 _4274 = input_local_pos - _3490;
            bool _6409 = _4274.y < 0.0;
            float _6423 = (_4274.x < 0.0) ? (_6409 ? _4364 : _4366) : (_6409 ? _4372 : _4374);
            vec2 _6430 = (abs(_4274) - input_size) + vec2(_6423);
            float _4295 = _7243.w * (_4625 * smoothstep(-max(_3483, 1.0), 0.0, (min(max(_6430.x, _6430.y), 0.0) + length(max(_6430, vec2(0.0)))) - _6423));
            _7266 = _7265 + (vec4(_7243.xyz * _4295, _4295) * (1.0 - _7265.w));
        }
        else
        {
            _7266 = _7265;
        }
        vec4 _7267 = vec4(0.0);
        if (true && (_6932 > 0.0))
        {
            float _4323 = _6832.w * _6932;
            _7267 = _7266 + (vec4(_6832.xyz * _4323, _4323) * (1.0 - _7266.w));
        }
        else
        {
            _7267 = _7266;
        }
        vec4 _4343 = _7267 * _4649;
        if (_4343.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _6980 = _4343;
        break;
    } while(false);
    _entryPointOutput = _6980;
}

