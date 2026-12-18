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
} _1877;

layout(location = 0) in vec2 input_local_pos;
layout(location = 1) in vec2 input_size;
layout(location = 3) in vec2 input_screen_pos;
layout(location = 4) in vec4 input_rect_clip;
layout(location = 6) flat in vec4 input_solid_fill;
layout(location = 7) flat in vec4 input_solid_border;
layout(location = 8) flat in vec4 input_solid_radii;
layout(location = 9) flat in vec4 input_solid_widths;
layout(location = 10) flat in vec3 input_solid_metrics;
layout(location = 12) flat in vec3 input_second_shadow_metrics;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _3066 = input_solid_fill;
    vec4 _6970 = vec4(0.0);
    do
    {
        vec4 _3405 = input_solid_radii * _1877.uniforms.scale_factor;
        float _3424 = input_solid_metrics.x * _1877.uniforms.scale_factor;
        vec2 _3431 = vec2(input_solid_metrics.y, input_solid_metrics.z) * _1877.uniforms.scale_factor;
        bool _4290 = input_local_pos.y < 0.0;
        float _4304 = (input_local_pos.x < 0.0) ? (_4290 ? _3405.x : _3405.w) : (_4290 ? _3405.y : _3405.z);
        vec2 _4311 = (abs(input_local_pos) - input_size) + vec2(_4304);
        float _4323 = (min(max(_4311.x, _4311.y), 0.0) + length(max(_4311, vec2(0.0)))) - _4304;
        float _4538 = dFdxFine(_4323);
        float _4540 = dFdyFine(_4323);
        float _3499 = max(length(vec2(_4538, _4540)) * 0.5, 0.5);
        float _4553 = smoothstep(_3499, -_3499, _4323);
        bvec2 _4560 = bvec2(_1877.uniforms.raster_clip_pos != 0u);
        vec2 _4561 = vec2(_4560.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4560.y ? gl_FragCoord.xy.y : input_screen_pos.y);
        float _6837 = 0.0;
        do
        {
            if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
            {
                _6837 = 1.0;
                break;
            }
            vec2 _4639 = abs(_4561 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1877.uniforms.scale_factor)) - ((input_rect_clip.zw * _1877.uniforms.scale_factor) * 0.5);
            float _4652 = min(max(_4639.x, _4639.y), 0.0) + length(max(_4639, vec2(0.0)));
            float _4625 = max((abs(dFdxFine(_4652)) + abs(dFdyFine(_4652))) * 0.5, 0.5);
            _6837 = smoothstep(_4625, -_4625, _4652);
            break;
        } while(false);
        float _6877 = 0.0;
        do
        {
            if (_1877.uniforms.clip_shape_kind == 0u)
            {
                _6877 = 1.0;
                break;
            }
            vec2 _4712 = (_1877.uniforms.clip_rect.xy + (_1877.uniforms.clip_rect.zw * 0.5)) * _1877.uniforms.scale_factor;
            vec2 _4719 = (_1877.uniforms.clip_rect.zw * _1877.uniforms.scale_factor) * 0.5;
            float _6875 = 0.0;
            if (_1877.uniforms.clip_shape_kind == 1u)
            {
                vec4 _4728 = _1877.uniforms.clip_radii * _1877.uniforms.scale_factor;
                vec2 _4731 = _4561 - _4712;
                bool _4885 = _4731.y < 0.0;
                float _4899 = (_4731.x < 0.0) ? (_4885 ? _4728.x : _4728.w) : (_4885 ? _4728.y : _4728.z);
                vec2 _4906 = (abs(_4731) - _4719) + vec2(_4899);
                _6875 = (min(max(_4906.x, _4906.y), 0.0) + length(max(_4906, vec2(0.0)))) - _4899;
            }
            else
            {
                float _6876 = 0.0;
                if (_1877.uniforms.clip_shape_kind == 2u)
                {
                    _6876 = length((_4561 - _4712) / max(_4719, vec2(0.001000000047497451305389404296875))) - 1.0;
                }
                else
                {
                    if (_1877.uniforms.clip_shape_kind == 3u)
                    {
                        uint _4752 = min(_1877.uniforms.clip_point_count, 32u);
                        uint _4755 = min(_1877.uniforms.clip_contour_count, 8u);
                        if ((_4752 < 3u) || (_4755 == 0u))
                        {
                            _6877 = 1.0;
                            break;
                        }
                        vec2 _4770 = _4561 - (_1877.uniforms.clip_rect.xy * _1877.uniforms.scale_factor);
                        bool _6858 = false;
                        do
                        {
                            if (_1877.uniforms.clip_fill_rule == 0u)
                            {
                                bool _6857 = false;
                                _6857 = false;
                                uint _4969 = 0u;
                                bool _6983 = false;
                                for (uint _6856 = 0u, _6867 = 0u; _6856 < _4755; _6867 = _4969, _6857 = _6983, _6856++)
                                {
                                    _4969 = min(_1877.uniforms.clip_polygon_end_points[_6856 / 4u][_6856 % 4u], _4752);
                                    if (_4969 <= (_6867 + 1u))
                                    {
                                        _6983 = _6857;
                                        continue;
                                    }
                                    bool _6870 = false;
                                    _6870 = _6857;
                                    bool _6988 = false;
                                    for (uint _6868 = _6867; _6868 < _4969; _6870 = _6988, _6868++)
                                    {
                                        uint _4985 = _6868 + 1u;
                                        uint _4991 = (_4985 < _4969) ? _4985 : _6867;
                                        uint _5084 = _6868 / 2u;
                                        bvec2 _5094 = bvec2((_6868 % 2u) == 0u);
                                        vec2 _4997 = vec2(_5094.x ? _1877.uniforms.clip_polygon_points[_5084].xy.x : _1877.uniforms.clip_polygon_points[_5084].zw.x, _5094.y ? _1877.uniforms.clip_polygon_points[_5084].xy.y : _1877.uniforms.clip_polygon_points[_5084].zw.y) * _1877.uniforms.scale_factor;
                                        uint _5100 = _4991 / 2u;
                                        bvec2 _5110 = bvec2((_4991 % 2u) == 0u);
                                        vec2 _5003 = vec2(_5110.x ? _1877.uniforms.clip_polygon_points[_5100].xy.x : _1877.uniforms.clip_polygon_points[_5100].zw.x, _5110.y ? _1877.uniforms.clip_polygon_points[_5100].xy.y : _1877.uniforms.clip_polygon_points[_5100].zw.y) * _1877.uniforms.scale_factor;
                                        float _5005 = _5003.y;
                                        float _5007 = _4997.y;
                                        float _5008 = _5005 - _5007;
                                        float _5020 = _4770.y;
                                        float _5033 = _4997.x;
                                        if (((_5007 > _5020) != (_5005 > _5020)) && (_4770.x < ((((_5003.x - _5033) * (_5020 - _5007)) / ((abs(_5008) < 9.9999997473787516355514526367188e-05) ? ((_5008 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5008)) + _5033)))
                                        {
                                            _6988 = !_6870;
                                        }
                                        else
                                        {
                                            _6988 = _6870;
                                        }
                                    }
                                    _6983 = _6870;
                                }
                                _6858 = _6857;
                                break;
                            }
                            int _6839 = 0;
                            _6839 = 0;
                            uint _5140 = 0u;
                            int _6971 = 0;
                            for (uint _6838 = 0u, _6840 = 0u; _6838 < _4755; _6840 = _5140, _6839 = _6971, _6838++)
                            {
                                _5140 = min(_1877.uniforms.clip_polygon_end_points[_6838 / 4u][_6838 % 4u], _4752);
                                if (_5140 <= (_6840 + 1u))
                                {
                                    _6971 = _6839;
                                    continue;
                                }
                                int _6843 = 0;
                                _6843 = _6839;
                                int _6978 = 0;
                                for (uint _6841 = _6840; _6841 < _5140; _6843 = _6978, _6841++)
                                {
                                    uint _5156 = _6841 + 1u;
                                    uint _5162 = (_5156 < _5140) ? _5156 : _6840;
                                    uint _5277 = _6841 / 2u;
                                    bvec2 _5287 = bvec2((_6841 % 2u) == 0u);
                                    vec2 _5168 = vec2(_5287.x ? _1877.uniforms.clip_polygon_points[_5277].xy.x : _1877.uniforms.clip_polygon_points[_5277].zw.x, _5287.y ? _1877.uniforms.clip_polygon_points[_5277].xy.y : _1877.uniforms.clip_polygon_points[_5277].zw.y) * _1877.uniforms.scale_factor;
                                    uint _5293 = _5162 / 2u;
                                    bvec2 _5303 = bvec2((_5162 % 2u) == 0u);
                                    vec2 _5174 = vec2(_5303.x ? _1877.uniforms.clip_polygon_points[_5293].xy.x : _1877.uniforms.clip_polygon_points[_5293].zw.x, _5303.y ? _1877.uniforms.clip_polygon_points[_5293].xy.y : _1877.uniforms.clip_polygon_points[_5293].zw.y) * _1877.uniforms.scale_factor;
                                    float _5176 = _5168.y;
                                    float _5178 = _4770.y;
                                    if (_5176 <= _5178)
                                    {
                                        float _5182 = _5174.y;
                                        int _6979 = 0;
                                        if (_5182 > _5178)
                                        {
                                            float _5190 = _5168.x;
                                            int _6980 = 0;
                                            if ((((_5174.x - _5190) * (_5178 - _5176)) - ((_4770.x - _5190) * (_5182 - _5176))) > 0.0)
                                            {
                                                _6980 = _6843 + 1;
                                            }
                                            else
                                            {
                                                _6980 = _6843;
                                            }
                                            _6979 = _6980;
                                        }
                                        else
                                        {
                                            _6979 = _6843;
                                        }
                                        _6978 = _6979;
                                    }
                                    else
                                    {
                                        float _5219 = _5174.y;
                                        int _6981 = 0;
                                        if (_5219 <= _5178)
                                        {
                                            float _5227 = _5168.x;
                                            int _6982 = 0;
                                            if ((((_5174.x - _5227) * (_5178 - _5176)) - ((_4770.x - _5227) * (_5219 - _5176))) < 0.0)
                                            {
                                                _6982 = _6843 - 1;
                                            }
                                            else
                                            {
                                                _6982 = _6843;
                                            }
                                            _6981 = _6982;
                                        }
                                        else
                                        {
                                            _6981 = _6843;
                                        }
                                        _6978 = _6981;
                                    }
                                }
                                _6971 = _6843;
                            }
                            _6858 = _6839 != 0;
                            break;
                        } while(false);
                        float _6860 = 0.0;
                        uint _6861 = 0u;
                        _6861 = 0u;
                        _6860 = uintBitsToFloat(0x7f800000u /* inf */);
                        uint _4787 = 0u;
                        float _6984 = 0.0;
                        for (uint _6859 = 0u; _6859 < _4755; _6861 = _4787, _6860 = _6984, _6859++)
                        {
                            _4787 = min(_1877.uniforms.clip_polygon_end_points[_6859 / 4u][_6859 % 4u], _4752);
                            if (_4787 <= (_6861 + 1u))
                            {
                                _6984 = _6860;
                                continue;
                            }
                            float _6864 = 0.0;
                            _6864 = _6860;
                            for (uint _6862 = _6861; _6862 < _4787; )
                            {
                                uint _4803 = _6862 + 1u;
                                uint _4809 = (_4803 < _4787) ? _4803 : _6861;
                                uint _5317 = _6862 / 2u;
                                bvec2 _5327 = bvec2((_6862 % 2u) == 0u);
                                vec2 _4815 = vec2(_5327.x ? _1877.uniforms.clip_polygon_points[_5317].xy.x : _1877.uniforms.clip_polygon_points[_5317].zw.x, _5327.y ? _1877.uniforms.clip_polygon_points[_5317].xy.y : _1877.uniforms.clip_polygon_points[_5317].zw.y) * _1877.uniforms.scale_factor;
                                uint _5333 = _4809 / 2u;
                                bvec2 _5343 = bvec2((_4809 % 2u) == 0u);
                                vec2 _5352 = (vec2(_5343.x ? _1877.uniforms.clip_polygon_points[_5333].xy.x : _1877.uniforms.clip_polygon_points[_5333].zw.x, _5343.y ? _1877.uniforms.clip_polygon_points[_5333].xy.y : _1877.uniforms.clip_polygon_points[_5333].zw.y) * _1877.uniforms.scale_factor) - _4815;
                                _6864 = min(_6864, length(_4770 - (_4815 + (_5352 * clamp(dot(_4770 - _4815, _5352) / max(dot(_5352, _5352), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                _6862++;
                                continue;
                            }
                            _6984 = _6864;
                        }
                        float _4846 = max(length(vec2(dFdxFine(_4561.x), dFdyFine(_4561.y))) * 0.5, 0.75);
                        _6877 = smoothstep(_4846, -_4846, _6858 ? (-_6860) : _6860);
                        break;
                    }
                    _6876 = 1.0;
                }
                _6875 = _6876;
            }
            float _4868 = max((abs(dFdxFine(_6875)) + abs(dFdyFine(_6875))) * 0.5, 0.5);
            _6877 = smoothstep(_4868, -_4868, _6875);
            break;
        } while(false);
        float _4577 = _6837 * _6877;
        SPIRV_CROSS_BRANCH
        if (true && (_4553 == 1.0))
        {
            vec3 _3526 = _3066.xyz * _3066.w;
            vec4 _7100 = _3066;
            _7100.x = _3526.x;
            _7100.y = _3526.y;
            _7100.z = _3526.z;
            vec4 _3535 = _7100 * _4577;
            if (_3535.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _6970 = _3535;
            break;
        }
        vec4 _7178 = vec4(0.0);
        _7178 = vec4(0.0);
        vec4 _7182 = vec4(0.0);
        SPIRV_CROSS_LOOP
        for (uint _6898 = 0u; _6898 < 2u; _7178 = _7182, _6898++)
        {
            bool _3811 = _6898 == 0u;
            if (true && (_3811 ? (_3424 > 0.0) : true))
            {
                vec2 _6945 = vec2(0.0);
                vec2 _6947 = vec2(0.0);
                vec4 _6950 = vec4(0.0);
                float _6960 = 0.0;
                if (_3811)
                {
                    _6960 = _3424;
                    _6950 = max(_3405, vec4(0.0));
                    _6947 = max(input_size, vec2(0.0));
                    _6945 = _3431;
                }
                else
                {
                    _6960 = input_second_shadow_metrics.x * _1877.uniforms.scale_factor;
                    _6950 = _3405;
                    _6947 = input_size;
                    _6945 = vec2(input_second_shadow_metrics.y, input_second_shadow_metrics.z) * _1877.uniforms.scale_factor;
                }
                bvec4 _7189 = bvec4(_3811);
                vec4 _7190 = vec4(_7189.x ? input_solid_border.x : input_solid_widths.x, _7189.y ? input_solid_border.y : input_solid_widths.y, _7189.z ? input_solid_border.z : input_solid_widths.z, _7189.w ? input_solid_border.w : input_solid_widths.w);
                vec2 _3902 = input_local_pos - _6945;
                bool _5522 = _3902.y < 0.0;
                float _5536 = (_3902.x < 0.0) ? (_5522 ? _6950.x : _6950.w) : (_5522 ? _6950.y : _6950.z);
                vec2 _5543 = (abs(_3902) - _6947) + vec2(_5536);
                float _3919 = _7190.w * (smoothstep(_6960, -_6960, (min(max(_5543.x, _5543.y), 0.0) + length(max(_5543, vec2(0.0)))) - _5536) * (1.0 - _4553));
                _7182 = _7178 + (vec4(_7190.xyz * _3919, _3919) * (1.0 - _7178.w));
            }
            else
            {
                _7182 = _7178;
            }
        }
        vec4 _7179 = vec4(0.0);
        if (true && (_4553 > 0.0))
        {
            float _4179 = _3066.w * _4553;
            _7179 = _7178 + (vec4(_3066.xyz * _4179, _4179) * (1.0 - _7178.w));
        }
        else
        {
            _7179 = _7178;
        }
        vec4 _4271 = _7179 * _4577;
        if (_4271.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _6970 = _4271;
        break;
    } while(false);
    _entryPointOutput = _6970;
}

