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

const uint _645[256] = uint[](0u, 128u, 32u, 160u, 8u, 136u, 40u, 168u, 2u, 130u, 34u, 162u, 10u, 138u, 42u, 170u, 192u, 64u, 224u, 96u, 200u, 72u, 232u, 104u, 194u, 66u, 226u, 98u, 202u, 74u, 234u, 106u, 48u, 176u, 16u, 144u, 56u, 184u, 24u, 152u, 50u, 178u, 18u, 146u, 58u, 186u, 26u, 154u, 240u, 112u, 208u, 80u, 248u, 120u, 216u, 88u, 242u, 114u, 210u, 82u, 250u, 122u, 218u, 90u, 12u, 140u, 44u, 172u, 4u, 132u, 36u, 164u, 14u, 142u, 46u, 174u, 6u, 134u, 38u, 166u, 204u, 76u, 236u, 108u, 196u, 68u, 228u, 100u, 206u, 78u, 238u, 110u, 198u, 70u, 230u, 102u, 60u, 188u, 28u, 156u, 52u, 180u, 20u, 148u, 62u, 190u, 30u, 158u, 54u, 182u, 22u, 150u, 252u, 124u, 220u, 92u, 244u, 116u, 212u, 84u, 254u, 126u, 222u, 94u, 246u, 118u, 214u, 86u, 3u, 131u, 35u, 163u, 11u, 139u, 43u, 171u, 1u, 129u, 33u, 161u, 9u, 137u, 41u, 169u, 195u, 67u, 227u, 99u, 203u, 75u, 235u, 107u, 193u, 65u, 225u, 97u, 201u, 73u, 233u, 105u, 51u, 179u, 19u, 147u, 59u, 187u, 27u, 155u, 49u, 177u, 17u, 145u, 57u, 185u, 25u, 153u, 243u, 115u, 211u, 83u, 251u, 123u, 219u, 91u, 241u, 113u, 209u, 81u, 249u, 121u, 217u, 89u, 15u, 143u, 47u, 175u, 7u, 135u, 39u, 167u, 13u, 141u, 45u, 173u, 5u, 133u, 37u, 165u, 207u, 79u, 239u, 111u, 199u, 71u, 231u, 103u, 205u, 77u, 237u, 109u, 197u, 69u, 229u, 101u, 63u, 191u, 31u, 159u, 55u, 183u, 23u, 151u, 61u, 189u, 29u, 157u, 53u, 181u, 21u, 149u, 255u, 127u, 223u, 95u, 247u, 119u, 215u, 87u, 253u, 125u, 221u, 93u, 245u, 117u, 213u, 85u);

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
} _1869;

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
    vec4 _6918 = vec4(0.0);
    do
    {
        vec4 _3417 = instances_1._data[input_instance_id].corner_radii * _1869.uniforms.scale_factor;
        float _3432 = instances_1._data[input_instance_id].border_width * _1869.uniforms.scale_factor;
        bool _3447 = instances_1._data[input_instance_id].shape_type == 0u;
        float _6772 = 0.0;
        if (_3447)
        {
            bool _4302 = input_local_pos.y < 0.0;
            float _4316 = (input_local_pos.x < 0.0) ? (_4302 ? _3417.x : _3417.w) : (_4302 ? _3417.y : _3417.z);
            vec2 _4323 = (abs(input_local_pos) - input_size) + vec2(_4316);
            _6772 = (min(max(_4323.x, _4323.y), 0.0) + length(max(_4323, vec2(0.0)))) - _4316;
        }
        else
        {
            float _6773 = 0.0;
            if (instances_1._data[input_instance_id].shape_type == 1u)
            {
                _6773 = length(input_local_pos) - min(input_size.x, input_size.y);
            }
            else
            {
                float _6774 = 0.0;
                if (instances_1._data[input_instance_id].shape_type == 2u)
                {
                    _6774 = abs(input_local_pos.y) - _3417.x;
                }
                else
                {
                    float _6775 = 0.0;
                    if (instances_1._data[input_instance_id].shape_type == 3u)
                    {
                        float _3488 = _3417.x;
                        float _6771 = 0.0;
                        do
                        {
                            float _4365 = _3432 * 0.5;
                            float _4375 = abs(length(input_local_pos) - (_3488 - _4365)) - _4365;
                            float _4379 = clamp(instances_1._data[input_instance_id].shadow_offset_y - instances_1._data[input_instance_id].shadow_offset_x, 0.0, 6.283185482025146484375);
                            if (_4379 >= 6.283085346221923828125)
                            {
                                _6771 = _4375;
                                break;
                            }
                            if (_4379 <= 0.0)
                            {
                                _6771 = max(_4375, 0.0) + 1.0;
                                break;
                            }
                            float _4395 = max(_3488 - _3432, 0.0);
                            vec2 _4444 = vec2(cos(instances_1._data[input_instance_id].shadow_offset_x), sin(instances_1._data[input_instance_id].shadow_offset_x));
                            float _4451 = _3488 - _4395;
                            vec2 _4452 = _4444 * _4451;
                            vec2 _4455 = input_local_pos - (_4444 * _4395);
                            float _4403 = instances_1._data[input_instance_id].shadow_offset_x + _4379;
                            vec2 _4480 = vec2(cos(_4403), sin(_4403));
                            vec2 _4488 = _4480 * _4451;
                            vec2 _4491 = input_local_pos - (_4480 * _4395);
                            float _4408 = min(length(_4455 - (_4452 * clamp(dot(_4455, _4452) / max(dot(_4452, _4452), 9.9999999747524270787835121154785e-07), 0.0, 1.0))), length(_4491 - (_4488 * clamp(dot(_4491, _4488) / max(dot(_4488, _4488), 9.9999999747524270787835121154785e-07), 0.0, 1.0))));
                            float _4416 = atan(input_local_pos.y, input_local_pos.x) - instances_1._data[input_instance_id].shadow_offset_x;
                            _6771 = ((_4416 - (floor(_4416 * 0.15915493667125701904296875) * 6.283185482025146484375)) <= _4379) ? max(_4375, -_4408) : _4408;
                            break;
                        } while(false);
                        _6775 = _6771;
                    }
                    else
                    {
                        float _6776 = 0.0;
                        if (instances_1._data[input_instance_id].shape_type == 4u)
                        {
                            float _6770 = 0.0;
                            do
                            {
                                vec2 _4516 = max(input_size, vec2(0.001000000047497451305389404296875));
                                float _4521 = length(input_local_pos / _4516);
                                if (_4521 < 9.9999999747524270787835121154785e-07)
                                {
                                    _6770 = -min(_4516.x, _4516.y);
                                    break;
                                }
                                _6770 = (_4521 - 1.0) / max(length(input_local_pos / (_4516 * _4516)) / _4521, 9.9999999747524270787835121154785e-07);
                                break;
                            } while(false);
                            _6776 = _6770;
                        }
                        else
                        {
                            _6776 = 1.0;
                        }
                        _6775 = _6776;
                    }
                    _6774 = _6775;
                }
                _6773 = _6774;
            }
            _6772 = _6773;
        }
        float _4550 = dFdxFine(_6772);
        float _4552 = dFdyFine(_6772);
        float _3511 = max(length(vec2(_4550, _4552)) * 0.5, 0.5);
        float _4563 = -_3511;
        float _4565 = smoothstep(_3511, _4563, _6772);
        bvec2 _4572 = bvec2(_1869.uniforms.raster_clip_pos != 0u);
        vec2 _4573 = vec2(_4572.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4572.y ? gl_FragCoord.xy.y : input_screen_pos.y);
        float _6785 = 0.0;
        do
        {
            if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
            {
                _6785 = 1.0;
                break;
            }
            vec2 _4651 = abs(_4573 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1869.uniforms.scale_factor)) - ((input_rect_clip.zw * _1869.uniforms.scale_factor) * 0.5);
            float _4664 = min(max(_4651.x, _4651.y), 0.0) + length(max(_4651, vec2(0.0)));
            float _4637 = max((abs(dFdxFine(_4664)) + abs(dFdyFine(_4664))) * 0.5, 0.5);
            _6785 = smoothstep(_4637, -_4637, _4664);
            break;
        } while(false);
        float _6825 = 0.0;
        do
        {
            if (_1869.uniforms.clip_shape_kind == 0u)
            {
                _6825 = 1.0;
                break;
            }
            vec2 _4724 = (_1869.uniforms.clip_rect.xy + (_1869.uniforms.clip_rect.zw * 0.5)) * _1869.uniforms.scale_factor;
            vec2 _4731 = (_1869.uniforms.clip_rect.zw * _1869.uniforms.scale_factor) * 0.5;
            float _6823 = 0.0;
            if (_1869.uniforms.clip_shape_kind == 1u)
            {
                vec4 _4740 = _1869.uniforms.clip_radii * _1869.uniforms.scale_factor;
                vec2 _4743 = _4573 - _4724;
                bool _4897 = _4743.y < 0.0;
                float _4911 = (_4743.x < 0.0) ? (_4897 ? _4740.x : _4740.w) : (_4897 ? _4740.y : _4740.z);
                vec2 _4918 = (abs(_4743) - _4731) + vec2(_4911);
                _6823 = (min(max(_4918.x, _4918.y), 0.0) + length(max(_4918, vec2(0.0)))) - _4911;
            }
            else
            {
                float _6824 = 0.0;
                if (_1869.uniforms.clip_shape_kind == 2u)
                {
                    _6824 = length((_4573 - _4724) / max(_4731, vec2(0.001000000047497451305389404296875))) - 1.0;
                }
                else
                {
                    if (_1869.uniforms.clip_shape_kind == 3u)
                    {
                        uint _4764 = min(_1869.uniforms.clip_point_count, 32u);
                        uint _4767 = min(_1869.uniforms.clip_contour_count, 8u);
                        if ((_4764 < 3u) || (_4767 == 0u))
                        {
                            _6825 = 1.0;
                            break;
                        }
                        vec2 _4782 = _4573 - (_1869.uniforms.clip_rect.xy * _1869.uniforms.scale_factor);
                        bool _6806 = false;
                        do
                        {
                            if (_1869.uniforms.clip_fill_rule == 0u)
                            {
                                bool _6805 = false;
                                _6805 = false;
                                uint _4981 = 0u;
                                bool _6931 = false;
                                for (uint _6804 = 0u, _6815 = 0u; _6804 < _4767; _6815 = _4981, _6805 = _6931, _6804++)
                                {
                                    _4981 = min(_1869.uniforms.clip_polygon_end_points[_6804 / 4u][_6804 % 4u], _4764);
                                    if (_4981 <= (_6815 + 1u))
                                    {
                                        _6931 = _6805;
                                        continue;
                                    }
                                    bool _6818 = false;
                                    _6818 = _6805;
                                    bool _6936 = false;
                                    for (uint _6816 = _6815; _6816 < _4981; _6818 = _6936, _6816++)
                                    {
                                        uint _4997 = _6816 + 1u;
                                        uint _5003 = (_4997 < _4981) ? _4997 : _6815;
                                        uint _5096 = _6816 / 2u;
                                        bvec2 _5106 = bvec2((_6816 % 2u) == 0u);
                                        vec2 _5009 = vec2(_5106.x ? _1869.uniforms.clip_polygon_points[_5096].xy.x : _1869.uniforms.clip_polygon_points[_5096].zw.x, _5106.y ? _1869.uniforms.clip_polygon_points[_5096].xy.y : _1869.uniforms.clip_polygon_points[_5096].zw.y) * _1869.uniforms.scale_factor;
                                        uint _5112 = _5003 / 2u;
                                        bvec2 _5122 = bvec2((_5003 % 2u) == 0u);
                                        vec2 _5015 = vec2(_5122.x ? _1869.uniforms.clip_polygon_points[_5112].xy.x : _1869.uniforms.clip_polygon_points[_5112].zw.x, _5122.y ? _1869.uniforms.clip_polygon_points[_5112].xy.y : _1869.uniforms.clip_polygon_points[_5112].zw.y) * _1869.uniforms.scale_factor;
                                        float _5017 = _5015.y;
                                        float _5019 = _5009.y;
                                        float _5020 = _5017 - _5019;
                                        float _5032 = _4782.y;
                                        float _5045 = _5009.x;
                                        if (((_5019 > _5032) != (_5017 > _5032)) && (_4782.x < ((((_5015.x - _5045) * (_5032 - _5019)) / ((abs(_5020) < 9.9999997473787516355514526367188e-05) ? ((_5020 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5020)) + _5045)))
                                        {
                                            _6936 = !_6818;
                                        }
                                        else
                                        {
                                            _6936 = _6818;
                                        }
                                    }
                                    _6931 = _6818;
                                }
                                _6806 = _6805;
                                break;
                            }
                            int _6787 = 0;
                            _6787 = 0;
                            uint _5152 = 0u;
                            int _6919 = 0;
                            for (uint _6786 = 0u, _6788 = 0u; _6786 < _4767; _6788 = _5152, _6787 = _6919, _6786++)
                            {
                                _5152 = min(_1869.uniforms.clip_polygon_end_points[_6786 / 4u][_6786 % 4u], _4764);
                                if (_5152 <= (_6788 + 1u))
                                {
                                    _6919 = _6787;
                                    continue;
                                }
                                int _6791 = 0;
                                _6791 = _6787;
                                int _6926 = 0;
                                for (uint _6789 = _6788; _6789 < _5152; _6791 = _6926, _6789++)
                                {
                                    uint _5168 = _6789 + 1u;
                                    uint _5174 = (_5168 < _5152) ? _5168 : _6788;
                                    uint _5289 = _6789 / 2u;
                                    bvec2 _5299 = bvec2((_6789 % 2u) == 0u);
                                    vec2 _5180 = vec2(_5299.x ? _1869.uniforms.clip_polygon_points[_5289].xy.x : _1869.uniforms.clip_polygon_points[_5289].zw.x, _5299.y ? _1869.uniforms.clip_polygon_points[_5289].xy.y : _1869.uniforms.clip_polygon_points[_5289].zw.y) * _1869.uniforms.scale_factor;
                                    uint _5305 = _5174 / 2u;
                                    bvec2 _5315 = bvec2((_5174 % 2u) == 0u);
                                    vec2 _5186 = vec2(_5315.x ? _1869.uniforms.clip_polygon_points[_5305].xy.x : _1869.uniforms.clip_polygon_points[_5305].zw.x, _5315.y ? _1869.uniforms.clip_polygon_points[_5305].xy.y : _1869.uniforms.clip_polygon_points[_5305].zw.y) * _1869.uniforms.scale_factor;
                                    float _5188 = _5180.y;
                                    float _5190 = _4782.y;
                                    if (_5188 <= _5190)
                                    {
                                        float _5194 = _5186.y;
                                        int _6927 = 0;
                                        if (_5194 > _5190)
                                        {
                                            float _5202 = _5180.x;
                                            int _6928 = 0;
                                            if ((((_5186.x - _5202) * (_5190 - _5188)) - ((_4782.x - _5202) * (_5194 - _5188))) > 0.0)
                                            {
                                                _6928 = _6791 + 1;
                                            }
                                            else
                                            {
                                                _6928 = _6791;
                                            }
                                            _6927 = _6928;
                                        }
                                        else
                                        {
                                            _6927 = _6791;
                                        }
                                        _6926 = _6927;
                                    }
                                    else
                                    {
                                        float _5231 = _5186.y;
                                        int _6929 = 0;
                                        if (_5231 <= _5190)
                                        {
                                            float _5239 = _5180.x;
                                            int _6930 = 0;
                                            if ((((_5186.x - _5239) * (_5190 - _5188)) - ((_4782.x - _5239) * (_5231 - _5188))) < 0.0)
                                            {
                                                _6930 = _6791 - 1;
                                            }
                                            else
                                            {
                                                _6930 = _6791;
                                            }
                                            _6929 = _6930;
                                        }
                                        else
                                        {
                                            _6929 = _6791;
                                        }
                                        _6926 = _6929;
                                    }
                                }
                                _6919 = _6791;
                            }
                            _6806 = _6787 != 0;
                            break;
                        } while(false);
                        float _6808 = 0.0;
                        uint _6809 = 0u;
                        _6809 = 0u;
                        _6808 = uintBitsToFloat(0x7f800000u /* inf */);
                        uint _4799 = 0u;
                        float _6932 = 0.0;
                        for (uint _6807 = 0u; _6807 < _4767; _6809 = _4799, _6808 = _6932, _6807++)
                        {
                            _4799 = min(_1869.uniforms.clip_polygon_end_points[_6807 / 4u][_6807 % 4u], _4764);
                            if (_4799 <= (_6809 + 1u))
                            {
                                _6932 = _6808;
                                continue;
                            }
                            float _6812 = 0.0;
                            _6812 = _6808;
                            for (uint _6810 = _6809; _6810 < _4799; )
                            {
                                uint _4815 = _6810 + 1u;
                                uint _4821 = (_4815 < _4799) ? _4815 : _6809;
                                uint _5329 = _6810 / 2u;
                                bvec2 _5339 = bvec2((_6810 % 2u) == 0u);
                                vec2 _4827 = vec2(_5339.x ? _1869.uniforms.clip_polygon_points[_5329].xy.x : _1869.uniforms.clip_polygon_points[_5329].zw.x, _5339.y ? _1869.uniforms.clip_polygon_points[_5329].xy.y : _1869.uniforms.clip_polygon_points[_5329].zw.y) * _1869.uniforms.scale_factor;
                                uint _5345 = _4821 / 2u;
                                bvec2 _5355 = bvec2((_4821 % 2u) == 0u);
                                vec2 _5364 = (vec2(_5355.x ? _1869.uniforms.clip_polygon_points[_5345].xy.x : _1869.uniforms.clip_polygon_points[_5345].zw.x, _5355.y ? _1869.uniforms.clip_polygon_points[_5345].xy.y : _1869.uniforms.clip_polygon_points[_5345].zw.y) * _1869.uniforms.scale_factor) - _4827;
                                _6812 = min(_6812, length(_4782 - (_4827 + (_5364 * clamp(dot(_4782 - _4827, _5364) / max(dot(_5364, _5364), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                _6810++;
                                continue;
                            }
                            _6932 = _6812;
                        }
                        float _4858 = max(length(vec2(dFdxFine(_4573.x), dFdyFine(_4573.y))) * 0.5, 0.75);
                        _6825 = smoothstep(_4858, -_4858, _6806 ? (-_6808) : _6808);
                        break;
                    }
                    _6824 = 1.0;
                }
                _6823 = _6824;
            }
            float _4880 = max((abs(dFdxFine(_6823)) + abs(dFdyFine(_6823))) * 0.5, 0.5);
            _6825 = smoothstep(_4880, -_4880, _6823);
            break;
        } while(false);
        float _4589 = _6785 * _6825;
        SPIRV_CROSS_BRANCH
        if ((((true && (instances_1._data[input_instance_id].packed_flags == 0u)) && (instances_1._data[input_instance_id].border_width == 0.0)) && all(equal(instances_1._data[input_instance_id].border_widths, vec4(0.0)))) && (instances_1._data[input_instance_id].shadow_color.w == 0.0))
        {
            float _3579 = instances_1._data[input_instance_id].fill_color.w * _4565;
            vec4 _3594 = vec4(instances_1._data[input_instance_id].fill_color.xyz * _3579, _3579) * _4589;
            if (_3594.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _6918 = _3594;
            break;
        }
        vec4 _3605 = instances_1._data[input_instance_id].border_widths * _1869.uniforms.scale_factor;
        float _3607 = _3605.x;
        float _3609 = _3605.y;
        float _3612 = _3605.z;
        float _3615 = _3605.w;
        bool _3640 = false || (true && (!((instances_1._data[input_instance_id].packed_flags & 16777216u) != 0u)));
        float _6868 = 0.0;
        if (_3640 && (((((_3607 + _3609) + _3612) + _3615) > 0.0) && _3447))
        {
            vec4 _3702 = max(_3417 - vec4(max(_3607, _3615), max(_3607, _3609), max(_3612, _3609), max(_3612, _3615)), vec4(0.0));
            vec2 _3706 = input_local_pos - vec2((_3615 - _3609) * 0.5, (_3607 - _3612) * 0.5);
            bool _5394 = _3706.y < 0.0;
            float _5408 = (_3706.x < 0.0) ? (_5394 ? _3702.x : _3702.w) : (_5394 ? _3702.y : _3702.z);
            vec2 _5415 = (abs(_3706) - max(vec2(input_size.x - ((_3609 + _3615) * 0.5), input_size.y - ((_3607 + _3612) * 0.5)), vec2(0.0))) + vec2(_5408);
            _6868 = _4565 - smoothstep(_3511, _4563, (min(max(_5415.x, _5415.y), 0.0) + length(max(_5415, vec2(0.0)))) - _5408);
        }
        else
        {
            float _6869 = 0.0;
            if (_3640 && (_3432 > 0.0))
            {
                _6869 = _4565 - smoothstep(_3511, _4563, _6772 + _3432);
            }
            else
            {
                _6869 = 0.0;
            }
            _6868 = _6869;
        }
        uint _3803 = instances_1._data[input_instance_id].packed_flags & 255u;
        uint _3807 = (instances_1._data[input_instance_id].packed_flags >> 8u) & 255u;
        uint _3811 = (instances_1._data[input_instance_id].packed_flags >> 16u) & 255u;
        vec4 _7167 = vec4(0.0);
        if (true && (_4565 > 0.0))
        {
            vec4 _7148 = vec4(0.0);
            if (_3803 > 0u)
            {
                float _5642 = (instances_1._data[input_instance_id].shape_type == 3u) ? 0.0 : (((instances_1._data[input_instance_id].shadow_blur * 2.0) + abs(instances_1._data[input_instance_id].shadow_offset_x)) + abs(instances_1._data[input_instance_id].shadow_offset_y));
                float _6847 = 0.0;
                if ((instances_1._data[input_instance_id].packed_flags & 268435456u) != 0u)
                {
                    _6847 = _5642 + max(instances_1._data[input_instance_id].noise_scale, 0.0);
                }
                else
                {
                    _6847 = _5642;
                }
                float _6848 = 0.0;
                if ((instances_1._data[input_instance_id].packed_flags & 33554432u) != 0u)
                {
                    _6848 = max(_6847, ((shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].blur * 2.0) + abs(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_x)) + abs(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_y));
                }
                else
                {
                    _6848 = _6847;
                }
                float _5691 = _6848 + (1.0 / _1869.uniforms.scale_factor);
                vec2 _3984 = ((input_uv * (instances_1._data[input_instance_id].rect.zw + vec2(_5691 * 2.0))) - vec2(_5691)) / max(instances_1._data[input_instance_id].rect.zw, vec2(0.001000000047497451305389404296875));
                float _6849 = 0.0;
                if (_3803 == 4u)
                {
                    vec2 _3994 = vec2(0.5 + instances_1._data[input_instance_id].shadow_offset_x, 0.5 + instances_1._data[input_instance_id].shadow_offset_y);
                    float _6850 = 0.0;
                    if ((instances_1._data[input_instance_id].packed_flags & 536870912u) != 0u)
                    {
                        _6850 = length((_3984 - _3994) / max(vec2(instances_1._data[input_instance_id].noise_scale, instances_1._data[input_instance_id].noise_intensity), vec2(9.9999997473787516355514526367188e-05)));
                    }
                    else
                    {
                        _6850 = length(_3984 - _3994) * 2.0;
                    }
                    _6849 = _6850;
                }
                else
                {
                    float _6851 = 0.0;
                    if (_3803 == 5u)
                    {
                        _6851 = fract(((atan(_3984.y - 0.5, _3984.x - 0.5) - uintBitsToFloat(instances_1._data[input_instance_id]._ext_reserved)) * 0.15915493667125701904296875) + 0.5);
                    }
                    else
                    {
                        vec2 _4041 = clamp(_3984, vec2(0.0), vec2(1.0));
                        float _6852 = 0.0;
                        if (_3803 == 1u)
                        {
                            _6852 = _4041.y;
                        }
                        else
                        {
                            float _6853 = 0.0;
                            if (_3803 == 2u)
                            {
                                _6853 = _4041.x;
                            }
                            else
                            {
                                _6853 = (_4041.x + _4041.y) * 0.5;
                            }
                            _6852 = _6853;
                        }
                        _6851 = _6852;
                    }
                    _6849 = _6851;
                }
                uint _4067 = (instances_1._data[input_instance_id].packed_flags >> 26u) & 3u;
                float _6854 = 0.0;
                if (_4067 == 1u)
                {
                    _6854 = fract(_6849);
                }
                else
                {
                    float _6855 = 0.0;
                    if (_4067 == 2u)
                    {
                        float _4079 = mod(abs(_6849), 2.0);
                        _6855 = (_4079 > 1.0) ? (2.0 - _4079) : _4079;
                    }
                    else
                    {
                        _6855 = clamp(_6849, 0.0, 1.0);
                    }
                    _6854 = _6855;
                }
                vec4 _7145 = vec4(0.0);
                if (instances_1._data[input_instance_id].gradient_stop_count > 0u)
                {
                    vec4 _6860 = vec4(0.0);
                    do
                    {
                        if (instances_1._data[input_instance_id].gradient_stop_count == 0u)
                        {
                            _6860 = vec4(0.0);
                            break;
                        }
                        if (instances_1._data[input_instance_id].gradient_stop_count > 16u)
                        {
                            _6860 = vec4(1.0, 0.0, 1.0, 1.0);
                            break;
                        }
                        if (instances_1._data[input_instance_id].gradient_stop_count == 1u)
                        {
                            _6860 = grad_stops_1._data[instances_1._data[input_instance_id].gradient_stop_offset].color;
                            break;
                        }
                        uint _5731 = (instances_1._data[input_instance_id].gradient_stop_offset + instances_1._data[input_instance_id].gradient_stop_count) - 1u;
                        float _5737 = clamp(_6854, grad_stops_1._data[instances_1._data[input_instance_id].gradient_stop_offset].position, grad_stops_1._data[_5731].position);
                        vec4 _6857 = vec4(0.0);
                        _6857 = grad_stops_1._data[_5731].color;
                        bool _7175 = false;
                        vec4 _6937 = vec4(0.0);
                        uint _6856 = 0u;
                        bool _6858 = false;
                        for (; _6856 < (instances_1._data[input_instance_id].gradient_stop_count - 1u); _6858 = _7175, _6857 = _6937, _6856++)
                        {
                            uint _5753 = instances_1._data[input_instance_id].gradient_stop_offset + _6856;
                            uint _5769 = _5753 + 1u;
                            bool _5793 = ((!_6858) && (_5737 >= grad_stops_1._data[_5753].position)) && (_5737 <= grad_stops_1._data[_5769].position);
                            if (_5793)
                            {
                                float _5799 = grad_stops_1._data[_5769].position - grad_stops_1._data[_5753].position;
                                vec4 _5817 = mix(vec4(grad_stops_1._data[_5753].color.xyz * grad_stops_1._data[_5753].color.w, grad_stops_1._data[_5753].color.w), vec4(grad_stops_1._data[_5769].color.xyz * grad_stops_1._data[_5769].color.w, grad_stops_1._data[_5769].color.w), vec4((_5799 > 9.9999999747524270787835121154785e-07) ? ((_5737 - grad_stops_1._data[_5753].position) / _5799) : 0.0));
                                float _5856 = _5817.w;
                                vec4 _5869 = vec4(_5817.xyz / vec3(_5856), _5856);
                                bvec4 _5870 = bvec4(_5856 > 9.9999999747524270787835121154785e-07);
                                _6937 = vec4(_5870.x ? _5869.x : vec4(0.0).x, _5870.y ? _5869.y : vec4(0.0).y, _5870.z ? _5869.z : vec4(0.0).z, _5870.w ? _5869.w : vec4(0.0).w);
                            }
                            else
                            {
                                _6937 = _6857;
                            }
                            _7175 = _5793 ? true : _6858;
                        }
                        _6860 = _6857;
                        break;
                    } while(false);
                    _7145 = _6860;
                }
                else
                {
                    vec4 _4112 = mix(vec4(instances_1._data[input_instance_id].fill_color.xyz * instances_1._data[input_instance_id].fill_color.w, instances_1._data[input_instance_id].fill_color.w), vec4(instances_1._data[input_instance_id].gradient_to_color.xyz * instances_1._data[input_instance_id].gradient_to_color.w, instances_1._data[input_instance_id].gradient_to_color.w), vec4(_6854));
                    float _5901 = _4112.w;
                    vec4 _5914 = vec4(_4112.xyz / vec3(_5901), _5901);
                    bvec4 _5915 = bvec4(_5901 > 9.9999999747524270787835121154785e-07);
                    _7145 = vec4(_5915.x ? _5914.x : vec4(0.0).x, _5915.y ? _5914.y : vec4(0.0).y, _5915.z ? _5914.z : vec4(0.0).z, _5915.w ? _5914.w : vec4(0.0).w);
                }
                vec3 _4125 = clamp(_7145.xyz + vec3((float(_645[((uint(input_screen_pos.y) & 15u) * 16u) + (uint(input_screen_pos.x) & 15u)]) - 127.5) * 1.5378700481960549950599670410156e-05), vec3(0.0), vec3(1.0));
                vec4 _7104 = _7145;
                _7104.x = _4125.x;
                _7104.y = _4125.y;
                _7104.z = _4125.z;
                _7148 = _7104;
            }
            else
            {
                _7148 = instances_1._data[input_instance_id].fill_color;
            }
            vec4 _7149 = vec4(0.0);
            if ((_3807 > 0u) && (instances_1._data[input_instance_id].noise_scale > 0.0))
            {
                float _6861 = 0.0;
                if (_3807 == 1u)
                {
                    float _5959 = float(_3811);
                    vec2 _5965 = ((input_local_pos / vec2(_1869.uniforms.scale_factor)) / vec2(max(instances_1._data[input_instance_id].noise_scale, 0.001000000047497451305389404296875))) + vec2(_5959 * 17.299999237060546875, _5959 * 31.700000762939453125);
                    vec2 _5967 = floor(_5965);
                    vec2 _5969 = fract(_5965);
                    vec2 _5977 = (_5969 * _5969) * (vec2(3.0) - (_5969 * 2.0));
                    uint _6020 = uint(abs(_5967.y) * 1000.0) * 2654435761u;
                    uint _6032 = (_6020 ^ 61u) ^ (_6020 >> 16u);
                    uint _6036 = _6032 + (_6032 << 3u);
                    uint _6042 = (_6036 ^ (_6036 >> 4u)) * 668265261u;
                    uint _6022 = uint(abs(_5967.x) * 1000.0) ^ (_6042 ^ (_6042 >> 15u));
                    uint _6054 = (_6022 ^ 61u) ^ (_6022 >> 16u);
                    uint _6058 = _6054 + (_6054 << 3u);
                    uint _6064 = (_6058 ^ (_6058 >> 4u)) * 668265261u;
                    vec2 _5981 = _5967 + vec2(1.0, 0.0);
                    uint _6088 = uint(abs(_5981.y) * 1000.0) * 2654435761u;
                    uint _6100 = (_6088 ^ 61u) ^ (_6088 >> 16u);
                    uint _6104 = _6100 + (_6100 << 3u);
                    uint _6110 = (_6104 ^ (_6104 >> 4u)) * 668265261u;
                    uint _6090 = uint(abs(_5981.x) * 1000.0) ^ (_6110 ^ (_6110 >> 15u));
                    uint _6122 = (_6090 ^ 61u) ^ (_6090 >> 16u);
                    uint _6126 = _6122 + (_6122 << 3u);
                    uint _6132 = (_6126 ^ (_6126 >> 4u)) * 668265261u;
                    vec2 _5984 = _5967 + vec2(0.0, 1.0);
                    uint _6156 = uint(abs(_5984.y) * 1000.0) * 2654435761u;
                    uint _6168 = (_6156 ^ 61u) ^ (_6156 >> 16u);
                    uint _6172 = _6168 + (_6168 << 3u);
                    uint _6178 = (_6172 ^ (_6172 >> 4u)) * 668265261u;
                    uint _6158 = uint(abs(_5984.x) * 1000.0) ^ (_6178 ^ (_6178 >> 15u));
                    uint _6190 = (_6158 ^ 61u) ^ (_6158 >> 16u);
                    uint _6194 = _6190 + (_6190 << 3u);
                    uint _6200 = (_6194 ^ (_6194 >> 4u)) * 668265261u;
                    vec2 _5987 = _5967 + vec2(1.0);
                    uint _6224 = uint(abs(_5987.y) * 1000.0) * 2654435761u;
                    uint _6236 = (_6224 ^ 61u) ^ (_6224 >> 16u);
                    uint _6240 = _6236 + (_6236 << 3u);
                    uint _6246 = (_6240 ^ (_6240 >> 4u)) * 668265261u;
                    uint _6226 = uint(abs(_5987.x) * 1000.0) ^ (_6246 ^ (_6246 >> 15u));
                    uint _6258 = (_6226 ^ 61u) ^ (_6226 >> 16u);
                    uint _6262 = _6258 + (_6258 << 3u);
                    uint _6268 = (_6262 ^ (_6262 >> 4u)) * 668265261u;
                    float _5992 = _5977.x;
                    _6861 = mix(mix(float(_6064 ^ (_6064 >> 15u)) * 2.3283064365386962890625e-10, float(_6132 ^ (_6132 >> 15u)) * 2.3283064365386962890625e-10, _5992), mix(float(_6200 ^ (_6200 >> 15u)) * 2.3283064365386962890625e-10, float(_6268 ^ (_6268 >> 15u)) * 2.3283064365386962890625e-10, _5992), _5977.y) - 0.5;
                }
                else
                {
                    float _6862 = 0.0;
                    if (_3807 == 2u)
                    {
                        uint _4166 = _3811 ^ (_1869.uniforms.frame_seed & 255u);
                        vec2 _6289 = floor(input_screen_pos) + vec2(float(_4166 & 255u) * 3.7000000476837158203125, float((_4166 >> 8u) & 255u) * 5.099999904632568359375);
                        uint _6310 = uint(abs(_6289.y) * 1000.0) * 2654435761u;
                        uint _6322 = (_6310 ^ 61u) ^ (_6310 >> 16u);
                        uint _6326 = _6322 + (_6322 << 3u);
                        uint _6332 = (_6326 ^ (_6326 >> 4u)) * 668265261u;
                        uint _6312 = uint(abs(_6289.x) * 1000.0) ^ (_6332 ^ (_6332 >> 15u));
                        uint _6344 = (_6312 ^ 61u) ^ (_6312 >> 16u);
                        uint _6348 = _6344 + (_6344 << 3u);
                        uint _6354 = (_6348 ^ (_6348 >> 4u)) * 668265261u;
                        _6862 = (float(_6354 ^ (_6354 >> 15u)) * 2.3283064365386962890625e-10) - 0.5;
                    }
                    else
                    {
                        _6862 = 0.0;
                    }
                    _6861 = _6862;
                }
                float _4177 = _6861 * instances_1._data[input_instance_id].noise_intensity;
                _7149 = clamp(_7148 + vec4(_4177, _4177, _4177, 0.0), vec4(0.0), vec4(1.0));
            }
            else
            {
                _7149 = _7148;
            }
            float _4191 = _7149.w * _4565;
            _7167 = vec4(_7149.xyz * _4191, _4191) * 1.0;
        }
        else
        {
            _7167 = vec4(0.0);
        }
        vec4 _7168 = vec4(0.0);
        if (_3640 && (_6868 > 0.0))
        {
            float _4263 = instances_1._data[input_instance_id].border_color.w * _6868;
            _7168 = _7167 + (vec4(instances_1._data[input_instance_id].border_color.xyz * _4263, _4263) * (1.0 - _7167.w));
        }
        else
        {
            _7168 = _7167;
        }
        vec4 _4283 = _7168 * _4589;
        if (_4283.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _6918 = _4283;
        break;
    } while(false);
    _entryPointOutput = _6918;
}

