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
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _7010 = vec4(0.0);
    do
    {
        vec4 _3441 = input_solid_radii * _1883.uniforms.scale_factor;
        float _3456 = input_solid_metrics.x * _1883.uniforms.scale_factor;
        bool _4326 = input_local_pos.y < 0.0;
        float _4340 = (input_local_pos.x < 0.0) ? (_4326 ? _3441.x : _3441.w) : (_4326 ? _3441.y : _3441.z);
        vec2 _4347 = (abs(input_local_pos) - input_size) + vec2(_4340);
        float _4359 = (min(max(_4347.x, _4347.y), 0.0) + length(max(_4347, vec2(0.0)))) - _4340;
        float _4574 = dFdxFine(_4359);
        float _4576 = dFdyFine(_4359);
        float _3535 = max(length(vec2(_4574, _4576)) * 0.5, 0.5);
        float _4587 = -_3535;
        float _4589 = smoothstep(_3535, _4587, _4359);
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
        vec4 _4764 = _1883.uniforms.clip_radii * _1883.uniforms.scale_factor;
        vec2 _4767 = _4597 - ((_1883.uniforms.clip_rect.xy + (_1883.uniforms.clip_rect.zw * 0.5)) * _1883.uniforms.scale_factor);
        bool _4921 = _4767.y < 0.0;
        float _4935 = (_4767.x < 0.0) ? (_4921 ? _4764.x : _4764.w) : (_4921 ? _4764.y : _4764.z);
        vec2 _4942 = (abs(_4767) - ((_1883.uniforms.clip_rect.zw * _1883.uniforms.scale_factor) * 0.5)) + vec2(_4935);
        float _4954 = (min(max(_4942.x, _4942.y), 0.0) + length(max(_4942, vec2(0.0)))) - _4935;
        float _4897 = dFdxFine(_4954);
        float _4900 = dFdyFine(_4954);
        float _4904 = max((abs(_4897) + abs(_4900)) * 0.5, 0.5);
        float _4613 = _6877 * smoothstep(_4904, -_4904, _4954);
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
        if (true && (((((_3631 + _3633) + _3636) + _3639) > 0.0) && true))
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
                _6961 = _4589 - smoothstep(_3535, _4587, _4359 + _3456);
            }
            else
            {
                _6961 = 0.0;
            }
            _6960 = _6961;
        }
        vec4 _7156 = vec4(0.0);
        if (_4589 > 0.0)
        {
            float _3771 = input_solid_fill.w * _4589;
            _7156 = vec4(input_solid_fill.xyz * _3771, _3771) * 1.0;
        }
        else
        {
            _7156 = vec4(0.0);
        }
        vec4 _7157 = vec4(0.0);
        if (_6960 > 0.0)
        {
            float _3797 = input_solid_border.w * _6960;
            _7157 = _7156 + (vec4(input_solid_border.xyz * _3797, _3797) * (1.0 - _7156.w));
        }
        else
        {
            _7157 = _7156;
        }
        vec4 _3817 = _7157 * _4613;
        if (_3817.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _7010 = _3817;
        break;
    } while(false);
    _entryPointOutput = _7010;
}

