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
    float _1470 = _3012 * _2969;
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
    vec4 _3186 = vec4(0.0);
    if (input_material.y > 0.5)
    {
        _3186 = _1436 * _1567;
    }
    else
    {
        float _1579 = _1436.w * _1567;
        _3186 = vec4(_1436.xyz * _1579, _1579);
    }
    if (_3186.w < 0.001000000047497451305389404296875)
    {
        discard;
    }
    _entryPointOutput = _3186;
}

