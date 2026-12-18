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

layout(binding = 1, std430) readonly buffer instances
{
    InstanceData _data[];
} instances_1;

layout(location = 0) in vec2 input_local_pos;
layout(location = 1) in vec2 input_size;
layout(location = 3) in vec2 input_screen_pos;
layout(location = 4) in vec4 input_rect_clip;
layout(location = 5) flat in uint input_instance_id;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _3417 = instances_1._data[input_instance_id].corner_radii * _1869.uniforms.scale_factor;
    float _3436 = instances_1._data[input_instance_id].shadow_blur * _1869.uniforms.scale_factor;
    vec2 _3443 = vec2(instances_1._data[input_instance_id].shadow_offset_x, instances_1._data[input_instance_id].shadow_offset_y) * _1869.uniforms.scale_factor;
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
                    float _3484 = instances_1._data[input_instance_id].border_width * _1869.uniforms.scale_factor;
                    float _3488 = _3417.x;
                    float _6771 = 0.0;
                    do
                    {
                        float _4365 = _3484 * 0.5;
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
                        float _4395 = max(_3488 - _3484, 0.0);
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
    float _4565 = smoothstep(_3511, -_3511, _6772);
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
    bool _3815 = (instances_1._data[input_instance_id].packed_flags & 33554432u) != 0u;
    vec4 _7067 = vec4(0.0);
    _7067 = vec4(0.0);
    vec4 _7072 = vec4(0.0);
    SPIRV_CROSS_LOOP
    for (uint _6846 = 0u; _6846 < 2u; _7067 = _7072, _6846++)
    {
        bool _3823 = _6846 == 0u;
        if (true && (_3823 ? (_3436 > 0.0) : _3815))
        {
            vec2 _6893 = vec2(0.0);
            vec2 _6895 = vec2(0.0);
            vec4 _6898 = vec4(0.0);
            vec4 _6904 = vec4(0.0);
            float _6908 = 0.0;
            if (_3823)
            {
                float _3849 = ((instances_1._data[input_instance_id].packed_flags & 268435456u) != 0u) ? (instances_1._data[input_instance_id].noise_scale * _1869.uniforms.scale_factor) : 0.0;
                vec2 _6896 = vec2(0.0);
                vec4 _6899 = vec4(0.0);
                if (_3447)
                {
                    _6899 = max(_3417 + vec4(_3849), vec4(0.0));
                    _6896 = max(input_size + vec2(_3849), vec2(0.0));
                }
                else
                {
                    _6899 = _3417;
                    _6896 = input_size;
                }
                _6908 = _3436;
                _6904 = instances_1._data[input_instance_id].shadow_color;
                _6898 = _6899;
                _6895 = _6896;
                _6893 = _3443;
            }
            else
            {
                _6908 = shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].blur * _1869.uniforms.scale_factor;
                _6904 = shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].color;
                _6898 = _3417;
                _6895 = input_size;
                _6893 = vec2(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_x, shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_y) * _1869.uniforms.scale_factor;
            }
            vec2 _3914 = input_local_pos - _6893;
            float _6902 = 0.0;
            do
            {
                if (_3447)
                {
                    bool _5534 = _3914.y < 0.0;
                    float _5548 = (_3914.x < 0.0) ? (_5534 ? _6898.x : _6898.w) : (_5534 ? _6898.y : _6898.z);
                    vec2 _5555 = (abs(_3914) - _6895) + vec2(_5548);
                    _6902 = (min(max(_5555.x, _5555.y), 0.0) + length(max(_5555, vec2(0.0)))) - _5548;
                    break;
                }
                if (instances_1._data[input_instance_id].shape_type == 1u)
                {
                    _6902 = length(_3914) - min(_6895.x, _6895.y);
                    break;
                }
                if (instances_1._data[input_instance_id].shape_type == 4u)
                {
                    float _6901 = 0.0;
                    do
                    {
                        vec2 _5584 = max(_6895, vec2(0.001000000047497451305389404296875));
                        float _5589 = length(_3914 / _5584);
                        if (_5589 < 9.9999999747524270787835121154785e-07)
                        {
                            _6901 = -min(_5584.x, _5584.y);
                            break;
                        }
                        _6901 = (_5589 - 1.0) / max(length(_3914 / (_5584 * _5584)) / _5589, 9.9999999747524270787835121154785e-07);
                        break;
                    } while(false);
                    _6902 = _6901;
                    break;
                }
                _6902 = 1.0;
                break;
            } while(false);
            float _3931 = _6904.w * (smoothstep(_6908, -_6908, _6902) * (1.0 - _4565));
            _7072 = _7067 + (vec4(_6904.xyz * _3931, _3931) * (1.0 - _7067.w));
        }
        else
        {
            _7072 = _7067;
        }
    }
    vec4 _4283 = _7067 * (_6785 * _6825);
    if (_4283.w < 0.001000000047497451305389404296875)
    {
        discard;
    }
    _entryPointOutput = _4283;
}

