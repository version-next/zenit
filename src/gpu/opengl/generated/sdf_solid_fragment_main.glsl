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

layout(binding = 0, std140) uniform Params
{
    Uniforms uniforms;
} _1883;

layout(location = 0) in vec2 input_local_pos;
layout(location = 1) in vec2 input_size;
layout(location = 3) in vec2 input_screen_pos;
layout(location = 4) in vec4 input_rect_clip;
layout(location = 6) flat in vec4 input_solid_fill;
layout(location = 7) flat in vec4 input_solid_border;
layout(location = 8) flat in vec4 input_solid_radii;
layout(location = 9) flat in vec4 input_solid_widths;
layout(location = 10) flat in vec3 input_solid_metrics;
layout(location = 11) flat in uint input_solid_shape;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _7010 = vec4(0.0);
    do
    {
        vec4 _3441 = input_solid_radii * _1883.uniforms.scale_factor;
        float _3456 = input_solid_metrics.x * _1883.uniforms.scale_factor;
        bool _3471 = input_solid_shape == 0u;
        float _6864 = 0.0;
        if (_3471)
        {
            bool _4326 = input_local_pos.y < 0.0;
            float _4340 = (input_local_pos.x < 0.0) ? (_4326 ? _3441.x : _3441.w) : (_4326 ? _3441.y : _3441.z);
            vec2 _4347 = (abs(input_local_pos) - input_size) + vec2(_4340);
            _6864 = (min(max(_4347.x, _4347.y), 0.0) + length(max(_4347, vec2(0.0)))) - _4340;
        }
        else
        {
            float _6865 = 0.0;
            if (input_solid_shape == 1u)
            {
                _6865 = length(input_local_pos) - min(input_size.x, input_size.y);
            }
            else
            {
                float _6866 = 0.0;
                if (input_solid_shape == 2u)
                {
                    _6866 = abs(input_local_pos.y) - _3441.x;
                }
                else
                {
                    float _6867 = 0.0;
                    if (input_solid_shape == 3u)
                    {
                        float _3512 = _3441.x;
                        float _6863 = 0.0;
                        do
                        {
                            float _4389 = _3456 * 0.5;
                            float _4399 = abs(length(input_local_pos) - (_3512 - _4389)) - _4389;
                            float _4403 = clamp(input_solid_metrics.z - input_solid_metrics.y, 0.0, 6.283185482025146484375);
                            if (_4403 >= 6.283085346221923828125)
                            {
                                _6863 = _4399;
                                break;
                            }
                            if (_4403 <= 0.0)
                            {
                                _6863 = max(_4399, 0.0) + 1.0;
                                break;
                            }
                            float _4419 = max(_3512 - _3456, 0.0);
                            vec2 _4468 = vec2(cos(input_solid_metrics.y), sin(input_solid_metrics.y));
                            float _4475 = _3512 - _4419;
                            vec2 _4476 = _4468 * _4475;
                            vec2 _4479 = input_local_pos - (_4468 * _4419);
                            float _4427 = input_solid_metrics.y + _4403;
                            vec2 _4504 = vec2(cos(_4427), sin(_4427));
                            vec2 _4512 = _4504 * _4475;
                            vec2 _4515 = input_local_pos - (_4504 * _4419);
                            float _4432 = min(length(_4479 - (_4476 * clamp(dot(_4479, _4476) / max(dot(_4476, _4476), 9.9999999747524270787835121154785e-07), 0.0, 1.0))), length(_4515 - (_4512 * clamp(dot(_4515, _4512) / max(dot(_4512, _4512), 9.9999999747524270787835121154785e-07), 0.0, 1.0))));
                            float _4440 = atan(input_local_pos.y, input_local_pos.x) - input_solid_metrics.y;
                            _6863 = ((_4440 - (floor(_4440 * 0.15915493667125701904296875) * 6.283185482025146484375)) <= _4403) ? max(_4399, -_4432) : _4432;
                            break;
                        } while(false);
                        _6867 = _6863;
                    }
                    else
                    {
                        float _6868 = 0.0;
                        if (input_solid_shape == 4u)
                        {
                            float _6862 = 0.0;
                            do
                            {
                                vec2 _4540 = max(input_size, vec2(0.001000000047497451305389404296875));
                                float _4545 = length(input_local_pos / _4540);
                                if (_4545 < 9.9999999747524270787835121154785e-07)
                                {
                                    _6862 = -min(_4540.x, _4540.y);
                                    break;
                                }
                                _6862 = (_4545 - 1.0) / max(length(input_local_pos / (_4540 * _4540)) / _4545, 9.9999999747524270787835121154785e-07);
                                break;
                            } while(false);
                            _6868 = _6862;
                        }
                        else
                        {
                            _6868 = 1.0;
                        }
                        _6867 = _6868;
                    }
                    _6866 = _6867;
                }
                _6865 = _6866;
            }
            _6864 = _6865;
        }
        float _4574 = dFdxFine(_6864);
        float _4576 = dFdyFine(_6864);
        float _3535 = max(length(vec2(_4574, _4576)) * 0.5, 0.5);
        float _4587 = -_3535;
        float _4589 = smoothstep(_3535, _4587, _6864);
        bvec2 _4596 = bvec2(_1883.uniforms.raster_clip_pos != 0u);
        vec2 _4597 = vec2(_4596.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4596.y ? gl_FragCoord.xy.y : input_screen_pos.y);
        float _6877 = 0.0;
        do
        {
            if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
            {
                _6877 = 1.0;
                break;
            }
            vec2 _4675 = abs(_4597 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1883.uniforms.scale_factor)) - ((input_rect_clip.zw * _1883.uniforms.scale_factor) * 0.5);
            float _4688 = min(max(_4675.x, _4675.y), 0.0) + length(max(_4675, vec2(0.0)));
            float _4661 = max((abs(dFdxFine(_4688)) + abs(dFdyFine(_4688))) * 0.5, 0.5);
            _6877 = smoothstep(_4661, -_4661, _4688);
            break;
        } while(false);
        float _6917 = 0.0;
        do
        {
            if (_1883.uniforms.clip_shape_kind == 0u)
            {
                _6917 = 1.0;
                break;
            }
            vec2 _4748 = (_1883.uniforms.clip_rect.xy + (_1883.uniforms.clip_rect.zw * 0.5)) * _1883.uniforms.scale_factor;
            vec2 _4755 = (_1883.uniforms.clip_rect.zw * _1883.uniforms.scale_factor) * 0.5;
            float _6915 = 0.0;
            if (_1883.uniforms.clip_shape_kind == 1u)
            {
                vec4 _4764 = _1883.uniforms.clip_radii * _1883.uniforms.scale_factor;
                vec2 _4767 = _4597 - _4748;
                bool _4921 = _4767.y < 0.0;
                float _4935 = (_4767.x < 0.0) ? (_4921 ? _4764.x : _4764.w) : (_4921 ? _4764.y : _4764.z);
                vec2 _4942 = (abs(_4767) - _4755) + vec2(_4935);
                _6915 = (min(max(_4942.x, _4942.y), 0.0) + length(max(_4942, vec2(0.0)))) - _4935;
            }
            else
            {
                float _6916 = 0.0;
                if (_1883.uniforms.clip_shape_kind == 2u)
                {
                    _6916 = length((_4597 - _4748) / max(_4755, vec2(0.001000000047497451305389404296875))) - 1.0;
                }
                else
                {
                    if (_1883.uniforms.clip_shape_kind == 3u)
                    {
                        uint _4788 = min(_1883.uniforms.clip_point_count, 32u);
                        uint _4791 = min(_1883.uniforms.clip_contour_count, 8u);
                        if ((_4788 < 3u) || (_4791 == 0u))
                        {
                            _6917 = 1.0;
                            break;
                        }
                        vec2 _4806 = _4597 - (_1883.uniforms.clip_rect.xy * _1883.uniforms.scale_factor);
                        bool _6898 = false;
                        do
                        {
                            if (_1883.uniforms.clip_fill_rule == 0u)
                            {
                                bool _6897 = false;
                                _6897 = false;
                                uint _5005 = 0u;
                                bool _7023 = false;
                                for (uint _6896 = 0u, _6907 = 0u; _6896 < _4791; _6907 = _5005, _6897 = _7023, _6896++)
                                {
                                    _5005 = min(_1883.uniforms.clip_polygon_end_points[_6896 / 4u][_6896 % 4u], _4788);
                                    if (_5005 <= (_6907 + 1u))
                                    {
                                        _7023 = _6897;
                                        continue;
                                    }
                                    bool _6910 = false;
                                    _6910 = _6897;
                                    bool _7028 = false;
                                    for (uint _6908 = _6907; _6908 < _5005; _6910 = _7028, _6908++)
                                    {
                                        uint _5021 = _6908 + 1u;
                                        uint _5027 = (_5021 < _5005) ? _5021 : _6907;
                                        uint _5120 = _6908 / 2u;
                                        bvec2 _5130 = bvec2((_6908 % 2u) == 0u);
                                        vec2 _5033 = vec2(_5130.x ? _1883.uniforms.clip_polygon_points[_5120].xy.x : _1883.uniforms.clip_polygon_points[_5120].zw.x, _5130.y ? _1883.uniforms.clip_polygon_points[_5120].xy.y : _1883.uniforms.clip_polygon_points[_5120].zw.y) * _1883.uniforms.scale_factor;
                                        uint _5136 = _5027 / 2u;
                                        bvec2 _5146 = bvec2((_5027 % 2u) == 0u);
                                        vec2 _5039 = vec2(_5146.x ? _1883.uniforms.clip_polygon_points[_5136].xy.x : _1883.uniforms.clip_polygon_points[_5136].zw.x, _5146.y ? _1883.uniforms.clip_polygon_points[_5136].xy.y : _1883.uniforms.clip_polygon_points[_5136].zw.y) * _1883.uniforms.scale_factor;
                                        float _5041 = _5039.y;
                                        float _5043 = _5033.y;
                                        float _5044 = _5041 - _5043;
                                        float _5056 = _4806.y;
                                        float _5069 = _5033.x;
                                        if (((_5043 > _5056) != (_5041 > _5056)) && (_4806.x < ((((_5039.x - _5069) * (_5056 - _5043)) / ((abs(_5044) < 9.9999997473787516355514526367188e-05) ? ((_5044 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5044)) + _5069)))
                                        {
                                            _7028 = !_6910;
                                        }
                                        else
                                        {
                                            _7028 = _6910;
                                        }
                                    }
                                    _7023 = _6910;
                                }
                                _6898 = _6897;
                                break;
                            }
                            int _6879 = 0;
                            _6879 = 0;
                            uint _5176 = 0u;
                            int _7011 = 0;
                            for (uint _6878 = 0u, _6880 = 0u; _6878 < _4791; _6880 = _5176, _6879 = _7011, _6878++)
                            {
                                _5176 = min(_1883.uniforms.clip_polygon_end_points[_6878 / 4u][_6878 % 4u], _4788);
                                if (_5176 <= (_6880 + 1u))
                                {
                                    _7011 = _6879;
                                    continue;
                                }
                                int _6883 = 0;
                                _6883 = _6879;
                                int _7018 = 0;
                                for (uint _6881 = _6880; _6881 < _5176; _6883 = _7018, _6881++)
                                {
                                    uint _5192 = _6881 + 1u;
                                    uint _5198 = (_5192 < _5176) ? _5192 : _6880;
                                    uint _5313 = _6881 / 2u;
                                    bvec2 _5323 = bvec2((_6881 % 2u) == 0u);
                                    vec2 _5204 = vec2(_5323.x ? _1883.uniforms.clip_polygon_points[_5313].xy.x : _1883.uniforms.clip_polygon_points[_5313].zw.x, _5323.y ? _1883.uniforms.clip_polygon_points[_5313].xy.y : _1883.uniforms.clip_polygon_points[_5313].zw.y) * _1883.uniforms.scale_factor;
                                    uint _5329 = _5198 / 2u;
                                    bvec2 _5339 = bvec2((_5198 % 2u) == 0u);
                                    vec2 _5210 = vec2(_5339.x ? _1883.uniforms.clip_polygon_points[_5329].xy.x : _1883.uniforms.clip_polygon_points[_5329].zw.x, _5339.y ? _1883.uniforms.clip_polygon_points[_5329].xy.y : _1883.uniforms.clip_polygon_points[_5329].zw.y) * _1883.uniforms.scale_factor;
                                    float _5212 = _5204.y;
                                    float _5214 = _4806.y;
                                    if (_5212 <= _5214)
                                    {
                                        float _5218 = _5210.y;
                                        int _7019 = 0;
                                        if (_5218 > _5214)
                                        {
                                            float _5226 = _5204.x;
                                            int _7020 = 0;
                                            if ((((_5210.x - _5226) * (_5214 - _5212)) - ((_4806.x - _5226) * (_5218 - _5212))) > 0.0)
                                            {
                                                _7020 = _6883 + 1;
                                            }
                                            else
                                            {
                                                _7020 = _6883;
                                            }
                                            _7019 = _7020;
                                        }
                                        else
                                        {
                                            _7019 = _6883;
                                        }
                                        _7018 = _7019;
                                    }
                                    else
                                    {
                                        float _5255 = _5210.y;
                                        int _7021 = 0;
                                        if (_5255 <= _5214)
                                        {
                                            float _5263 = _5204.x;
                                            int _7022 = 0;
                                            if ((((_5210.x - _5263) * (_5214 - _5212)) - ((_4806.x - _5263) * (_5255 - _5212))) < 0.0)
                                            {
                                                _7022 = _6883 - 1;
                                            }
                                            else
                                            {
                                                _7022 = _6883;
                                            }
                                            _7021 = _7022;
                                        }
                                        else
                                        {
                                            _7021 = _6883;
                                        }
                                        _7018 = _7021;
                                    }
                                }
                                _7011 = _6883;
                            }
                            _6898 = _6879 != 0;
                            break;
                        } while(false);
                        float _6900 = 0.0;
                        uint _6901 = 0u;
                        _6901 = 0u;
                        _6900 = uintBitsToFloat(0x7f800000u /* inf */);
                        uint _4823 = 0u;
                        float _7024 = 0.0;
                        for (uint _6899 = 0u; _6899 < _4791; _6901 = _4823, _6900 = _7024, _6899++)
                        {
                            _4823 = min(_1883.uniforms.clip_polygon_end_points[_6899 / 4u][_6899 % 4u], _4788);
                            if (_4823 <= (_6901 + 1u))
                            {
                                _7024 = _6900;
                                continue;
                            }
                            float _6904 = 0.0;
                            _6904 = _6900;
                            for (uint _6902 = _6901; _6902 < _4823; )
                            {
                                uint _4839 = _6902 + 1u;
                                uint _4845 = (_4839 < _4823) ? _4839 : _6901;
                                uint _5353 = _6902 / 2u;
                                bvec2 _5363 = bvec2((_6902 % 2u) == 0u);
                                vec2 _4851 = vec2(_5363.x ? _1883.uniforms.clip_polygon_points[_5353].xy.x : _1883.uniforms.clip_polygon_points[_5353].zw.x, _5363.y ? _1883.uniforms.clip_polygon_points[_5353].xy.y : _1883.uniforms.clip_polygon_points[_5353].zw.y) * _1883.uniforms.scale_factor;
                                uint _5369 = _4845 / 2u;
                                bvec2 _5379 = bvec2((_4845 % 2u) == 0u);
                                vec2 _5388 = (vec2(_5379.x ? _1883.uniforms.clip_polygon_points[_5369].xy.x : _1883.uniforms.clip_polygon_points[_5369].zw.x, _5379.y ? _1883.uniforms.clip_polygon_points[_5369].xy.y : _1883.uniforms.clip_polygon_points[_5369].zw.y) * _1883.uniforms.scale_factor) - _4851;
                                _6904 = min(_6904, length(_4806 - (_4851 + (_5388 * clamp(dot(_4806 - _4851, _5388) / max(dot(_5388, _5388), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                _6902++;
                                continue;
                            }
                            _7024 = _6904;
                        }
                        float _4882 = max(length(vec2(dFdxFine(_4597.x), dFdyFine(_4597.y))) * 0.5, 0.75);
                        _6917 = smoothstep(_4882, -_4882, _6898 ? (-_6900) : _6900);
                        break;
                    }
                    _6916 = 1.0;
                }
                _6915 = _6916;
            }
            float _4904 = max((abs(dFdxFine(_6915)) + abs(dFdyFine(_6915))) * 0.5, 0.5);
            _6917 = smoothstep(_4904, -_4904, _6915);
            break;
        } while(false);
        float _4613 = _6877 * _6917;
        SPIRV_CROSS_BRANCH
        if (((true && (input_solid_metrics.x == 0.0)) && all(equal(input_solid_widths, vec4(0.0)))) && true)
        {
            float _3603 = input_solid_fill.w * _4589;
            vec4 _3618 = vec4(input_solid_fill.xyz * _3603, _3603) * _4613;
            if (_3618.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _7010 = _3618;
            break;
        }
        vec4 _3629 = input_solid_widths * _1883.uniforms.scale_factor;
        float _3631 = _3629.x;
        float _3633 = _3629.y;
        float _3636 = _3629.z;
        float _3639 = _3629.w;
        float _6960 = 0.0;
        if (true && (((((_3631 + _3633) + _3636) + _3639) > 0.0) && _3471))
        {
            vec4 _3726 = max(_3441 - vec4(max(_3631, _3639), max(_3631, _3633), max(_3636, _3633), max(_3636, _3639)), vec4(0.0));
            vec2 _3730 = input_local_pos - vec2((_3639 - _3633) * 0.5, (_3631 - _3636) * 0.5);
            bool _5418 = _3730.y < 0.0;
            float _5432 = (_3730.x < 0.0) ? (_5418 ? _3726.x : _3726.w) : (_5418 ? _3726.y : _3726.z);
            vec2 _5439 = (abs(_3730) - max(vec2(input_size.x - ((_3633 + _3639) * 0.5), input_size.y - ((_3631 + _3636) * 0.5)), vec2(0.0))) + vec2(_5432);
            _6960 = _4589 - smoothstep(_3535, _4587, (min(max(_5439.x, _5439.y), 0.0) + length(max(_5439, vec2(0.0)))) - _5432);
        }
        else
        {
            float _6961 = 0.0;
            if (true && (_3456 > 0.0))
            {
                _6961 = _4589 - smoothstep(_3535, _4587, _6864 + _3456);
            }
            else
            {
                _6961 = 0.0;
            }
            _6960 = _6961;
        }
        vec4 _7198 = vec4(0.0);
        if (_4589 > 0.0)
        {
            float _3771 = input_solid_fill.w * _4589;
            _7198 = vec4(input_solid_fill.xyz * _3771, _3771) * 1.0;
        }
        else
        {
            _7198 = vec4(0.0);
        }
        vec4 _7199 = vec4(0.0);
        if (_6960 > 0.0)
        {
            float _3797 = input_solid_border.w * _6960;
            _7199 = _7198 + (vec4(input_solid_border.xyz * _3797, _3797) * (1.0 - _7198.w));
        }
        else
        {
            _7199 = _7198;
        }
        vec4 _3817 = _7199 * _4613;
        if (_3817.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _7010 = _3817;
        break;
    } while(false);
    _entryPointOutput = _7010;
}

