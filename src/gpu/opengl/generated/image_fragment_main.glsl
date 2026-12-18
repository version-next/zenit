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
    vec4 edge_fade_rect;
    vec4 edge_fade_width;
    vec4 edge_fade_clear;
    vec4 edge_fade_strength;
    vec4 edge_fade_uv_map;
};

layout(binding = 0, std140) uniform ImageParams
{
    Uniforms uniforms;
} _967;

layout(binding = 0) uniform sampler2D SPIRV_Cross_Combinedimage_textureimage_sampler;

layout(location = 0) in vec2 input_uv;
layout(location = 1) in vec2 input_local_pos;
layout(location = 2) in vec2 input_size;
layout(location = 3) in vec2 input_screen_pos;
layout(location = 4) in vec4 input_rect_clip;
layout(location = 5) flat in vec4 input_tint_color;
layout(location = 6) flat in vec2 input_material;
layout(location = 7) flat in vec4 input_corner_radii;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _1426 = input_corner_radii * _967.uniforms.scale_factor;
    vec4 _1432 = texture(SPIRV_Cross_Combinedimage_textureimage_sampler, input_uv);
    vec4 _1436 = _1432 * input_tint_color;
    float _3012 = 0.0;
    if (any(greaterThan(_1426, vec4(0.0))))
    {
        bool _1611 = input_local_pos.y < 0.0;
        float _1625 = (input_local_pos.x < 0.0) ? (_1611 ? _1426.x : _1426.w) : (_1611 ? _1426.y : _1426.z);
        vec2 _1639 = (abs(input_local_pos) - input_size) + vec2(_1625);
        float _1651 = (min(max(_1639.x, _1639.y), 0.0) + length(max(_1639, vec2(0.0)))) - _1625;
        float _1453 = abs(dFdxFine(_1651)) + abs(dFdyFine(_1651));
        _3012 = smoothstep(_1453 * 0.5, _1453 * (-0.5), _1651);
    }
    else
    {
        _3012 = 1.0;
    }
    float _2969 = 0.0;
    do
    {
        if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
        {
            _2969 = 1.0;
            break;
        }
        vec2 _1729 = abs(input_screen_pos - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _967.uniforms.scale_factor)) - ((input_rect_clip.zw * _967.uniforms.scale_factor) * 0.5);
        float _1742 = min(max(_1729.x, _1729.y), 0.0) + length(max(_1729, vec2(0.0)));
        float _1715 = max((abs(dFdxFine(_1742)) + abs(dFdyFine(_1742))) * 0.5, 0.5);
        _2969 = smoothstep(_1715, -_1715, _1742);
        break;
    } while(false);
    float _3009 = 0.0;
    do
    {
        if (_967.uniforms.clip_shape_kind == 0u)
        {
            _3009 = 1.0;
            break;
        }
        vec2 _1802 = (_967.uniforms.clip_rect.xy + (_967.uniforms.clip_rect.zw * 0.5)) * _967.uniforms.scale_factor;
        vec2 _1809 = (_967.uniforms.clip_rect.zw * _967.uniforms.scale_factor) * 0.5;
        float _3007 = 0.0;
        if (_967.uniforms.clip_shape_kind == 1u)
        {
            vec4 _1818 = _967.uniforms.clip_radii * _967.uniforms.scale_factor;
            vec2 _1821 = input_screen_pos - _1802;
            bool _1977 = _1821.y < 0.0;
            float _1991 = (_1821.x < 0.0) ? (_1977 ? _1818.x : _1818.w) : (_1977 ? _1818.y : _1818.z);
            vec2 _2005 = (abs(_1821) - _1809) + vec2(_1991);
            _3007 = (min(max(_2005.x, _2005.y), 0.0) + length(max(_2005, vec2(0.0)))) - _1991;
        }
        else
        {
            float _3008 = 0.0;
            if (_967.uniforms.clip_shape_kind == 2u)
            {
                _3008 = length((input_screen_pos - _1802) / max(_1809, vec2(0.001000000047497451305389404296875))) - 1.0;
            }
            else
            {
                if (_967.uniforms.clip_shape_kind == 3u)
                {
                    uint _1842 = min(_967.uniforms.clip_point_count, 32u);
                    uint _1845 = min(_967.uniforms.clip_contour_count, 8u);
                    if ((_1842 < 3u) || (_1845 == 0u))
                    {
                        _3009 = 1.0;
                        break;
                    }
                    vec2 _1860 = input_screen_pos - (_967.uniforms.clip_rect.xy * _967.uniforms.scale_factor);
                    bool _2990 = false;
                    do
                    {
                        if (_967.uniforms.clip_fill_rule == 0u)
                        {
                            bool _2989 = false;
                            _2989 = false;
                            uint _2080 = 0u;
                            bool _3070 = false;
                            for (uint _2988 = 0u, _2999 = 0u; _2988 < _1845; _2999 = _2080, _2989 = _3070, _2988++)
                            {
                                _2080 = min(_967.uniforms.clip_polygon_end_points[_2988 / 4u][_2988 % 4u], _1842);
                                if (_2080 <= (_2999 + 1u))
                                {
                                    _3070 = _2989;
                                    continue;
                                }
                                bool _3002 = false;
                                _3002 = _2989;
                                bool _3075 = false;
                                for (uint _3000 = _2999; _3000 < _2080; _3002 = _3075, _3000++)
                                {
                                    uint _2096 = _3000 + 1u;
                                    uint _2102 = (_2096 < _2080) ? _2096 : _2999;
                                    uint _2325 = _3000 / 2u;
                                    bvec2 _2335 = bvec2((_3000 % 2u) == 0u);
                                    vec2 _2108 = vec2(_2335.x ? _967.uniforms.clip_polygon_points[_2325].xy.x : _967.uniforms.clip_polygon_points[_2325].zw.x, _2335.y ? _967.uniforms.clip_polygon_points[_2325].xy.y : _967.uniforms.clip_polygon_points[_2325].zw.y) * _967.uniforms.scale_factor;
                                    uint _2341 = _2102 / 2u;
                                    bvec2 _2351 = bvec2((_2102 % 2u) == 0u);
                                    vec2 _2114 = vec2(_2351.x ? _967.uniforms.clip_polygon_points[_2341].xy.x : _967.uniforms.clip_polygon_points[_2341].zw.x, _2351.y ? _967.uniforms.clip_polygon_points[_2341].xy.y : _967.uniforms.clip_polygon_points[_2341].zw.y) * _967.uniforms.scale_factor;
                                    float _2116 = _2114.y;
                                    float _2118 = _2108.y;
                                    float _2119 = _2116 - _2118;
                                    float _2131 = _1860.y;
                                    float _2144 = _2108.x;
                                    if (((_2118 > _2131) != (_2116 > _2131)) && (_1860.x < ((((_2114.x - _2144) * (_2131 - _2118)) / ((abs(_2119) < 9.9999997473787516355514526367188e-05) ? ((_2119 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _2119)) + _2144)))
                                    {
                                        _3075 = !_3002;
                                    }
                                    else
                                    {
                                        _3075 = _3002;
                                    }
                                }
                                _3070 = _3002;
                            }
                            _2990 = _2989;
                            break;
                        }
                        int _2971 = 0;
                        _2971 = 0;
                        uint _2185 = 0u;
                        int _3058 = 0;
                        for (uint _2970 = 0u, _2972 = 0u; _2970 < _1845; _2972 = _2185, _2971 = _3058, _2970++)
                        {
                            _2185 = min(_967.uniforms.clip_polygon_end_points[_2970 / 4u][_2970 % 4u], _1842);
                            if (_2185 <= (_2972 + 1u))
                            {
                                _3058 = _2971;
                                continue;
                            }
                            int _2975 = 0;
                            _2975 = _2971;
                            int _3065 = 0;
                            for (uint _2973 = _2972; _2973 < _2185; _2975 = _3065, _2973++)
                            {
                                uint _2201 = _2973 + 1u;
                                uint _2207 = (_2201 < _2185) ? _2201 : _2972;
                                uint _2365 = _2973 / 2u;
                                bvec2 _2375 = bvec2((_2973 % 2u) == 0u);
                                vec2 _2213 = vec2(_2375.x ? _967.uniforms.clip_polygon_points[_2365].xy.x : _967.uniforms.clip_polygon_points[_2365].zw.x, _2375.y ? _967.uniforms.clip_polygon_points[_2365].xy.y : _967.uniforms.clip_polygon_points[_2365].zw.y) * _967.uniforms.scale_factor;
                                uint _2381 = _2207 / 2u;
                                bvec2 _2391 = bvec2((_2207 % 2u) == 0u);
                                vec2 _2219 = vec2(_2391.x ? _967.uniforms.clip_polygon_points[_2381].xy.x : _967.uniforms.clip_polygon_points[_2381].zw.x, _2391.y ? _967.uniforms.clip_polygon_points[_2381].xy.y : _967.uniforms.clip_polygon_points[_2381].zw.y) * _967.uniforms.scale_factor;
                                float _2221 = _2213.y;
                                float _2223 = _1860.y;
                                if (_2221 <= _2223)
                                {
                                    float _2227 = _2219.y;
                                    int _3066 = 0;
                                    if (_2227 > _2223)
                                    {
                                        float _2235 = _2213.x;
                                        int _3067 = 0;
                                        if ((((_2219.x - _2235) * (_2223 - _2221)) - ((_1860.x - _2235) * (_2227 - _2221))) > 0.0)
                                        {
                                            _3067 = _2975 + 1;
                                        }
                                        else
                                        {
                                            _3067 = _2975;
                                        }
                                        _3066 = _3067;
                                    }
                                    else
                                    {
                                        _3066 = _2975;
                                    }
                                    _3065 = _3066;
                                }
                                else
                                {
                                    float _2264 = _2219.y;
                                    int _3068 = 0;
                                    if (_2264 <= _2223)
                                    {
                                        float _2272 = _2213.x;
                                        int _3069 = 0;
                                        if ((((_2219.x - _2272) * (_2223 - _2221)) - ((_1860.x - _2272) * (_2264 - _2221))) < 0.0)
                                        {
                                            _3069 = _2975 - 1;
                                        }
                                        else
                                        {
                                            _3069 = _2975;
                                        }
                                        _3068 = _3069;
                                    }
                                    else
                                    {
                                        _3068 = _2975;
                                    }
                                    _3065 = _3068;
                                }
                            }
                            _3058 = _2975;
                        }
                        _2990 = _2971 != 0;
                        break;
                    } while(false);
                    float _2992 = 0.0;
                    uint _2993 = 0u;
                    _2993 = 0u;
                    _2992 = uintBitsToFloat(0x7f800000u /* inf */);
                    uint _1877 = 0u;
                    float _3071 = 0.0;
                    for (uint _2991 = 0u; _2991 < _1845; _2993 = _1877, _2992 = _3071, _2991++)
                    {
                        _1877 = min(_967.uniforms.clip_polygon_end_points[_2991 / 4u][_2991 % 4u], _1842);
                        if (_1877 <= (_2993 + 1u))
                        {
                            _3071 = _2992;
                            continue;
                        }
                        float _2996 = 0.0;
                        _2996 = _2992;
                        for (uint _2994 = _2993; _2994 < _1877; )
                        {
                            uint _1893 = _2994 + 1u;
                            uint _1899 = (_1893 < _1877) ? _1893 : _2993;
                            uint _2405 = _2994 / 2u;
                            bvec2 _2415 = bvec2((_2994 % 2u) == 0u);
                            vec2 _1905 = vec2(_2415.x ? _967.uniforms.clip_polygon_points[_2405].xy.x : _967.uniforms.clip_polygon_points[_2405].zw.x, _2415.y ? _967.uniforms.clip_polygon_points[_2405].xy.y : _967.uniforms.clip_polygon_points[_2405].zw.y) * _967.uniforms.scale_factor;
                            uint _2421 = _1899 / 2u;
                            bvec2 _2431 = bvec2((_1899 % 2u) == 0u);
                            vec2 _2440 = (vec2(_2431.x ? _967.uniforms.clip_polygon_points[_2421].xy.x : _967.uniforms.clip_polygon_points[_2421].zw.x, _2431.y ? _967.uniforms.clip_polygon_points[_2421].xy.y : _967.uniforms.clip_polygon_points[_2421].zw.y) * _967.uniforms.scale_factor) - _1905;
                            _2996 = min(_2996, length(_1860 - (_1905 + (_2440 * clamp(dot(_1860 - _1905, _2440) / max(dot(_2440, _2440), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                            _2994++;
                            continue;
                        }
                        _3071 = _2996;
                    }
                    float _1936 = max(length(vec2(dFdxFine(input_screen_pos.x), dFdyFine(input_screen_pos.y))) * 0.5, 0.75);
                    _3009 = smoothstep(_1936, -_1936, _2990 ? (-_2992) : _2992);
                    break;
                }
                _3008 = 1.0;
            }
            _3007 = _3008;
        }
        float _1958 = max((abs(dFdxFine(_3007)) + abs(dFdyFine(_3007))) * 0.5, 0.5);
        _3009 = smoothstep(_1958, -_1958, _3007);
        break;
    } while(false);
    float _1470 = _3012 * (_2969 * _3009);
    float _3057 = 0.0;
    if ((_967.uniforms.edge_fade_rect.z > 0.0) && (_967.uniforms.edge_fade_rect.w > 0.0))
    {
        vec2 _1488 = (input_local_pos + input_size) / vec2(max(_967.uniforms.scale_factor, 9.9999997473787516355514526367188e-05));
        float _3043 = 0.0;
        do
        {
            if ((_967.uniforms.edge_fade_rect.z <= 0.0) || (_967.uniforms.edge_fade_rect.w <= 0.0))
            {
                _3043 = 1.0;
                break;
            }
            float _2496 = _1488.y;
            float _2499 = _2496 - _967.uniforms.edge_fade_rect.y;
            float _2506 = _1488.x;
            float _2507 = (_967.uniforms.edge_fade_rect.x + _967.uniforms.edge_fade_rect.z) - _2506;
            float _2515 = (_967.uniforms.edge_fade_rect.y + _967.uniforms.edge_fade_rect.w) - _2496;
            float _2520 = _2506 - _967.uniforms.edge_fade_rect.x;
            float _3033 = 0.0;
            do
            {
                bool _2568 = _967.uniforms.edge_fade_width.x <= 0.0;
                if ((_967.uniforms.edge_fade_strength.x <= 0.0) || (_2568 && (_967.uniforms.edge_fade_clear.x <= 0.0)))
                {
                    _3033 = 1.0;
                    break;
                }
                float _3031 = 0.0;
                if (_2499 <= _967.uniforms.edge_fade_clear.x)
                {
                    _3031 = 0.0;
                }
                else
                {
                    float _3032 = 0.0;
                    if (_2568)
                    {
                        _3032 = 1.0;
                    }
                    else
                    {
                        float _2590 = clamp((_2499 - _967.uniforms.edge_fade_clear.x) / max(_967.uniforms.edge_fade_width.x, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _3032 = (_2590 * _2590) * (3.0 - (2.0 * _2590));
                    }
                    _3031 = _3032;
                }
                _3033 = 1.0 - (_967.uniforms.edge_fade_strength.x * (1.0 - _3031));
                break;
            } while(false);
            float _3036 = 0.0;
            do
            {
                bool _2617 = _967.uniforms.edge_fade_width.y <= 0.0;
                if ((_967.uniforms.edge_fade_strength.y <= 0.0) || (_2617 && (_967.uniforms.edge_fade_clear.y <= 0.0)))
                {
                    _3036 = 1.0;
                    break;
                }
                float _3034 = 0.0;
                if (_2507 <= _967.uniforms.edge_fade_clear.y)
                {
                    _3034 = 0.0;
                }
                else
                {
                    float _3035 = 0.0;
                    if (_2617)
                    {
                        _3035 = 1.0;
                    }
                    else
                    {
                        float _2639 = clamp((_2507 - _967.uniforms.edge_fade_clear.y) / max(_967.uniforms.edge_fade_width.y, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _3035 = (_2639 * _2639) * (3.0 - (2.0 * _2639));
                    }
                    _3034 = _3035;
                }
                _3036 = 1.0 - (_967.uniforms.edge_fade_strength.y * (1.0 - _3034));
                break;
            } while(false);
            float _3039 = 0.0;
            do
            {
                bool _2666 = _967.uniforms.edge_fade_width.z <= 0.0;
                if ((_967.uniforms.edge_fade_strength.z <= 0.0) || (_2666 && (_967.uniforms.edge_fade_clear.z <= 0.0)))
                {
                    _3039 = 1.0;
                    break;
                }
                float _3037 = 0.0;
                if (_2515 <= _967.uniforms.edge_fade_clear.z)
                {
                    _3037 = 0.0;
                }
                else
                {
                    float _3038 = 0.0;
                    if (_2666)
                    {
                        _3038 = 1.0;
                    }
                    else
                    {
                        float _2688 = clamp((_2515 - _967.uniforms.edge_fade_clear.z) / max(_967.uniforms.edge_fade_width.z, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _3038 = (_2688 * _2688) * (3.0 - (2.0 * _2688));
                    }
                    _3037 = _3038;
                }
                _3039 = 1.0 - (_967.uniforms.edge_fade_strength.z * (1.0 - _3037));
                break;
            } while(false);
            float _3042 = 0.0;
            do
            {
                bool _2715 = _967.uniforms.edge_fade_width.w <= 0.0;
                if ((_967.uniforms.edge_fade_strength.w <= 0.0) || (_2715 && (_967.uniforms.edge_fade_clear.w <= 0.0)))
                {
                    _3042 = 1.0;
                    break;
                }
                float _3040 = 0.0;
                if (_2520 <= _967.uniforms.edge_fade_clear.w)
                {
                    _3040 = 0.0;
                }
                else
                {
                    float _3041 = 0.0;
                    if (_2715)
                    {
                        _3041 = 1.0;
                    }
                    else
                    {
                        float _2737 = clamp((_2520 - _967.uniforms.edge_fade_clear.w) / max(_967.uniforms.edge_fade_width.w, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _3041 = (_2737 * _2737) * (3.0 - (2.0 * _2737));
                    }
                    _3040 = _3041;
                }
                _3042 = 1.0 - (_967.uniforms.edge_fade_strength.w * (1.0 - _3040));
                break;
            } while(false);
            _3043 = ((_3033 * _3036) * _3039) * _3042;
            break;
        } while(false);
        _3057 = _1470 * _3043;
    }
    else
    {
        _3057 = _1470;
    }
    float _1567 = _3057 * input_material.x;
    vec4 _3251 = vec4(0.0);
    if (input_material.y > 0.5)
    {
        _3251 = _1436 * _1567;
    }
    else
    {
        float _1579 = _1436.w * _1567;
        _3251 = vec4(_1436.xyz * _1579, _1579);
    }
    if (_3251.w < 0.001000000047497451305389404296875)
    {
        discard;
    }
    _entryPointOutput = _3251;
}

