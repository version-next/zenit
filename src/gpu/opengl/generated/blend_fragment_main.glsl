#version 430

layout(binding = 0, std140) uniform BlendUniforms
{
    vec2 target_size;
    vec2 rect_size;
    vec2 src_uv_scale;
    vec2 inv_offset;
    vec4 inv;
    vec4 params;
    vec4 corner_radii;
    vec4 clip_rect;
    vec4 clip_shape;
    vec4 clip_shape_rect;
    vec4 clip_shape_radii;
    vec4 warp;
    vec4 src_uv_origin;
    vec4 edge_fade_rect;
    vec4 edge_fade_width;
    vec4 edge_fade_clear;
    vec4 edge_fade_strength;
} _524;

layout(binding = 0) uniform sampler2D SPIRV_Cross_Combineddestination_textureSPIRV_Cross_DummySampler;
layout(binding = 1) uniform sampler2D SPIRV_Cross_Combinedsource_texturetexture_sampler;

layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _2603 = vec4(0.0);
    do
    {
        vec4 _1327 = texelFetch(SPIRV_Cross_Combineddestination_textureSPIRV_Cross_DummySampler, ivec3(ivec2(gl_FragCoord.xy), 0).xy, 0);
        vec2 _1353 = vec2((_524.inv.x * gl_FragCoord.x) + (_524.inv.z * gl_FragCoord.y), (_524.inv.y * gl_FragCoord.x) + (_524.inv.w * gl_FragCoord.y)) + _524.inv_offset;
        float _1355 = _1353.x;
        float _1358 = _1353.y;
        if ((((_1355 < 0.0) || (_1358 < 0.0)) || (_1355 >= _524.rect_size.x)) || (_1358 >= _524.rect_size.y))
        {
            _2603 = _1327;
            break;
        }
        float _2588 = 0.0;
        do
        {
            if ((_524.edge_fade_rect.z <= 0.0) || (_524.edge_fade_rect.w <= 0.0))
            {
                _2588 = 1.0;
                break;
            }
            float _1706 = _1358 - _524.edge_fade_rect.y;
            float _1714 = (_524.edge_fade_rect.x + _524.edge_fade_rect.z) - _1355;
            float _1722 = (_524.edge_fade_rect.y + _524.edge_fade_rect.w) - _1358;
            float _1727 = _1355 - _524.edge_fade_rect.x;
            float _2578 = 0.0;
            do
            {
                bool _1775 = _524.edge_fade_width.x <= 0.0;
                if ((_524.edge_fade_strength.x <= 0.0) || (_1775 && (_524.edge_fade_clear.x <= 0.0)))
                {
                    _2578 = 1.0;
                    break;
                }
                float _2576 = 0.0;
                if (_1706 <= _524.edge_fade_clear.x)
                {
                    _2576 = 0.0;
                }
                else
                {
                    float _2577 = 0.0;
                    if (_1775)
                    {
                        _2577 = 1.0;
                    }
                    else
                    {
                        float _1797 = clamp((_1706 - _524.edge_fade_clear.x) / max(_524.edge_fade_width.x, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _2577 = (_1797 * _1797) * (3.0 - (2.0 * _1797));
                    }
                    _2576 = _2577;
                }
                _2578 = 1.0 - (_524.edge_fade_strength.x * (1.0 - _2576));
                break;
            } while(false);
            float _2581 = 0.0;
            do
            {
                bool _1824 = _524.edge_fade_width.y <= 0.0;
                if ((_524.edge_fade_strength.y <= 0.0) || (_1824 && (_524.edge_fade_clear.y <= 0.0)))
                {
                    _2581 = 1.0;
                    break;
                }
                float _2579 = 0.0;
                if (_1714 <= _524.edge_fade_clear.y)
                {
                    _2579 = 0.0;
                }
                else
                {
                    float _2580 = 0.0;
                    if (_1824)
                    {
                        _2580 = 1.0;
                    }
                    else
                    {
                        float _1846 = clamp((_1714 - _524.edge_fade_clear.y) / max(_524.edge_fade_width.y, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _2580 = (_1846 * _1846) * (3.0 - (2.0 * _1846));
                    }
                    _2579 = _2580;
                }
                _2581 = 1.0 - (_524.edge_fade_strength.y * (1.0 - _2579));
                break;
            } while(false);
            float _2584 = 0.0;
            do
            {
                bool _1873 = _524.edge_fade_width.z <= 0.0;
                if ((_524.edge_fade_strength.z <= 0.0) || (_1873 && (_524.edge_fade_clear.z <= 0.0)))
                {
                    _2584 = 1.0;
                    break;
                }
                float _2582 = 0.0;
                if (_1722 <= _524.edge_fade_clear.z)
                {
                    _2582 = 0.0;
                }
                else
                {
                    float _2583 = 0.0;
                    if (_1873)
                    {
                        _2583 = 1.0;
                    }
                    else
                    {
                        float _1895 = clamp((_1722 - _524.edge_fade_clear.z) / max(_524.edge_fade_width.z, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _2583 = (_1895 * _1895) * (3.0 - (2.0 * _1895));
                    }
                    _2582 = _2583;
                }
                _2584 = 1.0 - (_524.edge_fade_strength.z * (1.0 - _2582));
                break;
            } while(false);
            float _2587 = 0.0;
            do
            {
                bool _1922 = _524.edge_fade_width.w <= 0.0;
                if ((_524.edge_fade_strength.w <= 0.0) || (_1922 && (_524.edge_fade_clear.w <= 0.0)))
                {
                    _2587 = 1.0;
                    break;
                }
                float _2585 = 0.0;
                if (_1727 <= _524.edge_fade_clear.w)
                {
                    _2585 = 0.0;
                }
                else
                {
                    float _2586 = 0.0;
                    if (_1922)
                    {
                        _2586 = 1.0;
                    }
                    else
                    {
                        float _1944 = clamp((_1727 - _524.edge_fade_clear.w) / max(_524.edge_fade_width.w, 9.9999997473787516355514526367188e-05), 0.0, 1.0);
                        _2586 = (_1944 * _1944) * (3.0 - (2.0 * _1944));
                    }
                    _2585 = _2586;
                }
                _2587 = 1.0 - (_524.edge_fade_strength.w * (1.0 - _2585));
                break;
            } while(false);
            _2588 = ((_2578 * _2581) * _2584) * _2587;
            break;
        } while(false);
        if (_2588 <= 0.0)
        {
            _2603 = _1327;
            break;
        }
        vec2 _2589 = vec2(0.0);
        if ((_524.warp.x != 0.0) || (_524.warp.y != 0.0))
        {
            vec2 _1394 = _524.rect_size * 0.5;
            vec2 _1400 = max(_1394 - vec2(_524.params.w), vec2(0.5));
            vec2 _1403 = _1353 - _1394;
            bool _1965 = _1403.x < 0.0;
            bool _1968 = _1403.y < 0.0;
            float _1413 = min(_1965 ? (_1968 ? _524.corner_radii.x : _524.corner_radii.w) : (_1968 ? _524.corner_radii.y : _524.corner_radii.z), min(_1400.x, _1400.y));
            vec2 _1420 = (abs(_1403) - _1400) + vec2(_1413);
            float _1425 = _1420.x;
            float _1427 = _1420.y;
            vec2 _1452 = normalize(_1420);
            bvec2 _1458 = bvec2(_1425 > _1427);
            vec2 _1459 = vec2(_1458.x ? vec2(1.0, 0.0).x : vec2(0.0, 1.0).x, _1458.y ? vec2(1.0, 0.0).y : vec2(0.0, 1.0).y);
            bvec2 _1460 = bvec2((_1425 > 0.0) && (_1427 > 0.0));
            vec2 _1464 = vec2(_1460.x ? _1452.x : _1459.x, _1460.y ? _1452.y : _1459.y) * vec2(_1965 ? (-1.0) : 1.0, _1968 ? (-1.0) : 1.0);
            _2589 = clamp(_1353 - ((_1464 * mix(_524.warp.x, _524.warp.y, _1464.y * _1464.y)) * (1.0 - smoothstep(_524.warp.z, _524.warp.z + max(_524.warp.w, 0.00999999977648258209228515625), max(-((length(max(_1420, vec2(0.0))) + min(max(_1425, _1427), 0.0)) - _1413), 0.0)))), vec2(0.0), _524.rect_size - vec2(1.0));
        }
        else
        {
            _2589 = _1353;
        }
        vec4 _1515 = texture(SPIRV_Cross_Combinedsource_texturetexture_sampler, _524.src_uv_origin.xy + ((_2589 / _524.rect_size) * _524.src_uv_scale));
        float _2590 = 0.0;
        do
        {
            vec2 _1995 = (_524.rect_size - vec2(2.0 * _524.params.w)) * 0.5;
            vec2 _1998 = (_1353 - vec2(_524.params.w)) - _1995;
            bool _2038 = _1998.y < 0.0;
            float _2052 = (_1998.x < 0.0) ? (_2038 ? _524.corner_radii.x : _524.corner_radii.w) : (_2038 ? _524.corner_radii.y : _524.corner_radii.z);
            if (_2052 <= 0.5)
            {
                _2590 = 1.0;
                break;
            }
            vec2 _2013 = (abs(_1998) - _1995) + vec2(_2052);
            _2590 = clamp(0.5 - ((length(max(_2013, vec2(0.0))) + min(max(_2013.x, _2013.y), 0.0)) - _2052), 0.0, 1.0);
            break;
        } while(false);
        float _2593 = 0.0;
        if ((_524.clip_rect.z >= 0.0) && (_524.clip_rect.w >= 0.0))
        {
            vec2 _2079 = _524.clip_rect.zw * 0.5;
            vec2 _2089 = abs(gl_FragCoord.xy - (_524.clip_rect.xy + _2079)) - _2079;
            _2593 = clamp(0.5 - (length(max(_2089, vec2(0.0))) + min(max(_2089.x, _2089.y), 0.0)), 0.0, 1.0);
        }
        else
        {
            _2593 = 1.0;
        }
        uint _2108 = uint(_524.clip_shape.x);
        bool _2110 = _2108 == 1u;
        float _2594 = 0.0;
        if (_2110 || (_2108 == 2u))
        {
            vec2 _2118 = _524.clip_shape_rect.zw * 0.5;
            vec2 _2125 = gl_FragCoord.xy - (_524.clip_shape_rect.xy + _2118);
            float _2591 = 0.0;
            if (_2110)
            {
                bool _2187 = _2125.y < 0.0;
                float _2138 = min((_2125.x < 0.0) ? (_2187 ? _524.clip_shape_radii.x : _524.clip_shape_radii.w) : (_2187 ? _524.clip_shape_radii.y : _524.clip_shape_radii.z), min(_2118.x, _2118.y));
                vec2 _2145 = (abs(_2125) - _2118) + vec2(_2138);
                _2591 = (length(max(_2145, vec2(0.0))) + min(max(_2145.x, _2145.y), 0.0)) - _2138;
            }
            else
            {
                vec2 _2160 = max(_2118, vec2(0.001000000047497451305389404296875));
                _2591 = (length(_2125 / _2160) - 1.0) * min(_2160.x, _2160.y);
            }
            _2594 = _2593 * clamp(0.5 - _2591, 0.0, 1.0);
        }
        else
        {
            _2594 = _2593;
        }
        vec4 _1535 = _1515 * (_2590 * _2594);
        vec4 _2599 = vec4(0.0);
        do
        {
            float _2208 = _1535.w;
            if (_2208 < 9.9999997473787516355514526367188e-05)
            {
                _2599 = vec4(0.0);
                break;
            }
            _2599 = vec4(_1535.xyz / vec3(_2208), _2208);
            break;
        } while(false);
        vec4 _2600 = vec4(0.0);
        do
        {
            float _2232 = _1327.w;
            if (_2232 < 9.9999997473787516355514526367188e-05)
            {
                _2600 = vec4(0.0);
                break;
            }
            _2600 = vec4(_1327.xyz / vec3(_2232), _2232);
            break;
        } while(false);
        vec3 _2601 = vec3(0.0);
        switch (uint(_524.params.y))
        {
            case 1u:
            {
                _2601 = _2599.xyz * _2600.xyz;
                break;
            }
            case 2u:
            {
                _2601 = (_2599.xyz + _2600.xyz) - (_2599.xyz * _2600.xyz);
                break;
            }
            case 3u:
            {
                vec3 _2278 = (_2600.xyz * 2.0) * _2599.xyz;
                vec3 _2288 = vec3(1.0) - (((vec3(1.0) - _2600.xyz) * 2.0) * (vec3(1.0) - _2599.xyz));
                _2601 = vec3((_2600.x <= 0.5) ? _2278.x : _2288.x, (_2600.y <= 0.5) ? _2278.y : _2288.y, (_2600.z <= 0.5) ? _2278.z : _2288.z);
                break;
            }
            case 4u:
            {
                _2601 = min(_2599.xyz, _2600.xyz);
                break;
            }
            case 5u:
            {
                _2601 = max(_2599.xyz, _2600.xyz);
                break;
            }
            case 6u:
            {
                _2601 = vec3((_2599.x >= 1.0) ? 1.0 : min(1.0, _2600.x / max(1.0 - _2599.x, 9.9999997473787516355514526367188e-05)), (_2599.y >= 1.0) ? 1.0 : min(1.0, _2600.y / max(1.0 - _2599.y, 9.9999997473787516355514526367188e-05)), (_2599.z >= 1.0) ? 1.0 : min(1.0, _2600.z / max(1.0 - _2599.z, 9.9999997473787516355514526367188e-05)));
                break;
            }
            case 7u:
            {
                _2601 = vec3((_2599.x <= 0.0) ? 0.0 : (1.0 - min(1.0, (1.0 - _2600.x) / max(_2599.x, 9.9999997473787516355514526367188e-05))), (_2599.y <= 0.0) ? 0.0 : (1.0 - min(1.0, (1.0 - _2600.y) / max(_2599.y, 9.9999997473787516355514526367188e-05))), (_2599.z <= 0.0) ? 0.0 : (1.0 - min(1.0, (1.0 - _2600.z) / max(_2599.z, 9.9999997473787516355514526367188e-05))));
                break;
            }
            case 8u:
            {
                vec3 _2412 = (_2599.xyz * 2.0) * _2600.xyz;
                vec3 _2422 = vec3(1.0) - (((vec3(1.0) - _2599.xyz) * 2.0) * (vec3(1.0) - _2600.xyz));
                _2601 = vec3((_2599.x <= 0.5) ? _2412.x : _2422.x, (_2599.y <= 0.5) ? _2412.y : _2422.y, (_2599.z <= 0.5) ? _2412.z : _2422.z);
                break;
            }
            case 9u:
            {
                vec3 _2510 = _2599.xyz * 2.0;
                vec3 _2519 = _2600.xyz - (((vec3(1.0) - _2510) * _2600.xyz) * (vec3(1.0) - _2600.xyz));
                vec3 _2529 = _2600.xyz + ((_2510 - vec3(1.0)) * (vec3((_2600.x <= 0.25) ? (((((16.0 * _2600.x) - 12.0) * _2600.x) + 4.0) * _2600.x) : sqrt(_2600.x), (_2600.y <= 0.25) ? (((((16.0 * _2600.y) - 12.0) * _2600.y) + 4.0) * _2600.y) : sqrt(_2600.y), (_2600.z <= 0.25) ? (((((16.0 * _2600.z) - 12.0) * _2600.z) + 4.0) * _2600.z) : sqrt(_2600.z)) - _2600.xyz));
                _2601 = vec3((_2599.x <= 0.5) ? _2519.x : _2529.x, (_2599.y <= 0.5) ? _2519.y : _2529.y, (_2599.z <= 0.5) ? _2519.z : _2529.z);
                break;
            }
            case 10u:
            {
                _2601 = abs(_2599.xyz - _2600.xyz);
                break;
            }
            case 11u:
            {
                _2601 = (_2599.xyz + _2600.xyz) - ((_2599.xyz * 2.0) * _2600.xyz);
                break;
            }
            default:
            {
                _2601 = _2599.xyz;
                break;
            }
        }
        float _1619 = (_2599.w * _524.params.x) * _2588;
        float _1624 = 1.0 - _1619;
        float _1626 = _1619 + (_2600.w * _1624);
        vec3 _2602 = vec3(0.0);
        if (_1626 >= 9.9999997473787516355514526367188e-05)
        {
            _2602 = (((_2600.xyz * (_1624 * _2600.w)) + (_2601 * (_1619 * _2600.w))) + (_2599.xyz * ((1.0 - _2600.w) * _1619))) / vec3(_1626);
        }
        else
        {
            _2602 = vec3(0.0);
        }
        _2603 = vec4(_2602 * _1626, _1626);
        break;
    } while(false);
    _entryPointOutput = _2603;
}

