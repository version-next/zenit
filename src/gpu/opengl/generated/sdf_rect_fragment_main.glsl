#version 430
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
    vec4 _7075 = vec4(0.0);
    do
    {
        SPIRV_CROSS_BRANCH
        if (input_solid_shape == 99u)
        {
            if (input_solid_fill.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _7075 = vec4(input_solid_fill.xyz * input_solid_fill.w, input_solid_fill.w);
            break;
        }
        vec4 _7074 = vec4(0.0);
        do
        {
            vec4 _3498 = input_solid_radii * _1883.uniforms.scale_factor;
            float _3513 = input_solid_metrics.x * _1883.uniforms.scale_factor;
            bool _4383 = input_local_pos.y < 0.0;
            float _4397 = (input_local_pos.x < 0.0) ? (_4383 ? _3498.x : _3498.w) : (_4383 ? _3498.y : _3498.z);
            vec2 _4404 = (abs(input_local_pos) - input_size) + vec2(_4397);
            float _4416 = (min(max(_4404.x, _4404.y), 0.0) + length(max(_4404, vec2(0.0)))) - _4397;
            float _4631 = dFdxFine(_4416);
            float _4633 = dFdyFine(_4416);
            float _3592 = max(length(vec2(_4631, _4633)) * 0.5, 0.5);
            float _4644 = -_3592;
            float _4646 = smoothstep(_3592, _4644, _4416);
            bvec2 _4653 = bvec2(_1883.uniforms.raster_clip_pos != 0u);
            vec2 _4654 = vec2(_4653.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4653.y ? gl_FragCoord.xy.y : input_screen_pos.y);
            float _6941 = 0.0;
            do
            {
                if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
                {
                    _6941 = 1.0;
                    break;
                }
                vec2 _4732 = abs(_4654 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1883.uniforms.scale_factor)) - ((input_rect_clip.zw * _1883.uniforms.scale_factor) * 0.5);
                float _4745 = min(max(_4732.x, _4732.y), 0.0) + length(max(_4732, vec2(0.0)));
                float _4718 = max((abs(dFdxFine(_4745)) + abs(dFdyFine(_4745))) * 0.5, 0.5);
                _6941 = smoothstep(_4718, -_4718, _4745);
                break;
            } while(false);
            float _6981 = 0.0;
            do
            {
                if (_1883.uniforms.clip_shape_kind == 0u)
                {
                    _6981 = 1.0;
                    break;
                }
                vec2 _4805 = (_1883.uniforms.clip_rect.xy + (_1883.uniforms.clip_rect.zw * 0.5)) * _1883.uniforms.scale_factor;
                vec2 _4812 = (_1883.uniforms.clip_rect.zw * _1883.uniforms.scale_factor) * 0.5;
                float _6979 = 0.0;
                if (_1883.uniforms.clip_shape_kind == 1u)
                {
                    vec4 _4821 = _1883.uniforms.clip_radii * _1883.uniforms.scale_factor;
                    vec2 _4824 = _4654 - _4805;
                    bool _4978 = _4824.y < 0.0;
                    float _4992 = (_4824.x < 0.0) ? (_4978 ? _4821.x : _4821.w) : (_4978 ? _4821.y : _4821.z);
                    vec2 _4999 = (abs(_4824) - _4812) + vec2(_4992);
                    _6979 = (min(max(_4999.x, _4999.y), 0.0) + length(max(_4999, vec2(0.0)))) - _4992;
                }
                else
                {
                    float _6980 = 0.0;
                    if (_1883.uniforms.clip_shape_kind == 2u)
                    {
                        _6980 = length((_4654 - _4805) / max(_4812, vec2(0.001000000047497451305389404296875))) - 1.0;
                    }
                    else
                    {
                        if (_1883.uniforms.clip_shape_kind == 3u)
                        {
                            uint _4845 = min(_1883.uniforms.clip_point_count, 32u);
                            uint _4848 = min(_1883.uniforms.clip_contour_count, 8u);
                            if ((_4845 < 3u) || (_4848 == 0u))
                            {
                                _6981 = 1.0;
                                break;
                            }
                            vec2 _4863 = _4654 - (_1883.uniforms.clip_rect.xy * _1883.uniforms.scale_factor);
                            bool _6962 = false;
                            do
                            {
                                if (_1883.uniforms.clip_fill_rule == 0u)
                                {
                                    bool _6961 = false;
                                    _6961 = false;
                                    uint _5062 = 0u;
                                    bool _7088 = false;
                                    for (uint _6960 = 0u, _6971 = 0u; _6960 < _4848; _6971 = _5062, _6961 = _7088, _6960++)
                                    {
                                        _5062 = min(_1883.uniforms.clip_polygon_end_points[_6960 / 4u][_6960 % 4u], _4845);
                                        if (_5062 <= (_6971 + 1u))
                                        {
                                            _7088 = _6961;
                                            continue;
                                        }
                                        bool _6974 = false;
                                        _6974 = _6961;
                                        bool _7093 = false;
                                        for (uint _6972 = _6971; _6972 < _5062; _6974 = _7093, _6972++)
                                        {
                                            uint _5078 = _6972 + 1u;
                                            uint _5084 = (_5078 < _5062) ? _5078 : _6971;
                                            uint _5177 = _6972 / 2u;
                                            bvec2 _5187 = bvec2((_6972 % 2u) == 0u);
                                            vec2 _5090 = vec2(_5187.x ? _1883.uniforms.clip_polygon_points[_5177].xy.x : _1883.uniforms.clip_polygon_points[_5177].zw.x, _5187.y ? _1883.uniforms.clip_polygon_points[_5177].xy.y : _1883.uniforms.clip_polygon_points[_5177].zw.y) * _1883.uniforms.scale_factor;
                                            uint _5193 = _5084 / 2u;
                                            bvec2 _5203 = bvec2((_5084 % 2u) == 0u);
                                            vec2 _5096 = vec2(_5203.x ? _1883.uniforms.clip_polygon_points[_5193].xy.x : _1883.uniforms.clip_polygon_points[_5193].zw.x, _5203.y ? _1883.uniforms.clip_polygon_points[_5193].xy.y : _1883.uniforms.clip_polygon_points[_5193].zw.y) * _1883.uniforms.scale_factor;
                                            float _5098 = _5096.y;
                                            float _5100 = _5090.y;
                                            float _5101 = _5098 - _5100;
                                            float _5113 = _4863.y;
                                            float _5126 = _5090.x;
                                            if (((_5100 > _5113) != (_5098 > _5113)) && (_4863.x < ((((_5096.x - _5126) * (_5113 - _5100)) / ((abs(_5101) < 9.9999997473787516355514526367188e-05) ? ((_5101 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5101)) + _5126)))
                                            {
                                                _7093 = !_6974;
                                            }
                                            else
                                            {
                                                _7093 = _6974;
                                            }
                                        }
                                        _7088 = _6974;
                                    }
                                    _6962 = _6961;
                                    break;
                                }
                                int _6943 = 0;
                                _6943 = 0;
                                uint _5233 = 0u;
                                int _7076 = 0;
                                for (uint _6942 = 0u, _6944 = 0u; _6942 < _4848; _6944 = _5233, _6943 = _7076, _6942++)
                                {
                                    _5233 = min(_1883.uniforms.clip_polygon_end_points[_6942 / 4u][_6942 % 4u], _4845);
                                    if (_5233 <= (_6944 + 1u))
                                    {
                                        _7076 = _6943;
                                        continue;
                                    }
                                    int _6947 = 0;
                                    _6947 = _6943;
                                    int _7083 = 0;
                                    for (uint _6945 = _6944; _6945 < _5233; _6947 = _7083, _6945++)
                                    {
                                        uint _5249 = _6945 + 1u;
                                        uint _5255 = (_5249 < _5233) ? _5249 : _6944;
                                        uint _5370 = _6945 / 2u;
                                        bvec2 _5380 = bvec2((_6945 % 2u) == 0u);
                                        vec2 _5261 = vec2(_5380.x ? _1883.uniforms.clip_polygon_points[_5370].xy.x : _1883.uniforms.clip_polygon_points[_5370].zw.x, _5380.y ? _1883.uniforms.clip_polygon_points[_5370].xy.y : _1883.uniforms.clip_polygon_points[_5370].zw.y) * _1883.uniforms.scale_factor;
                                        uint _5386 = _5255 / 2u;
                                        bvec2 _5396 = bvec2((_5255 % 2u) == 0u);
                                        vec2 _5267 = vec2(_5396.x ? _1883.uniforms.clip_polygon_points[_5386].xy.x : _1883.uniforms.clip_polygon_points[_5386].zw.x, _5396.y ? _1883.uniforms.clip_polygon_points[_5386].xy.y : _1883.uniforms.clip_polygon_points[_5386].zw.y) * _1883.uniforms.scale_factor;
                                        float _5269 = _5261.y;
                                        float _5271 = _4863.y;
                                        if (_5269 <= _5271)
                                        {
                                            float _5275 = _5267.y;
                                            int _7084 = 0;
                                            if (_5275 > _5271)
                                            {
                                                float _5283 = _5261.x;
                                                int _7085 = 0;
                                                if ((((_5267.x - _5283) * (_5271 - _5269)) - ((_4863.x - _5283) * (_5275 - _5269))) > 0.0)
                                                {
                                                    _7085 = _6947 + 1;
                                                }
                                                else
                                                {
                                                    _7085 = _6947;
                                                }
                                                _7084 = _7085;
                                            }
                                            else
                                            {
                                                _7084 = _6947;
                                            }
                                            _7083 = _7084;
                                        }
                                        else
                                        {
                                            float _5312 = _5267.y;
                                            int _7086 = 0;
                                            if (_5312 <= _5271)
                                            {
                                                float _5320 = _5261.x;
                                                int _7087 = 0;
                                                if ((((_5267.x - _5320) * (_5271 - _5269)) - ((_4863.x - _5320) * (_5312 - _5269))) < 0.0)
                                                {
                                                    _7087 = _6947 - 1;
                                                }
                                                else
                                                {
                                                    _7087 = _6947;
                                                }
                                                _7086 = _7087;
                                            }
                                            else
                                            {
                                                _7086 = _6947;
                                            }
                                            _7083 = _7086;
                                        }
                                    }
                                    _7076 = _6947;
                                }
                                _6962 = _6943 != 0;
                                break;
                            } while(false);
                            float _6964 = 0.0;
                            uint _6965 = 0u;
                            _6965 = 0u;
                            _6964 = uintBitsToFloat(0x7f800000u /* inf */);
                            uint _4880 = 0u;
                            float _7089 = 0.0;
                            for (uint _6963 = 0u; _6963 < _4848; _6965 = _4880, _6964 = _7089, _6963++)
                            {
                                _4880 = min(_1883.uniforms.clip_polygon_end_points[_6963 / 4u][_6963 % 4u], _4845);
                                if (_4880 <= (_6965 + 1u))
                                {
                                    _7089 = _6964;
                                    continue;
                                }
                                float _6968 = 0.0;
                                _6968 = _6964;
                                for (uint _6966 = _6965; _6966 < _4880; )
                                {
                                    uint _4896 = _6966 + 1u;
                                    uint _4902 = (_4896 < _4880) ? _4896 : _6965;
                                    uint _5410 = _6966 / 2u;
                                    bvec2 _5420 = bvec2((_6966 % 2u) == 0u);
                                    vec2 _4908 = vec2(_5420.x ? _1883.uniforms.clip_polygon_points[_5410].xy.x : _1883.uniforms.clip_polygon_points[_5410].zw.x, _5420.y ? _1883.uniforms.clip_polygon_points[_5410].xy.y : _1883.uniforms.clip_polygon_points[_5410].zw.y) * _1883.uniforms.scale_factor;
                                    uint _5426 = _4902 / 2u;
                                    bvec2 _5436 = bvec2((_4902 % 2u) == 0u);
                                    vec2 _5445 = (vec2(_5436.x ? _1883.uniforms.clip_polygon_points[_5426].xy.x : _1883.uniforms.clip_polygon_points[_5426].zw.x, _5436.y ? _1883.uniforms.clip_polygon_points[_5426].xy.y : _1883.uniforms.clip_polygon_points[_5426].zw.y) * _1883.uniforms.scale_factor) - _4908;
                                    _6968 = min(_6968, length(_4863 - (_4908 + (_5445 * clamp(dot(_4863 - _4908, _5445) / max(dot(_5445, _5445), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                    _6966++;
                                    continue;
                                }
                                _7089 = _6968;
                            }
                            float _4939 = max(length(vec2(dFdxFine(_4654.x), dFdyFine(_4654.y))) * 0.5, 0.75);
                            _6981 = smoothstep(_4939, -_4939, _6962 ? (-_6964) : _6964);
                            break;
                        }
                        _6980 = 1.0;
                    }
                    _6979 = _6980;
                }
                float _4961 = max((abs(dFdxFine(_6979)) + abs(dFdyFine(_6979))) * 0.5, 0.5);
                _6981 = smoothstep(_4961, -_4961, _6979);
                break;
            } while(false);
            float _4670 = _6941 * _6981;
            SPIRV_CROSS_BRANCH
            if (((true && (input_solid_metrics.x == 0.0)) && all(equal(input_solid_widths, vec4(0.0)))) && true)
            {
                float _3660 = input_solid_fill.w * _4646;
                vec4 _3675 = vec4(input_solid_fill.xyz * _3660, _3660) * _4670;
                if (_3675.w < 0.001000000047497451305389404296875)
                {
                    discard;
                }
                _7074 = _3675;
                break;
            }
            vec4 _3686 = input_solid_widths * _1883.uniforms.scale_factor;
            float _3688 = _3686.x;
            float _3690 = _3686.y;
            float _3693 = _3686.z;
            float _3696 = _3686.w;
            float _7024 = 0.0;
            if (true && (((((_3688 + _3690) + _3693) + _3696) > 0.0) && true))
            {
                vec4 _3783 = max(_3498 - vec4(max(_3688, _3696), max(_3688, _3690), max(_3693, _3690), max(_3693, _3696)), vec4(0.0));
                vec2 _3787 = input_local_pos - vec2((_3696 - _3690) * 0.5, (_3688 - _3693) * 0.5);
                bool _5475 = _3787.y < 0.0;
                float _5489 = (_3787.x < 0.0) ? (_5475 ? _3783.x : _3783.w) : (_5475 ? _3783.y : _3783.z);
                vec2 _5496 = (abs(_3787) - max(vec2(input_size.x - ((_3690 + _3696) * 0.5), input_size.y - ((_3688 + _3693) * 0.5)), vec2(0.0))) + vec2(_5489);
                _7024 = _4646 - smoothstep(_3592, _4644, (min(max(_5496.x, _5496.y), 0.0) + length(max(_5496, vec2(0.0)))) - _5489);
            }
            else
            {
                float _7025 = 0.0;
                if (true && (_3513 > 0.0))
                {
                    _7025 = _4646 - smoothstep(_3592, _4644, _4416 + _3513);
                }
                else
                {
                    _7025 = 0.0;
                }
                _7024 = _7025;
            }
            vec4 _7259 = vec4(0.0);
            if (_4646 > 0.0)
            {
                float _3828 = input_solid_fill.w * _4646;
                _7259 = vec4(input_solid_fill.xyz * _3828, _3828) * 1.0;
            }
            else
            {
                _7259 = vec4(0.0);
            }
            vec4 _7260 = vec4(0.0);
            if (_7024 > 0.0)
            {
                float _3854 = input_solid_border.w * _7024;
                _7260 = _7259 + (vec4(input_solid_border.xyz * _3854, _3854) * (1.0 - _7259.w));
            }
            else
            {
                _7260 = _7259;
            }
            vec4 _3874 = _7260 * _4670;
            if (_3874.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _7074 = _3874;
            break;
        } while(false);
        _7075 = _7074;
        break;
    } while(false);
    _entryPointOutput = _7075;
}

