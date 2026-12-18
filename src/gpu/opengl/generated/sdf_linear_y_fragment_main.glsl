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

const uint _653[256] = uint[](0u, 128u, 32u, 160u, 8u, 136u, 40u, 168u, 2u, 130u, 34u, 162u, 10u, 138u, 42u, 170u, 192u, 64u, 224u, 96u, 200u, 72u, 232u, 104u, 194u, 66u, 226u, 98u, 202u, 74u, 234u, 106u, 48u, 176u, 16u, 144u, 56u, 184u, 24u, 152u, 50u, 178u, 18u, 146u, 58u, 186u, 26u, 154u, 240u, 112u, 208u, 80u, 248u, 120u, 216u, 88u, 242u, 114u, 210u, 82u, 250u, 122u, 218u, 90u, 12u, 140u, 44u, 172u, 4u, 132u, 36u, 164u, 14u, 142u, 46u, 174u, 6u, 134u, 38u, 166u, 204u, 76u, 236u, 108u, 196u, 68u, 228u, 100u, 206u, 78u, 238u, 110u, 198u, 70u, 230u, 102u, 60u, 188u, 28u, 156u, 52u, 180u, 20u, 148u, 62u, 190u, 30u, 158u, 54u, 182u, 22u, 150u, 252u, 124u, 220u, 92u, 244u, 116u, 212u, 84u, 254u, 126u, 222u, 94u, 246u, 118u, 214u, 86u, 3u, 131u, 35u, 163u, 11u, 139u, 43u, 171u, 1u, 129u, 33u, 161u, 9u, 137u, 41u, 169u, 195u, 67u, 227u, 99u, 203u, 75u, 235u, 107u, 193u, 65u, 225u, 97u, 201u, 73u, 233u, 105u, 51u, 179u, 19u, 147u, 59u, 187u, 27u, 155u, 49u, 177u, 17u, 145u, 57u, 185u, 25u, 153u, 243u, 115u, 211u, 83u, 251u, 123u, 219u, 91u, 241u, 113u, 209u, 81u, 249u, 121u, 217u, 89u, 15u, 143u, 47u, 175u, 7u, 135u, 39u, 167u, 13u, 141u, 45u, 173u, 5u, 133u, 37u, 165u, 207u, 79u, 239u, 111u, 199u, 71u, 231u, 103u, 205u, 77u, 237u, 109u, 197u, 69u, 229u, 101u, 63u, 191u, 31u, 159u, 55u, 183u, 23u, 151u, 61u, 189u, 29u, 157u, 53u, 181u, 21u, 149u, 255u, 127u, 223u, 95u, 247u, 119u, 215u, 87u, 253u, 125u, 221u, 93u, 245u, 117u, 213u, 85u);

struct ShadowParam
{
    vec4 color;
    float blur;
    float offset_x;
    float offset_y;
    float _pad;
};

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

layout(binding = 3, std430) readonly buffer shadow_params
{
    ShadowParam _data[];
} shadow_params_1;

layout(binding = 0, std140) uniform Params
{
    Uniforms uniforms;
} _1877;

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
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _3186 = instances_1._data[input_instance_id].shadow_color;
    _3186.w = 0.0;
    vec4 _3461 = instances_1._data[input_instance_id].corner_radii * _1877.uniforms.scale_factor;
    float _3476 = instances_1._data[input_instance_id].border_width * _1877.uniforms.scale_factor;
    float _3480 = instances_1._data[input_instance_id].shadow_blur * _1877.uniforms.scale_factor;
    vec2 _3487 = vec2(instances_1._data[input_instance_id].shadow_offset_x, instances_1._data[input_instance_id].shadow_offset_y) * _1877.uniforms.scale_factor;
    bool _4346 = input_local_pos.y < 0.0;
    float _4360 = (input_local_pos.x < 0.0) ? (_4346 ? _3461.x : _3461.w) : (_4346 ? _3461.y : _3461.z);
    vec2 _4367 = (abs(input_local_pos) - input_size) + vec2(_4360);
    float _4379 = (min(max(_4367.x, _4367.y), 0.0) + length(max(_4367, vec2(0.0)))) - _4360;
    float _4594 = dFdxFine(_4379);
    float _4596 = dFdyFine(_4379);
    float _3555 = max(length(vec2(_4594, _4596)) * 0.5, 0.5);
    float _4607 = -_3555;
    float _4609 = smoothstep(_3555, _4607, _4379);
    bvec2 _4616 = bvec2(_1877.uniforms.raster_clip_pos != 0u);
    vec2 _4617 = vec2(_4616.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4616.y ? gl_FragCoord.xy.y : input_screen_pos.y);
    float _6868 = 0.0;
    do
    {
        if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
        {
            _6868 = 1.0;
            break;
        }
        vec2 _4695 = abs(_4617 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1877.uniforms.scale_factor)) - ((input_rect_clip.zw * _1877.uniforms.scale_factor) * 0.5);
        float _4708 = min(max(_4695.x, _4695.y), 0.0) + length(max(_4695, vec2(0.0)));
        float _4681 = max((abs(dFdxFine(_4708)) + abs(dFdyFine(_4708))) * 0.5, 0.5);
        _6868 = smoothstep(_4681, -_4681, _4708);
        break;
    } while(false);
    float _6908 = 0.0;
    do
    {
        if (_1877.uniforms.clip_shape_kind == 0u)
        {
            _6908 = 1.0;
            break;
        }
        vec2 _4768 = (_1877.uniforms.clip_rect.xy + (_1877.uniforms.clip_rect.zw * 0.5)) * _1877.uniforms.scale_factor;
        vec2 _4775 = (_1877.uniforms.clip_rect.zw * _1877.uniforms.scale_factor) * 0.5;
        float _6906 = 0.0;
        if (_1877.uniforms.clip_shape_kind == 1u)
        {
            vec4 _4784 = _1877.uniforms.clip_radii * _1877.uniforms.scale_factor;
            vec2 _4787 = _4617 - _4768;
            bool _4941 = _4787.y < 0.0;
            float _4955 = (_4787.x < 0.0) ? (_4941 ? _4784.x : _4784.w) : (_4941 ? _4784.y : _4784.z);
            vec2 _4962 = (abs(_4787) - _4775) + vec2(_4955);
            _6906 = (min(max(_4962.x, _4962.y), 0.0) + length(max(_4962, vec2(0.0)))) - _4955;
        }
        else
        {
            float _6907 = 0.0;
            if (_1877.uniforms.clip_shape_kind == 2u)
            {
                _6907 = length((_4617 - _4768) / max(_4775, vec2(0.001000000047497451305389404296875))) - 1.0;
            }
            else
            {
                if (_1877.uniforms.clip_shape_kind == 3u)
                {
                    uint _4808 = min(_1877.uniforms.clip_point_count, 32u);
                    uint _4811 = min(_1877.uniforms.clip_contour_count, 8u);
                    if ((_4808 < 3u) || (_4811 == 0u))
                    {
                        _6908 = 1.0;
                        break;
                    }
                    vec2 _4826 = _4617 - (_1877.uniforms.clip_rect.xy * _1877.uniforms.scale_factor);
                    bool _6889 = false;
                    do
                    {
                        if (_1877.uniforms.clip_fill_rule == 0u)
                        {
                            bool _6888 = false;
                            _6888 = false;
                            uint _5025 = 0u;
                            bool _7014 = false;
                            for (uint _6887 = 0u, _6898 = 0u; _6887 < _4811; _6898 = _5025, _6888 = _7014, _6887++)
                            {
                                _5025 = min(_1877.uniforms.clip_polygon_end_points[_6887 / 4u][_6887 % 4u], _4808);
                                if (_5025 <= (_6898 + 1u))
                                {
                                    _7014 = _6888;
                                    continue;
                                }
                                bool _6901 = false;
                                _6901 = _6888;
                                bool _7019 = false;
                                for (uint _6899 = _6898; _6899 < _5025; _6901 = _7019, _6899++)
                                {
                                    uint _5041 = _6899 + 1u;
                                    uint _5047 = (_5041 < _5025) ? _5041 : _6898;
                                    uint _5140 = _6899 / 2u;
                                    bvec2 _5150 = bvec2((_6899 % 2u) == 0u);
                                    vec2 _5053 = vec2(_5150.x ? _1877.uniforms.clip_polygon_points[_5140].xy.x : _1877.uniforms.clip_polygon_points[_5140].zw.x, _5150.y ? _1877.uniforms.clip_polygon_points[_5140].xy.y : _1877.uniforms.clip_polygon_points[_5140].zw.y) * _1877.uniforms.scale_factor;
                                    uint _5156 = _5047 / 2u;
                                    bvec2 _5166 = bvec2((_5047 % 2u) == 0u);
                                    vec2 _5059 = vec2(_5166.x ? _1877.uniforms.clip_polygon_points[_5156].xy.x : _1877.uniforms.clip_polygon_points[_5156].zw.x, _5166.y ? _1877.uniforms.clip_polygon_points[_5156].xy.y : _1877.uniforms.clip_polygon_points[_5156].zw.y) * _1877.uniforms.scale_factor;
                                    float _5061 = _5059.y;
                                    float _5063 = _5053.y;
                                    float _5064 = _5061 - _5063;
                                    float _5076 = _4826.y;
                                    float _5089 = _5053.x;
                                    if (((_5063 > _5076) != (_5061 > _5076)) && (_4826.x < ((((_5059.x - _5089) * (_5076 - _5063)) / ((abs(_5064) < 9.9999997473787516355514526367188e-05) ? ((_5064 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5064)) + _5089)))
                                    {
                                        _7019 = !_6901;
                                    }
                                    else
                                    {
                                        _7019 = _6901;
                                    }
                                }
                                _7014 = _6901;
                            }
                            _6889 = _6888;
                            break;
                        }
                        int _6870 = 0;
                        _6870 = 0;
                        uint _5196 = 0u;
                        int _7002 = 0;
                        for (uint _6869 = 0u, _6871 = 0u; _6869 < _4811; _6871 = _5196, _6870 = _7002, _6869++)
                        {
                            _5196 = min(_1877.uniforms.clip_polygon_end_points[_6869 / 4u][_6869 % 4u], _4808);
                            if (_5196 <= (_6871 + 1u))
                            {
                                _7002 = _6870;
                                continue;
                            }
                            int _6874 = 0;
                            _6874 = _6870;
                            int _7009 = 0;
                            for (uint _6872 = _6871; _6872 < _5196; _6874 = _7009, _6872++)
                            {
                                uint _5212 = _6872 + 1u;
                                uint _5218 = (_5212 < _5196) ? _5212 : _6871;
                                uint _5333 = _6872 / 2u;
                                bvec2 _5343 = bvec2((_6872 % 2u) == 0u);
                                vec2 _5224 = vec2(_5343.x ? _1877.uniforms.clip_polygon_points[_5333].xy.x : _1877.uniforms.clip_polygon_points[_5333].zw.x, _5343.y ? _1877.uniforms.clip_polygon_points[_5333].xy.y : _1877.uniforms.clip_polygon_points[_5333].zw.y) * _1877.uniforms.scale_factor;
                                uint _5349 = _5218 / 2u;
                                bvec2 _5359 = bvec2((_5218 % 2u) == 0u);
                                vec2 _5230 = vec2(_5359.x ? _1877.uniforms.clip_polygon_points[_5349].xy.x : _1877.uniforms.clip_polygon_points[_5349].zw.x, _5359.y ? _1877.uniforms.clip_polygon_points[_5349].xy.y : _1877.uniforms.clip_polygon_points[_5349].zw.y) * _1877.uniforms.scale_factor;
                                float _5232 = _5224.y;
                                float _5234 = _4826.y;
                                if (_5232 <= _5234)
                                {
                                    float _5238 = _5230.y;
                                    int _7010 = 0;
                                    if (_5238 > _5234)
                                    {
                                        float _5246 = _5224.x;
                                        int _7011 = 0;
                                        if ((((_5230.x - _5246) * (_5234 - _5232)) - ((_4826.x - _5246) * (_5238 - _5232))) > 0.0)
                                        {
                                            _7011 = _6874 + 1;
                                        }
                                        else
                                        {
                                            _7011 = _6874;
                                        }
                                        _7010 = _7011;
                                    }
                                    else
                                    {
                                        _7010 = _6874;
                                    }
                                    _7009 = _7010;
                                }
                                else
                                {
                                    float _5275 = _5230.y;
                                    int _7012 = 0;
                                    if (_5275 <= _5234)
                                    {
                                        float _5283 = _5224.x;
                                        int _7013 = 0;
                                        if ((((_5230.x - _5283) * (_5234 - _5232)) - ((_4826.x - _5283) * (_5275 - _5232))) < 0.0)
                                        {
                                            _7013 = _6874 - 1;
                                        }
                                        else
                                        {
                                            _7013 = _6874;
                                        }
                                        _7012 = _7013;
                                    }
                                    else
                                    {
                                        _7012 = _6874;
                                    }
                                    _7009 = _7012;
                                }
                            }
                            _7002 = _6874;
                        }
                        _6889 = _6870 != 0;
                        break;
                    } while(false);
                    float _6891 = 0.0;
                    uint _6892 = 0u;
                    _6892 = 0u;
                    _6891 = uintBitsToFloat(0x7f800000u /* inf */);
                    uint _4843 = 0u;
                    float _7015 = 0.0;
                    for (uint _6890 = 0u; _6890 < _4811; _6892 = _4843, _6891 = _7015, _6890++)
                    {
                        _4843 = min(_1877.uniforms.clip_polygon_end_points[_6890 / 4u][_6890 % 4u], _4808);
                        if (_4843 <= (_6892 + 1u))
                        {
                            _7015 = _6891;
                            continue;
                        }
                        float _6895 = 0.0;
                        _6895 = _6891;
                        for (uint _6893 = _6892; _6893 < _4843; )
                        {
                            uint _4859 = _6893 + 1u;
                            uint _4865 = (_4859 < _4843) ? _4859 : _6892;
                            uint _5373 = _6893 / 2u;
                            bvec2 _5383 = bvec2((_6893 % 2u) == 0u);
                            vec2 _4871 = vec2(_5383.x ? _1877.uniforms.clip_polygon_points[_5373].xy.x : _1877.uniforms.clip_polygon_points[_5373].zw.x, _5383.y ? _1877.uniforms.clip_polygon_points[_5373].xy.y : _1877.uniforms.clip_polygon_points[_5373].zw.y) * _1877.uniforms.scale_factor;
                            uint _5389 = _4865 / 2u;
                            bvec2 _5399 = bvec2((_4865 % 2u) == 0u);
                            vec2 _5408 = (vec2(_5399.x ? _1877.uniforms.clip_polygon_points[_5389].xy.x : _1877.uniforms.clip_polygon_points[_5389].zw.x, _5399.y ? _1877.uniforms.clip_polygon_points[_5389].xy.y : _1877.uniforms.clip_polygon_points[_5389].zw.y) * _1877.uniforms.scale_factor) - _4871;
                            _6895 = min(_6895, length(_4826 - (_4871 + (_5408 * clamp(dot(_4826 - _4871, _5408) / max(dot(_5408, _5408), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                            _6893++;
                            continue;
                        }
                        _7015 = _6895;
                    }
                    float _4902 = max(length(vec2(dFdxFine(_4617.x), dFdyFine(_4617.y))) * 0.5, 0.75);
                    _6908 = smoothstep(_4902, -_4902, _6889 ? (-_6891) : _6891);
                    break;
                }
                _6907 = 1.0;
            }
            _6906 = _6907;
        }
        float _4924 = max((abs(dFdxFine(_6906)) + abs(dFdyFine(_6906))) * 0.5, 0.5);
        _6908 = smoothstep(_4924, -_4924, _6906);
        break;
    } while(false);
    vec4 _3649 = instances_1._data[input_instance_id].border_widths * _1877.uniforms.scale_factor;
    float _3651 = _3649.x;
    float _3653 = _3649.y;
    float _3656 = _3649.z;
    float _3659 = _3649.w;
    float _6951 = 0.0;
    if (true && (((((_3651 + _3653) + _3656) + _3659) > 0.0) && true))
    {
        vec4 _3746 = max(_3461 - vec4(max(_3651, _3659), max(_3651, _3653), max(_3656, _3653), max(_3656, _3659)), vec4(0.0));
        vec2 _3750 = input_local_pos - vec2((_3659 - _3653) * 0.5, (_3651 - _3656) * 0.5);
        bool _5438 = _3750.y < 0.0;
        float _5452 = (_3750.x < 0.0) ? (_5438 ? _3746.x : _3746.w) : (_5438 ? _3746.y : _3746.z);
        vec2 _5459 = (abs(_3750) - max(vec2(input_size.x - ((_3653 + _3659) * 0.5), input_size.y - ((_3651 + _3656) * 0.5)), vec2(0.0))) + vec2(_5452);
        _6951 = _4609 - smoothstep(_3555, _4607, (min(max(_5459.x, _5459.y), 0.0) + length(max(_5459, vec2(0.0)))) - _5452);
    }
    else
    {
        float _6952 = 0.0;
        if (true && (_3476 > 0.0))
        {
            _6952 = _4609 - smoothstep(_3555, _4607, _4379 + _3476);
        }
        else
        {
            _6952 = 0.0;
        }
        _6951 = _6952;
    }
    vec4 _7218 = vec4(0.0);
    _7218 = vec4(0.0);
    vec4 _7225 = vec4(0.0);
    SPIRV_CROSS_LOOP
    for (uint _6929 = 0u; _6929 < 2u; _7218 = _7225, _6929++)
    {
        bool _3867 = _6929 == 0u;
        if (true && (_3867 ? (_3480 > 0.0) : false))
        {
            vec2 _6976 = vec2(0.0);
            vec2 _6978 = vec2(0.0);
            vec4 _6981 = vec4(0.0);
            vec4 _6987 = vec4(0.0);
            float _6991 = 0.0;
            if (_3867)
            {
                _6991 = _3480;
                _6987 = _3186;
                _6981 = max(_3461, vec4(0.0));
                _6978 = max(input_size, vec2(0.0));
                _6976 = _3487;
            }
            else
            {
                _6991 = shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].blur * _1877.uniforms.scale_factor;
                _6987 = shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].color;
                _6981 = _3461;
                _6978 = input_size;
                _6976 = vec2(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_x, shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_y) * _1877.uniforms.scale_factor;
            }
            vec2 _3958 = input_local_pos - _6976;
            bool _5578 = _3958.y < 0.0;
            float _5592 = (_3958.x < 0.0) ? (_5578 ? _6981.x : _6981.w) : (_5578 ? _6981.y : _6981.z);
            vec2 _5599 = (abs(_3958) - _6978) + vec2(_5592);
            float _3975 = _6987.w * (smoothstep(_6991, -_6991, (min(max(_5599.x, _5599.y), 0.0) + length(max(_5599, vec2(0.0)))) - _5592) * (1.0 - _4609));
            _7225 = _7218 + (vec4(_6987.xyz * _3975, _3975) * (1.0 - _7218.w));
        }
        else
        {
            _7225 = _7218;
        }
    }
    vec4 _7222 = vec4(0.0);
    if (true && (_4609 > 0.0))
    {
        float _5735 = (((instances_1._data[input_instance_id].shadow_blur * 2.0) + abs(instances_1._data[input_instance_id].shadow_offset_x)) + abs(instances_1._data[input_instance_id].shadow_offset_y)) + (1.0 / _1877.uniforms.scale_factor);
        float _4132 = clamp(clamp(((input_uv * (instances_1._data[input_instance_id].rect.zw + vec2(_5735 * 2.0))) - vec2(_5735)) / max(instances_1._data[input_instance_id].rect.zw, vec2(0.001000000047497451305389404296875)), vec2(0.0), vec2(1.0)).x, 0.0, 1.0);
        vec4 _7216 = vec4(0.0);
        if (instances_1._data[input_instance_id].gradient_stop_count > 0u)
        {
            vec4 _6943 = vec4(0.0);
            do
            {
                if (instances_1._data[input_instance_id].gradient_stop_count == 0u)
                {
                    _6943 = vec4(0.0);
                    break;
                }
                if (instances_1._data[input_instance_id].gradient_stop_count > 16u)
                {
                    _6943 = vec4(1.0, 0.0, 1.0, 1.0);
                    break;
                }
                if (instances_1._data[input_instance_id].gradient_stop_count == 1u)
                {
                    _6943 = grad_stops_1._data[instances_1._data[input_instance_id].gradient_stop_offset].color;
                    break;
                }
                uint _5775 = (instances_1._data[input_instance_id].gradient_stop_offset + instances_1._data[input_instance_id].gradient_stop_count) - 1u;
                float _5781 = clamp(_4132, grad_stops_1._data[instances_1._data[input_instance_id].gradient_stop_offset].position, grad_stops_1._data[_5775].position);
                vec4 _6940 = vec4(0.0);
                _6940 = grad_stops_1._data[_5775].color;
                bool _7232 = false;
                vec4 _7020 = vec4(0.0);
                uint _6939 = 0u;
                bool _6941 = false;
                for (; _6939 < (instances_1._data[input_instance_id].gradient_stop_count - 1u); _6941 = _7232, _6940 = _7020, _6939++)
                {
                    uint _5797 = instances_1._data[input_instance_id].gradient_stop_offset + _6939;
                    uint _5813 = _5797 + 1u;
                    bool _5837 = ((!_6941) && (_5781 >= grad_stops_1._data[_5797].position)) && (_5781 <= grad_stops_1._data[_5813].position);
                    if (_5837)
                    {
                        float _5843 = grad_stops_1._data[_5813].position - grad_stops_1._data[_5797].position;
                        vec4 _5861 = mix(vec4(grad_stops_1._data[_5797].color.xyz * grad_stops_1._data[_5797].color.w, grad_stops_1._data[_5797].color.w), vec4(grad_stops_1._data[_5813].color.xyz * grad_stops_1._data[_5813].color.w, grad_stops_1._data[_5813].color.w), vec4((_5843 > 9.9999999747524270787835121154785e-07) ? ((_5781 - grad_stops_1._data[_5797].position) / _5843) : 0.0));
                        vec4 _5913 = vec4(_5861.xyz / vec3(_5861.w), _5861.w);
                        bvec4 _5914 = bvec4(_5861.w > 9.9999999747524270787835121154785e-07);
                        _7020 = vec4(_5914.x ? _5913.x : vec4(0.0).x, _5914.y ? _5913.y : vec4(0.0).y, _5914.z ? _5913.z : vec4(0.0).z, _5914.w ? _5913.w : vec4(0.0).w);
                    }
                    else
                    {
                        _7020 = _6940;
                    }
                    _7232 = _5837 ? true : _6941;
                }
                _6943 = _6940;
                break;
            } while(false);
            _7216 = _6943;
        }
        else
        {
            vec4 _4156 = mix(vec4(instances_1._data[input_instance_id].fill_color.xyz * instances_1._data[input_instance_id].fill_color.w, instances_1._data[input_instance_id].fill_color.w), vec4(instances_1._data[input_instance_id].gradient_to_color.xyz * instances_1._data[input_instance_id].gradient_to_color.w, instances_1._data[input_instance_id].gradient_to_color.w), vec4(_4132));
            float _5945 = _4156.w;
            vec4 _5958 = vec4(_4156.xyz / vec3(_5945), _5945);
            bvec4 _5959 = bvec4(_5945 > 9.9999999747524270787835121154785e-07);
            _7216 = vec4(_5959.x ? _5958.x : vec4(0.0).x, _5959.y ? _5958.y : vec4(0.0).y, _5959.z ? _5958.z : vec4(0.0).z, _5959.w ? _5958.w : vec4(0.0).w);
        }
        float _4235 = _7216.w * _4609;
        vec4 _7229 = vec4(clamp(_7216.xyz + vec3((float(_653[((uint(input_screen_pos.y) & 15u) * 16u) + (uint(input_screen_pos.x) & 15u)]) - 127.5) * 1.5378700481960549950599670410156e-05), vec3(0.0), vec3(1.0)), _4235);
        vec3 _4241 = _7229.xyz * _4235;
        _7229.x = _4241.x;
        _7229.y = _4241.y;
        _7229.z = _4241.z;
        _7222 = _7218 + (_7229 * (1.0 - _7218.w));
    }
    else
    {
        _7222 = _7218;
    }
    vec4 _7223 = vec4(0.0);
    if (true && (_6951 > 0.0))
    {
        float _4307 = instances_1._data[input_instance_id].border_color.w * _6951;
        _7223 = _7222 + (vec4(instances_1._data[input_instance_id].border_color.xyz * _4307, _4307) * (1.0 - _7222.w));
    }
    else
    {
        _7223 = _7222;
    }
    vec4 _4327 = _7223 * (_6868 * _6908);
    if (_4327.w < 0.001000000047497451305389404296875)
    {
        discard;
    }
    _entryPointOutput = _4327;
}

