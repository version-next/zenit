#version 430
#extension GL_ARB_derivative_control : require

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
    vec4 _3425 = instances_1._data[input_instance_id].corner_radii * _1869.uniforms.scale_factor;
    float _3440 = instances_1._data[input_instance_id].border_width * _1869.uniforms.scale_factor;
    bool _4310 = input_local_pos.y < 0.0;
    float _4312 = _3425.x;
    float _4314 = _3425.w;
    float _4320 = _3425.y;
    float _4322 = _3425.z;
    float _4324 = (input_local_pos.x < 0.0) ? (_4310 ? _4312 : _4314) : (_4310 ? _4320 : _4322);
    vec2 _4331 = (abs(input_local_pos) - input_size) + vec2(_4324);
    float _4343 = (min(max(_4331.x, _4331.y), 0.0) + length(max(_4331, vec2(0.0)))) - _4324;
    float _4558 = dFdxFine(_4343);
    float _4560 = dFdyFine(_4343);
    float _3519 = max(length(vec2(_4558, _4560)) * 0.5, 0.5);
    float _4571 = -_3519;
    float _4573 = smoothstep(_3519, _4571, _4343);
    bvec2 _4580 = bvec2(_1869.uniforms.raster_clip_pos != 0u);
    vec2 _4581 = vec2(_4580.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4580.y ? gl_FragCoord.xy.y : input_screen_pos.y);
    float _6831 = 0.0;
    do
    {
        if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
        {
            _6831 = 1.0;
            break;
        }
        vec2 _4659 = abs(_4581 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1869.uniforms.scale_factor)) - ((input_rect_clip.zw * _1869.uniforms.scale_factor) * 0.5);
        float _4672 = min(max(_4659.x, _4659.y), 0.0) + length(max(_4659, vec2(0.0)));
        float _4645 = max((abs(dFdxFine(_4672)) + abs(dFdyFine(_4672))) * 0.5, 0.5);
        _6831 = smoothstep(_4645, -_4645, _4672);
        break;
    } while(false);
    float _6871 = 0.0;
    do
    {
        if (_1869.uniforms.clip_shape_kind == 0u)
        {
            _6871 = 1.0;
            break;
        }
        vec2 _4732 = (_1869.uniforms.clip_rect.xy + (_1869.uniforms.clip_rect.zw * 0.5)) * _1869.uniforms.scale_factor;
        vec2 _4739 = (_1869.uniforms.clip_rect.zw * _1869.uniforms.scale_factor) * 0.5;
        float _6869 = 0.0;
        if (_1869.uniforms.clip_shape_kind == 1u)
        {
            vec4 _4748 = _1869.uniforms.clip_radii * _1869.uniforms.scale_factor;
            vec2 _4751 = _4581 - _4732;
            bool _4905 = _4751.y < 0.0;
            float _4919 = (_4751.x < 0.0) ? (_4905 ? _4748.x : _4748.w) : (_4905 ? _4748.y : _4748.z);
            vec2 _4926 = (abs(_4751) - _4739) + vec2(_4919);
            _6869 = (min(max(_4926.x, _4926.y), 0.0) + length(max(_4926, vec2(0.0)))) - _4919;
        }
        else
        {
            float _6870 = 0.0;
            if (_1869.uniforms.clip_shape_kind == 2u)
            {
                _6870 = length((_4581 - _4732) / max(_4739, vec2(0.001000000047497451305389404296875))) - 1.0;
            }
            else
            {
                if (_1869.uniforms.clip_shape_kind == 3u)
                {
                    uint _4772 = min(_1869.uniforms.clip_point_count, 32u);
                    uint _4775 = min(_1869.uniforms.clip_contour_count, 8u);
                    if ((_4772 < 3u) || (_4775 == 0u))
                    {
                        _6871 = 1.0;
                        break;
                    }
                    vec2 _4790 = _4581 - (_1869.uniforms.clip_rect.xy * _1869.uniforms.scale_factor);
                    bool _6852 = false;
                    do
                    {
                        if (_1869.uniforms.clip_fill_rule == 0u)
                        {
                            bool _6851 = false;
                            _6851 = false;
                            uint _4989 = 0u;
                            bool _6977 = false;
                            for (uint _6850 = 0u, _6861 = 0u; _6850 < _4775; _6861 = _4989, _6851 = _6977, _6850++)
                            {
                                _4989 = min(_1869.uniforms.clip_polygon_end_points[_6850 / 4u][_6850 % 4u], _4772);
                                if (_4989 <= (_6861 + 1u))
                                {
                                    _6977 = _6851;
                                    continue;
                                }
                                bool _6864 = false;
                                _6864 = _6851;
                                bool _6982 = false;
                                for (uint _6862 = _6861; _6862 < _4989; _6864 = _6982, _6862++)
                                {
                                    uint _5005 = _6862 + 1u;
                                    uint _5011 = (_5005 < _4989) ? _5005 : _6861;
                                    uint _5104 = _6862 / 2u;
                                    bvec2 _5114 = bvec2((_6862 % 2u) == 0u);
                                    vec2 _5017 = vec2(_5114.x ? _1869.uniforms.clip_polygon_points[_5104].xy.x : _1869.uniforms.clip_polygon_points[_5104].zw.x, _5114.y ? _1869.uniforms.clip_polygon_points[_5104].xy.y : _1869.uniforms.clip_polygon_points[_5104].zw.y) * _1869.uniforms.scale_factor;
                                    uint _5120 = _5011 / 2u;
                                    bvec2 _5130 = bvec2((_5011 % 2u) == 0u);
                                    vec2 _5023 = vec2(_5130.x ? _1869.uniforms.clip_polygon_points[_5120].xy.x : _1869.uniforms.clip_polygon_points[_5120].zw.x, _5130.y ? _1869.uniforms.clip_polygon_points[_5120].xy.y : _1869.uniforms.clip_polygon_points[_5120].zw.y) * _1869.uniforms.scale_factor;
                                    float _5025 = _5023.y;
                                    float _5027 = _5017.y;
                                    float _5028 = _5025 - _5027;
                                    float _5040 = _4790.y;
                                    float _5053 = _5017.x;
                                    if (((_5027 > _5040) != (_5025 > _5040)) && (_4790.x < ((((_5023.x - _5053) * (_5040 - _5027)) / ((abs(_5028) < 9.9999997473787516355514526367188e-05) ? ((_5028 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5028)) + _5053)))
                                    {
                                        _6982 = !_6864;
                                    }
                                    else
                                    {
                                        _6982 = _6864;
                                    }
                                }
                                _6977 = _6864;
                            }
                            _6852 = _6851;
                            break;
                        }
                        int _6833 = 0;
                        _6833 = 0;
                        uint _5160 = 0u;
                        int _6965 = 0;
                        for (uint _6832 = 0u, _6834 = 0u; _6832 < _4775; _6834 = _5160, _6833 = _6965, _6832++)
                        {
                            _5160 = min(_1869.uniforms.clip_polygon_end_points[_6832 / 4u][_6832 % 4u], _4772);
                            if (_5160 <= (_6834 + 1u))
                            {
                                _6965 = _6833;
                                continue;
                            }
                            int _6837 = 0;
                            _6837 = _6833;
                            int _6972 = 0;
                            for (uint _6835 = _6834; _6835 < _5160; _6837 = _6972, _6835++)
                            {
                                uint _5176 = _6835 + 1u;
                                uint _5182 = (_5176 < _5160) ? _5176 : _6834;
                                uint _5297 = _6835 / 2u;
                                bvec2 _5307 = bvec2((_6835 % 2u) == 0u);
                                vec2 _5188 = vec2(_5307.x ? _1869.uniforms.clip_polygon_points[_5297].xy.x : _1869.uniforms.clip_polygon_points[_5297].zw.x, _5307.y ? _1869.uniforms.clip_polygon_points[_5297].xy.y : _1869.uniforms.clip_polygon_points[_5297].zw.y) * _1869.uniforms.scale_factor;
                                uint _5313 = _5182 / 2u;
                                bvec2 _5323 = bvec2((_5182 % 2u) == 0u);
                                vec2 _5194 = vec2(_5323.x ? _1869.uniforms.clip_polygon_points[_5313].xy.x : _1869.uniforms.clip_polygon_points[_5313].zw.x, _5323.y ? _1869.uniforms.clip_polygon_points[_5313].xy.y : _1869.uniforms.clip_polygon_points[_5313].zw.y) * _1869.uniforms.scale_factor;
                                float _5196 = _5188.y;
                                float _5198 = _4790.y;
                                if (_5196 <= _5198)
                                {
                                    float _5202 = _5194.y;
                                    int _6973 = 0;
                                    if (_5202 > _5198)
                                    {
                                        float _5210 = _5188.x;
                                        int _6974 = 0;
                                        if ((((_5194.x - _5210) * (_5198 - _5196)) - ((_4790.x - _5210) * (_5202 - _5196))) > 0.0)
                                        {
                                            _6974 = _6837 + 1;
                                        }
                                        else
                                        {
                                            _6974 = _6837;
                                        }
                                        _6973 = _6974;
                                    }
                                    else
                                    {
                                        _6973 = _6837;
                                    }
                                    _6972 = _6973;
                                }
                                else
                                {
                                    float _5239 = _5194.y;
                                    int _6975 = 0;
                                    if (_5239 <= _5198)
                                    {
                                        float _5247 = _5188.x;
                                        int _6976 = 0;
                                        if ((((_5194.x - _5247) * (_5198 - _5196)) - ((_4790.x - _5247) * (_5239 - _5196))) < 0.0)
                                        {
                                            _6976 = _6837 - 1;
                                        }
                                        else
                                        {
                                            _6976 = _6837;
                                        }
                                        _6975 = _6976;
                                    }
                                    else
                                    {
                                        _6975 = _6837;
                                    }
                                    _6972 = _6975;
                                }
                            }
                            _6965 = _6837;
                        }
                        _6852 = _6833 != 0;
                        break;
                    } while(false);
                    float _6854 = 0.0;
                    uint _6855 = 0u;
                    _6855 = 0u;
                    _6854 = uintBitsToFloat(0x7f800000u /* inf */);
                    uint _4807 = 0u;
                    float _6978 = 0.0;
                    for (uint _6853 = 0u; _6853 < _4775; _6855 = _4807, _6854 = _6978, _6853++)
                    {
                        _4807 = min(_1869.uniforms.clip_polygon_end_points[_6853 / 4u][_6853 % 4u], _4772);
                        if (_4807 <= (_6855 + 1u))
                        {
                            _6978 = _6854;
                            continue;
                        }
                        float _6858 = 0.0;
                        _6858 = _6854;
                        for (uint _6856 = _6855; _6856 < _4807; )
                        {
                            uint _4823 = _6856 + 1u;
                            uint _4829 = (_4823 < _4807) ? _4823 : _6855;
                            uint _5337 = _6856 / 2u;
                            bvec2 _5347 = bvec2((_6856 % 2u) == 0u);
                            vec2 _4835 = vec2(_5347.x ? _1869.uniforms.clip_polygon_points[_5337].xy.x : _1869.uniforms.clip_polygon_points[_5337].zw.x, _5347.y ? _1869.uniforms.clip_polygon_points[_5337].xy.y : _1869.uniforms.clip_polygon_points[_5337].zw.y) * _1869.uniforms.scale_factor;
                            uint _5353 = _4829 / 2u;
                            bvec2 _5363 = bvec2((_4829 % 2u) == 0u);
                            vec2 _5372 = (vec2(_5363.x ? _1869.uniforms.clip_polygon_points[_5353].xy.x : _1869.uniforms.clip_polygon_points[_5353].zw.x, _5363.y ? _1869.uniforms.clip_polygon_points[_5353].xy.y : _1869.uniforms.clip_polygon_points[_5353].zw.y) * _1869.uniforms.scale_factor) - _4835;
                            _6858 = min(_6858, length(_4790 - (_4835 + (_5372 * clamp(dot(_4790 - _4835, _5372) / max(dot(_5372, _5372), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                            _6856++;
                            continue;
                        }
                        _6978 = _6858;
                    }
                    float _4866 = max(length(vec2(dFdxFine(_4581.x), dFdyFine(_4581.y))) * 0.5, 0.75);
                    _6871 = smoothstep(_4866, -_4866, _6852 ? (-_6854) : _6854);
                    break;
                }
                _6870 = 1.0;
            }
            _6869 = _6870;
        }
        float _4888 = max((abs(dFdxFine(_6869)) + abs(dFdyFine(_6869))) * 0.5, 0.5);
        _6871 = smoothstep(_4888, -_4888, _6869);
        break;
    } while(false);
    vec4 _3613 = instances_1._data[input_instance_id].border_widths * _1869.uniforms.scale_factor;
    float _3615 = _3613.x;
    float _3617 = _3613.y;
    float _3620 = _3613.z;
    float _3623 = _3613.w;
    bool _3642 = true && (_4573 > 0.0);
    float _6914 = 0.0;
    if (true && (((((_3615 + _3617) + _3620) + _3623) > 0.0) && true))
    {
        vec4 _3710 = max(_3425 - vec4(max(_3615, _3623), max(_3615, _3617), max(_3620, _3617), max(_3620, _3623)), vec4(0.0));
        vec2 _3714 = input_local_pos - vec2((_3623 - _3617) * 0.5, (_3615 - _3620) * 0.5);
        bool _5402 = _3714.y < 0.0;
        float _5416 = (_3714.x < 0.0) ? (_5402 ? _3710.x : _3710.w) : (_5402 ? _3710.y : _3710.z);
        vec2 _5423 = (abs(_3714) - max(vec2(input_size.x - ((_3617 + _3623) * 0.5), input_size.y - ((_3615 + _3620) * 0.5)), vec2(0.0))) + vec2(_5416);
        _6914 = _4573 - smoothstep(_3519, _4571, (min(max(_5423.x, _5423.y), 0.0) + length(max(_5423, vec2(0.0)))) - _5416);
    }
    else
    {
        float _6915 = 0.0;
        if (true && (_3440 > 0.0))
        {
            _6915 = _4573 - smoothstep(_3519, _4571, _4343 + _3440);
        }
        else
        {
            _6915 = 0.0;
        }
        _6914 = _6915;
    }
    vec4 _7157 = vec4(0.0);
    if (_3642)
    {
        float _4199 = instances_1._data[input_instance_id].fill_color.w * _4573;
        _7157 = vec4(instances_1._data[input_instance_id].fill_color.xyz * _4199, _4199) * 1.0;
    }
    else
    {
        _7157 = vec4(0.0);
    }
    vec4 _7158 = vec4(0.0);
    if (_3642)
    {
        vec2 _4222 = input_local_pos - (vec2(instances_1._data[input_instance_id].shadow_offset_x, instances_1._data[input_instance_id].shadow_offset_y) * _1869.uniforms.scale_factor);
        bool _6426 = _4222.y < 0.0;
        float _6440 = (_4222.x < 0.0) ? (_6426 ? _4312 : _4314) : (_6426 ? _4320 : _4322);
        vec2 _6447 = (abs(_4222) - input_size) + vec2(_6440);
        float _4243 = instances_1._data[input_instance_id].shadow_color.w * (_4573 * smoothstep(-max(instances_1._data[input_instance_id].shadow_blur * _1869.uniforms.scale_factor, 1.0), 0.0, (min(max(_6447.x, _6447.y), 0.0) + length(max(_6447, vec2(0.0)))) - _6440));
        _7158 = _7157 + (vec4(instances_1._data[input_instance_id].shadow_color.xyz * _4243, _4243) * (1.0 - _7157.w));
    }
    else
    {
        _7158 = _7157;
    }
    vec4 _7159 = vec4(0.0);
    if (true && (_6914 > 0.0))
    {
        float _4271 = instances_1._data[input_instance_id].border_color.w * _6914;
        _7159 = _7158 + (vec4(instances_1._data[input_instance_id].border_color.xyz * _4271, _4271) * (1.0 - _7158.w));
    }
    else
    {
        _7159 = _7158;
    }
    vec4 _4291 = _7159 * (_6831 * _6871);
    if (_4291.w < 0.001000000047497451305389404296875)
    {
        discard;
    }
    _entryPointOutput = _4291;
}

