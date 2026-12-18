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

const uint _653[256] = uint[](0u, 128u, 32u, 160u, 8u, 136u, 40u, 168u, 2u, 130u, 34u, 162u, 10u, 138u, 42u, 170u, 192u, 64u, 224u, 96u, 200u, 72u, 232u, 104u, 194u, 66u, 226u, 98u, 202u, 74u, 234u, 106u, 48u, 176u, 16u, 144u, 56u, 184u, 24u, 152u, 50u, 178u, 18u, 146u, 58u, 186u, 26u, 154u, 240u, 112u, 208u, 80u, 248u, 120u, 216u, 88u, 242u, 114u, 210u, 82u, 250u, 122u, 218u, 90u, 12u, 140u, 44u, 172u, 4u, 132u, 36u, 164u, 14u, 142u, 46u, 174u, 6u, 134u, 38u, 166u, 204u, 76u, 236u, 108u, 196u, 68u, 228u, 100u, 206u, 78u, 238u, 110u, 198u, 70u, 230u, 102u, 60u, 188u, 28u, 156u, 52u, 180u, 20u, 148u, 62u, 190u, 30u, 158u, 54u, 182u, 22u, 150u, 252u, 124u, 220u, 92u, 244u, 116u, 212u, 84u, 254u, 126u, 222u, 94u, 246u, 118u, 214u, 86u, 3u, 131u, 35u, 163u, 11u, 139u, 43u, 171u, 1u, 129u, 33u, 161u, 9u, 137u, 41u, 169u, 195u, 67u, 227u, 99u, 203u, 75u, 235u, 107u, 193u, 65u, 225u, 97u, 201u, 73u, 233u, 105u, 51u, 179u, 19u, 147u, 59u, 187u, 27u, 155u, 49u, 177u, 17u, 145u, 57u, 185u, 25u, 153u, 243u, 115u, 211u, 83u, 251u, 123u, 219u, 91u, 241u, 113u, 209u, 81u, 249u, 121u, 217u, 89u, 15u, 143u, 47u, 175u, 7u, 135u, 39u, 167u, 13u, 141u, 45u, 173u, 5u, 133u, 37u, 165u, 207u, 79u, 239u, 111u, 199u, 71u, 231u, 103u, 205u, 77u, 237u, 109u, 197u, 69u, 229u, 101u, 63u, 191u, 31u, 159u, 55u, 183u, 23u, 151u, 61u, 189u, 29u, 157u, 53u, 181u, 21u, 149u, 255u, 127u, 223u, 95u, 247u, 119u, 215u, 87u, 253u, 125u, 221u, 93u, 245u, 117u, 213u, 85u);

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
} _1877;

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
layout(location = 6) flat in vec4 input_solid_fill;
layout(location = 7) flat in vec4 input_solid_border;
layout(location = 8) flat in vec4 input_solid_radii;
layout(location = 10) flat in vec3 input_solid_metrics;
layout(location = 11) flat in uint input_solid_shape;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    uint _6953 = 0u;
    uint _6954 = 0u;
    uint _6955 = 0u;
    uint _6956 = 0u;
    vec4 _6957 = vec4(0.0);
    float _6958 = 0.0;
    float _6959 = 0.0;
    uint _6960 = 0u;
    float _6962 = 0.0;
    float _6963 = 0.0;
    float _6964 = 0.0;
    float _6965 = 0.0;
    vec4 _6966 = vec4(0.0);
    vec4 _6967 = vec4(0.0);
    vec4 _6968 = vec4(0.0);
    vec4 _6969 = vec4(0.0);
    vec4 _6971 = vec4(0.0);
    vec4 _7385 = vec4(0.0);
    if ((input_solid_shape & 2147483648u) != 0u)
    {
        _7385 = input_solid_fill;
        _6971 = vec4(0.0);
        _6969 = vec4(0.0);
        _6968 = vec4(0.0);
        _6967 = vec4(0.0);
        _6966 = input_solid_radii;
        _6965 = 0.0;
        _6964 = input_solid_border.x;
        _6963 = input_solid_metrics.y;
        _6962 = input_solid_metrics.z;
        _6960 = input_solid_shape & 268435456u;
        _6959 = input_solid_border.y;
        _6958 = 0.0;
        _6957 = vec4(0.0);
        _6956 = 0u;
        _6955 = 0u;
        _6954 = 0u;
        _6953 = 0u;
    }
    else
    {
        vec4 _3248 = instances_1._data[input_instance_id].shadow_color;
        _3248.w = 0.0;
        _7385 = _3248;
        _6971 = instances_1._data[input_instance_id].rect;
        _6969 = instances_1._data[input_instance_id].fill_color;
        _6968 = instances_1._data[input_instance_id].border_color;
        _6967 = instances_1._data[input_instance_id].gradient_to_color;
        _6966 = instances_1._data[input_instance_id].corner_radii;
        _6965 = instances_1._data[input_instance_id].border_width;
        _6964 = instances_1._data[input_instance_id].shadow_blur;
        _6963 = instances_1._data[input_instance_id].shadow_offset_x;
        _6962 = instances_1._data[input_instance_id].shadow_offset_y;
        _6960 = instances_1._data[input_instance_id].packed_flags & 3u;
        _6959 = instances_1._data[input_instance_id].noise_scale;
        _6958 = instances_1._data[input_instance_id].noise_intensity;
        _6957 = instances_1._data[input_instance_id].border_widths;
        _6956 = instances_1._data[input_instance_id].gradient_stop_offset;
        _6955 = instances_1._data[input_instance_id].gradient_stop_count;
        _6954 = instances_1._data[input_instance_id].shadow2_index;
        _6953 = instances_1._data[input_instance_id]._ext_reserved;
    }
    vec4 _7120 = vec4(0.0);
    do
    {
        vec4 _3527 = _6966 * _1877.uniforms.scale_factor;
        float _3542 = _6965 * _1877.uniforms.scale_factor;
        float _3546 = _6964 * _1877.uniforms.scale_factor;
        vec2 _3553 = vec2(_6963, _6962) * _1877.uniforms.scale_factor;
        bool _4412 = input_local_pos.y < 0.0;
        float _4414 = _3527.x;
        float _4416 = _3527.w;
        float _4422 = _3527.y;
        float _4424 = _3527.z;
        float _4426 = (input_local_pos.x < 0.0) ? (_4412 ? _4414 : _4416) : (_4412 ? _4422 : _4424);
        vec2 _4433 = (abs(input_local_pos) - input_size) + vec2(_4426);
        float _4445 = (min(max(_4433.x, _4433.y), 0.0) + length(max(_4433, vec2(0.0)))) - _4426;
        float _4660 = dFdxFine(_4445);
        float _4662 = dFdyFine(_4445);
        float _3621 = max(length(vec2(_4660, _4662)) * 0.5, 0.5);
        float _4673 = -_3621;
        float _4675 = smoothstep(_3621, _4673, _4445);
        bvec2 _4682 = bvec2(_1877.uniforms.raster_clip_pos != 0u);
        vec2 _4683 = vec2(_4682.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4682.y ? gl_FragCoord.xy.y : input_screen_pos.y);
        float _6987 = 0.0;
        do
        {
            if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
            {
                _6987 = 1.0;
                break;
            }
            vec2 _4761 = abs(_4683 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1877.uniforms.scale_factor)) - ((input_rect_clip.zw * _1877.uniforms.scale_factor) * 0.5);
            float _4774 = min(max(_4761.x, _4761.y), 0.0) + length(max(_4761, vec2(0.0)));
            float _4747 = max((abs(dFdxFine(_4774)) + abs(dFdyFine(_4774))) * 0.5, 0.5);
            _6987 = smoothstep(_4747, -_4747, _4774);
            break;
        } while(false);
        float _7027 = 0.0;
        do
        {
            if (_1877.uniforms.clip_shape_kind == 0u)
            {
                _7027 = 1.0;
                break;
            }
            vec2 _4834 = (_1877.uniforms.clip_rect.xy + (_1877.uniforms.clip_rect.zw * 0.5)) * _1877.uniforms.scale_factor;
            vec2 _4841 = (_1877.uniforms.clip_rect.zw * _1877.uniforms.scale_factor) * 0.5;
            float _7025 = 0.0;
            if (_1877.uniforms.clip_shape_kind == 1u)
            {
                vec4 _4850 = _1877.uniforms.clip_radii * _1877.uniforms.scale_factor;
                vec2 _4853 = _4683 - _4834;
                bool _5007 = _4853.y < 0.0;
                float _5021 = (_4853.x < 0.0) ? (_5007 ? _4850.x : _4850.w) : (_5007 ? _4850.y : _4850.z);
                vec2 _5028 = (abs(_4853) - _4841) + vec2(_5021);
                _7025 = (min(max(_5028.x, _5028.y), 0.0) + length(max(_5028, vec2(0.0)))) - _5021;
            }
            else
            {
                float _7026 = 0.0;
                if (_1877.uniforms.clip_shape_kind == 2u)
                {
                    _7026 = length((_4683 - _4834) / max(_4841, vec2(0.001000000047497451305389404296875))) - 1.0;
                }
                else
                {
                    if (_1877.uniforms.clip_shape_kind == 3u)
                    {
                        uint _4874 = min(_1877.uniforms.clip_point_count, 32u);
                        uint _4877 = min(_1877.uniforms.clip_contour_count, 8u);
                        if ((_4874 < 3u) || (_4877 == 0u))
                        {
                            _7027 = 1.0;
                            break;
                        }
                        vec2 _4892 = _4683 - (_1877.uniforms.clip_rect.xy * _1877.uniforms.scale_factor);
                        bool _7008 = false;
                        do
                        {
                            if (_1877.uniforms.clip_fill_rule == 0u)
                            {
                                bool _7007 = false;
                                _7007 = false;
                                uint _5091 = 0u;
                                bool _7133 = false;
                                for (uint _7006 = 0u, _7017 = 0u; _7006 < _4877; _7017 = _5091, _7007 = _7133, _7006++)
                                {
                                    _5091 = min(_1877.uniforms.clip_polygon_end_points[_7006 / 4u][_7006 % 4u], _4874);
                                    if (_5091 <= (_7017 + 1u))
                                    {
                                        _7133 = _7007;
                                        continue;
                                    }
                                    bool _7020 = false;
                                    _7020 = _7007;
                                    bool _7138 = false;
                                    for (uint _7018 = _7017; _7018 < _5091; _7020 = _7138, _7018++)
                                    {
                                        uint _5107 = _7018 + 1u;
                                        uint _5113 = (_5107 < _5091) ? _5107 : _7017;
                                        uint _5206 = _7018 / 2u;
                                        bvec2 _5216 = bvec2((_7018 % 2u) == 0u);
                                        vec2 _5119 = vec2(_5216.x ? _1877.uniforms.clip_polygon_points[_5206].xy.x : _1877.uniforms.clip_polygon_points[_5206].zw.x, _5216.y ? _1877.uniforms.clip_polygon_points[_5206].xy.y : _1877.uniforms.clip_polygon_points[_5206].zw.y) * _1877.uniforms.scale_factor;
                                        uint _5222 = _5113 / 2u;
                                        bvec2 _5232 = bvec2((_5113 % 2u) == 0u);
                                        vec2 _5125 = vec2(_5232.x ? _1877.uniforms.clip_polygon_points[_5222].xy.x : _1877.uniforms.clip_polygon_points[_5222].zw.x, _5232.y ? _1877.uniforms.clip_polygon_points[_5222].xy.y : _1877.uniforms.clip_polygon_points[_5222].zw.y) * _1877.uniforms.scale_factor;
                                        float _5127 = _5125.y;
                                        float _5129 = _5119.y;
                                        float _5130 = _5127 - _5129;
                                        float _5142 = _4892.y;
                                        float _5155 = _5119.x;
                                        if (((_5129 > _5142) != (_5127 > _5142)) && (_4892.x < ((((_5125.x - _5155) * (_5142 - _5129)) / ((abs(_5130) < 9.9999997473787516355514526367188e-05) ? ((_5130 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5130)) + _5155)))
                                        {
                                            _7138 = !_7020;
                                        }
                                        else
                                        {
                                            _7138 = _7020;
                                        }
                                    }
                                    _7133 = _7020;
                                }
                                _7008 = _7007;
                                break;
                            }
                            int _6989 = 0;
                            _6989 = 0;
                            uint _5262 = 0u;
                            int _7121 = 0;
                            for (uint _6988 = 0u, _6990 = 0u; _6988 < _4877; _6990 = _5262, _6989 = _7121, _6988++)
                            {
                                _5262 = min(_1877.uniforms.clip_polygon_end_points[_6988 / 4u][_6988 % 4u], _4874);
                                if (_5262 <= (_6990 + 1u))
                                {
                                    _7121 = _6989;
                                    continue;
                                }
                                int _6993 = 0;
                                _6993 = _6989;
                                int _7128 = 0;
                                for (uint _6991 = _6990; _6991 < _5262; _6993 = _7128, _6991++)
                                {
                                    uint _5278 = _6991 + 1u;
                                    uint _5284 = (_5278 < _5262) ? _5278 : _6990;
                                    uint _5399 = _6991 / 2u;
                                    bvec2 _5409 = bvec2((_6991 % 2u) == 0u);
                                    vec2 _5290 = vec2(_5409.x ? _1877.uniforms.clip_polygon_points[_5399].xy.x : _1877.uniforms.clip_polygon_points[_5399].zw.x, _5409.y ? _1877.uniforms.clip_polygon_points[_5399].xy.y : _1877.uniforms.clip_polygon_points[_5399].zw.y) * _1877.uniforms.scale_factor;
                                    uint _5415 = _5284 / 2u;
                                    bvec2 _5425 = bvec2((_5284 % 2u) == 0u);
                                    vec2 _5296 = vec2(_5425.x ? _1877.uniforms.clip_polygon_points[_5415].xy.x : _1877.uniforms.clip_polygon_points[_5415].zw.x, _5425.y ? _1877.uniforms.clip_polygon_points[_5415].xy.y : _1877.uniforms.clip_polygon_points[_5415].zw.y) * _1877.uniforms.scale_factor;
                                    float _5298 = _5290.y;
                                    float _5300 = _4892.y;
                                    if (_5298 <= _5300)
                                    {
                                        float _5304 = _5296.y;
                                        int _7129 = 0;
                                        if (_5304 > _5300)
                                        {
                                            float _5312 = _5290.x;
                                            int _7130 = 0;
                                            if ((((_5296.x - _5312) * (_5300 - _5298)) - ((_4892.x - _5312) * (_5304 - _5298))) > 0.0)
                                            {
                                                _7130 = _6993 + 1;
                                            }
                                            else
                                            {
                                                _7130 = _6993;
                                            }
                                            _7129 = _7130;
                                        }
                                        else
                                        {
                                            _7129 = _6993;
                                        }
                                        _7128 = _7129;
                                    }
                                    else
                                    {
                                        float _5341 = _5296.y;
                                        int _7131 = 0;
                                        if (_5341 <= _5300)
                                        {
                                            float _5349 = _5290.x;
                                            int _7132 = 0;
                                            if ((((_5296.x - _5349) * (_5300 - _5298)) - ((_4892.x - _5349) * (_5341 - _5298))) < 0.0)
                                            {
                                                _7132 = _6993 - 1;
                                            }
                                            else
                                            {
                                                _7132 = _6993;
                                            }
                                            _7131 = _7132;
                                        }
                                        else
                                        {
                                            _7131 = _6993;
                                        }
                                        _7128 = _7131;
                                    }
                                }
                                _7121 = _6993;
                            }
                            _7008 = _6989 != 0;
                            break;
                        } while(false);
                        float _7010 = 0.0;
                        uint _7011 = 0u;
                        _7011 = 0u;
                        _7010 = uintBitsToFloat(0x7f800000u /* inf */);
                        uint _4909 = 0u;
                        float _7134 = 0.0;
                        for (uint _7009 = 0u; _7009 < _4877; _7011 = _4909, _7010 = _7134, _7009++)
                        {
                            _4909 = min(_1877.uniforms.clip_polygon_end_points[_7009 / 4u][_7009 % 4u], _4874);
                            if (_4909 <= (_7011 + 1u))
                            {
                                _7134 = _7010;
                                continue;
                            }
                            float _7014 = 0.0;
                            _7014 = _7010;
                            for (uint _7012 = _7011; _7012 < _4909; )
                            {
                                uint _4925 = _7012 + 1u;
                                uint _4931 = (_4925 < _4909) ? _4925 : _7011;
                                uint _5439 = _7012 / 2u;
                                bvec2 _5449 = bvec2((_7012 % 2u) == 0u);
                                vec2 _4937 = vec2(_5449.x ? _1877.uniforms.clip_polygon_points[_5439].xy.x : _1877.uniforms.clip_polygon_points[_5439].zw.x, _5449.y ? _1877.uniforms.clip_polygon_points[_5439].xy.y : _1877.uniforms.clip_polygon_points[_5439].zw.y) * _1877.uniforms.scale_factor;
                                uint _5455 = _4931 / 2u;
                                bvec2 _5465 = bvec2((_4931 % 2u) == 0u);
                                vec2 _5474 = (vec2(_5465.x ? _1877.uniforms.clip_polygon_points[_5455].xy.x : _1877.uniforms.clip_polygon_points[_5455].zw.x, _5465.y ? _1877.uniforms.clip_polygon_points[_5455].xy.y : _1877.uniforms.clip_polygon_points[_5455].zw.y) * _1877.uniforms.scale_factor) - _4937;
                                _7014 = min(_7014, length(_4892 - (_4937 + (_5474 * clamp(dot(_4892 - _4937, _5474) / max(dot(_5474, _5474), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                _7012++;
                                continue;
                            }
                            _7134 = _7014;
                        }
                        float _4968 = max(length(vec2(dFdxFine(_4683.x), dFdyFine(_4683.y))) * 0.5, 0.75);
                        _7027 = smoothstep(_4968, -_4968, _7008 ? (-_7010) : _7010);
                        break;
                    }
                    _7026 = 1.0;
                }
                _7025 = _7026;
            }
            float _4990 = max((abs(dFdxFine(_7025)) + abs(dFdyFine(_7025))) * 0.5, 0.5);
            _7027 = smoothstep(_4990, -_4990, _7025);
            break;
        } while(false);
        float _4699 = _6987 * _7027;
        SPIRV_CROSS_BRANCH
        if ((((true && (_6960 == 0u)) && (_6965 == 0.0)) && all(equal(_6957, vec4(0.0)))) && (_7385.w == 0.0))
        {
            float _3689 = _6969.w * _4675;
            vec4 _3704 = vec4(_6969.xyz * _3689, _3689) * _4699;
            if (_3704.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _7120 = _3704;
            break;
        }
        vec4 _3715 = _6957 * _1877.uniforms.scale_factor;
        float _3717 = _3715.x;
        float _3719 = _3715.y;
        float _3722 = _3715.z;
        float _3725 = _3715.w;
        bool _3743 = _4675 > 0.0;
        float _7070 = 0.0;
        if (true && (((((_3717 + _3719) + _3722) + _3725) > 0.0) && true))
        {
            vec4 _3812 = max(_3527 - vec4(max(_3717, _3725), max(_3717, _3719), max(_3722, _3719), max(_3722, _3725)), vec4(0.0));
            vec2 _3816 = input_local_pos - vec2((_3725 - _3719) * 0.5, (_3717 - _3722) * 0.5);
            bool _5504 = _3816.y < 0.0;
            float _5518 = (_3816.x < 0.0) ? (_5504 ? _3812.x : _3812.w) : (_5504 ? _3812.y : _3812.z);
            vec2 _5525 = (abs(_3816) - max(vec2(input_size.x - ((_3719 + _3725) * 0.5), input_size.y - ((_3717 + _3722) * 0.5)), vec2(0.0))) + vec2(_5518);
            _7070 = _4675 - smoothstep(_3621, _4673, (min(max(_5525.x, _5525.y), 0.0) + length(max(_5525, vec2(0.0)))) - _5518);
        }
        else
        {
            float _7071 = 0.0;
            if (true && (_3542 > 0.0))
            {
                _7071 = _4675 - smoothstep(_3621, _4673, _4445 + _3542);
            }
            else
            {
                _7071 = 0.0;
            }
            _7070 = _7071;
        }
        uint _3913 = _6960 & 255u;
        uint _3917 = (_6960 >> 8u) & 255u;
        uint _3921 = (_6960 >> 16u) & 255u;
        bool _3925 = (_6960 & 33554432u) != 0u;
        vec4 _7393 = vec4(0.0);
        _7393 = vec4(0.0);
        vec4 _7413 = vec4(0.0);
        SPIRV_CROSS_LOOP
        for (uint _7048 = 0u; _7048 < 2u; _7393 = _7413, _7048++)
        {
            bool _3933 = _7048 == 0u;
            if (true && (_3933 ? (_3546 > 0.0) : _3925))
            {
                vec2 _7095 = vec2(0.0);
                vec2 _7097 = vec2(0.0);
                vec4 _7100 = vec4(0.0);
                vec4 _7106 = vec4(0.0);
                float _7110 = 0.0;
                if (_3933)
                {
                    float _3959 = ((_6960 & 268435456u) != 0u) ? (_6959 * _1877.uniforms.scale_factor) : 0.0;
                    _7110 = _3546;
                    _7106 = _7385;
                    _7100 = max(_3527 + vec4(_3959), vec4(0.0));
                    _7097 = max(input_size + vec2(_3959), vec2(0.0));
                    _7095 = _3553;
                }
                else
                {
                    _7110 = shadow_params_1._data[_6954].blur * _1877.uniforms.scale_factor;
                    _7106 = shadow_params_1._data[_6954].color;
                    _7100 = _3527;
                    _7097 = input_size;
                    _7095 = vec2(shadow_params_1._data[_6954].offset_x, shadow_params_1._data[_6954].offset_y) * _1877.uniforms.scale_factor;
                }
                vec2 _4024 = input_local_pos - _7095;
                bool _5644 = _4024.y < 0.0;
                float _5658 = (_4024.x < 0.0) ? (_5644 ? _7100.x : _7100.w) : (_5644 ? _7100.y : _7100.z);
                vec2 _5665 = (abs(_4024) - _7097) + vec2(_5658);
                float _4041 = _7106.w * (smoothstep(_7110, -_7110, (min(max(_5665.x, _5665.y), 0.0) + length(max(_5665, vec2(0.0)))) - _5658) * (1.0 - _4675));
                _7413 = _7393 + (vec4(_7106.xyz * _4041, _4041) * (1.0 - _7393.w));
            }
            else
            {
                _7413 = _7393;
            }
        }
        vec4 _7409 = vec4(0.0);
        if (true && _3743)
        {
            vec4 _7389 = vec4(0.0);
            if (_3913 > 0u)
            {
                float _5751 = ((_6964 * 2.0) + abs(_6963)) + abs(_6962);
                float _7049 = 0.0;
                if ((_6960 & 268435456u) != 0u)
                {
                    _7049 = _5751 + max(_6959, 0.0);
                }
                else
                {
                    _7049 = _5751;
                }
                float _7050 = 0.0;
                if (_3925)
                {
                    _7050 = max(_7049, ((shadow_params_1._data[_6954].blur * 2.0) + abs(shadow_params_1._data[_6954].offset_x)) + abs(shadow_params_1._data[_6954].offset_y));
                }
                else
                {
                    _7050 = _7049;
                }
                float _5801 = _7050 + (1.0 / _1877.uniforms.scale_factor);
                vec2 _4094 = ((input_uv * (_6971.zw + vec2(_5801 * 2.0))) - vec2(_5801)) / max(_6971.zw, vec2(0.001000000047497451305389404296875));
                float _7051 = 0.0;
                if (_3913 == 4u)
                {
                    vec2 _4104 = vec2(0.5 + _6963, 0.5 + _6962);
                    float _7052 = 0.0;
                    if ((_6960 & 536870912u) != 0u)
                    {
                        _7052 = length((_4094 - _4104) / max(vec2(_6959, _6958), vec2(9.9999997473787516355514526367188e-05)));
                    }
                    else
                    {
                        _7052 = length(_4094 - _4104) * 2.0;
                    }
                    _7051 = _7052;
                }
                else
                {
                    float _7053 = 0.0;
                    if (_3913 == 5u)
                    {
                        _7053 = fract(((atan(_4094.y - 0.5, _4094.x - 0.5) - uintBitsToFloat(_6953)) * 0.15915493667125701904296875) + 0.5);
                    }
                    else
                    {
                        vec2 _4151 = clamp(_4094, vec2(0.0), vec2(1.0));
                        float _7054 = 0.0;
                        if (_3913 == 1u)
                        {
                            _7054 = _4151.y;
                        }
                        else
                        {
                            float _7055 = 0.0;
                            if (_3913 == 2u)
                            {
                                _7055 = _4151.x;
                            }
                            else
                            {
                                _7055 = (_4151.x + _4151.y) * 0.5;
                            }
                            _7054 = _7055;
                        }
                        _7053 = _7054;
                    }
                    _7051 = _7053;
                }
                uint _4177 = (_6960 >> 26u) & 3u;
                float _7056 = 0.0;
                if (_4177 == 1u)
                {
                    _7056 = fract(_7051);
                }
                else
                {
                    float _7057 = 0.0;
                    if (_4177 == 2u)
                    {
                        float _4189 = mod(abs(_7051), 2.0);
                        _7057 = (_4189 > 1.0) ? (2.0 - _4189) : _4189;
                    }
                    else
                    {
                        _7057 = clamp(_7051, 0.0, 1.0);
                    }
                    _7056 = _7057;
                }
                vec4 _7386 = vec4(0.0);
                if (_6955 > 0u)
                {
                    vec4 _7062 = vec4(0.0);
                    do
                    {
                        if (_6955 == 0u)
                        {
                            _7062 = vec4(0.0);
                            break;
                        }
                        if (_6955 > 16u)
                        {
                            _7062 = vec4(1.0, 0.0, 1.0, 1.0);
                            break;
                        }
                        if (_6955 == 1u)
                        {
                            _7062 = grad_stops_1._data[_6956].color;
                            break;
                        }
                        uint _5841 = (_6956 + _6955) - 1u;
                        float _5847 = clamp(_7056, grad_stops_1._data[_6956].position, grad_stops_1._data[_5841].position);
                        vec4 _7059 = vec4(0.0);
                        _7059 = grad_stops_1._data[_5841].color;
                        bool _7422 = false;
                        vec4 _7139 = vec4(0.0);
                        uint _7058 = 0u;
                        bool _7060 = false;
                        for (; _7058 < (_6955 - 1u); _7060 = _7422, _7059 = _7139, _7058++)
                        {
                            uint _5863 = _6956 + _7058;
                            uint _5879 = _5863 + 1u;
                            bool _5903 = ((!_7060) && (_5847 >= grad_stops_1._data[_5863].position)) && (_5847 <= grad_stops_1._data[_5879].position);
                            if (_5903)
                            {
                                float _5909 = grad_stops_1._data[_5879].position - grad_stops_1._data[_5863].position;
                                vec4 _5927 = mix(vec4(grad_stops_1._data[_5863].color.xyz * grad_stops_1._data[_5863].color.w, grad_stops_1._data[_5863].color.w), vec4(grad_stops_1._data[_5879].color.xyz * grad_stops_1._data[_5879].color.w, grad_stops_1._data[_5879].color.w), vec4((_5909 > 9.9999999747524270787835121154785e-07) ? ((_5847 - grad_stops_1._data[_5863].position) / _5909) : 0.0));
                                float _5966 = _5927.w;
                                vec4 _5979 = vec4(_5927.xyz / vec3(_5966), _5966);
                                bvec4 _5980 = bvec4(_5966 > 9.9999999747524270787835121154785e-07);
                                _7139 = vec4(_5980.x ? _5979.x : vec4(0.0).x, _5980.y ? _5979.y : vec4(0.0).y, _5980.z ? _5979.z : vec4(0.0).z, _5980.w ? _5979.w : vec4(0.0).w);
                            }
                            else
                            {
                                _7139 = _7059;
                            }
                            _7422 = _5903 ? true : _7060;
                        }
                        _7062 = _7059;
                        break;
                    } while(false);
                    _7386 = _7062;
                }
                else
                {
                    vec4 _4222 = mix(vec4(_6969.xyz * _6969.w, _6969.w), vec4(_6967.xyz * _6967.w, _6967.w), vec4(_7056));
                    float _6011 = _4222.w;
                    vec4 _6024 = vec4(_4222.xyz / vec3(_6011), _6011);
                    bvec4 _6025 = bvec4(_6011 > 9.9999999747524270787835121154785e-07);
                    _7386 = vec4(_6025.x ? _6024.x : vec4(0.0).x, _6025.y ? _6024.y : vec4(0.0).y, _6025.z ? _6024.z : vec4(0.0).z, _6025.w ? _6024.w : vec4(0.0).w);
                }
                vec3 _4235 = clamp(_7386.xyz + vec3((float(_653[((uint(input_screen_pos.y) & 15u) * 16u) + (uint(input_screen_pos.x) & 15u)]) - 127.5) * 1.5378700481960549950599670410156e-05), vec3(0.0), vec3(1.0));
                vec4 _7324 = _7386;
                _7324.x = _4235.x;
                _7324.y = _4235.y;
                _7324.z = _4235.z;
                _7389 = _7324;
            }
            else
            {
                _7389 = _6969;
            }
            vec4 _7390 = vec4(0.0);
            if ((_3917 > 0u) && (_6959 > 0.0))
            {
                float _7063 = 0.0;
                if (_3917 == 1u)
                {
                    float _6069 = float(_3921);
                    vec2 _6075 = ((input_local_pos / vec2(_1877.uniforms.scale_factor)) / vec2(max(_6959, 0.001000000047497451305389404296875))) + vec2(_6069 * 17.299999237060546875, _6069 * 31.700000762939453125);
                    vec2 _6077 = floor(_6075);
                    vec2 _6079 = fract(_6075);
                    vec2 _6087 = (_6079 * _6079) * (vec2(3.0) - (_6079 * 2.0));
                    uint _6130 = uint(abs(_6077.y) * 1000.0) * 2654435761u;
                    uint _6142 = (_6130 ^ 61u) ^ (_6130 >> 16u);
                    uint _6146 = _6142 + (_6142 << 3u);
                    uint _6152 = (_6146 ^ (_6146 >> 4u)) * 668265261u;
                    uint _6132 = uint(abs(_6077.x) * 1000.0) ^ (_6152 ^ (_6152 >> 15u));
                    uint _6164 = (_6132 ^ 61u) ^ (_6132 >> 16u);
                    uint _6168 = _6164 + (_6164 << 3u);
                    uint _6174 = (_6168 ^ (_6168 >> 4u)) * 668265261u;
                    vec2 _6091 = _6077 + vec2(1.0, 0.0);
                    uint _6198 = uint(abs(_6091.y) * 1000.0) * 2654435761u;
                    uint _6210 = (_6198 ^ 61u) ^ (_6198 >> 16u);
                    uint _6214 = _6210 + (_6210 << 3u);
                    uint _6220 = (_6214 ^ (_6214 >> 4u)) * 668265261u;
                    uint _6200 = uint(abs(_6091.x) * 1000.0) ^ (_6220 ^ (_6220 >> 15u));
                    uint _6232 = (_6200 ^ 61u) ^ (_6200 >> 16u);
                    uint _6236 = _6232 + (_6232 << 3u);
                    uint _6242 = (_6236 ^ (_6236 >> 4u)) * 668265261u;
                    vec2 _6094 = _6077 + vec2(0.0, 1.0);
                    uint _6266 = uint(abs(_6094.y) * 1000.0) * 2654435761u;
                    uint _6278 = (_6266 ^ 61u) ^ (_6266 >> 16u);
                    uint _6282 = _6278 + (_6278 << 3u);
                    uint _6288 = (_6282 ^ (_6282 >> 4u)) * 668265261u;
                    uint _6268 = uint(abs(_6094.x) * 1000.0) ^ (_6288 ^ (_6288 >> 15u));
                    uint _6300 = (_6268 ^ 61u) ^ (_6268 >> 16u);
                    uint _6304 = _6300 + (_6300 << 3u);
                    uint _6310 = (_6304 ^ (_6304 >> 4u)) * 668265261u;
                    vec2 _6097 = _6077 + vec2(1.0);
                    uint _6334 = uint(abs(_6097.y) * 1000.0) * 2654435761u;
                    uint _6346 = (_6334 ^ 61u) ^ (_6334 >> 16u);
                    uint _6350 = _6346 + (_6346 << 3u);
                    uint _6356 = (_6350 ^ (_6350 >> 4u)) * 668265261u;
                    uint _6336 = uint(abs(_6097.x) * 1000.0) ^ (_6356 ^ (_6356 >> 15u));
                    uint _6368 = (_6336 ^ 61u) ^ (_6336 >> 16u);
                    uint _6372 = _6368 + (_6368 << 3u);
                    uint _6378 = (_6372 ^ (_6372 >> 4u)) * 668265261u;
                    float _6102 = _6087.x;
                    _7063 = mix(mix(float(_6174 ^ (_6174 >> 15u)) * 2.3283064365386962890625e-10, float(_6242 ^ (_6242 >> 15u)) * 2.3283064365386962890625e-10, _6102), mix(float(_6310 ^ (_6310 >> 15u)) * 2.3283064365386962890625e-10, float(_6378 ^ (_6378 >> 15u)) * 2.3283064365386962890625e-10, _6102), _6087.y) - 0.5;
                }
                else
                {
                    float _7064 = 0.0;
                    if (_3917 == 2u)
                    {
                        uint _4276 = _3921 ^ (_1877.uniforms.frame_seed & 255u);
                        vec2 _6399 = floor(input_screen_pos) + vec2(float(_4276 & 255u) * 3.7000000476837158203125, float((_4276 >> 8u) & 255u) * 5.099999904632568359375);
                        uint _6420 = uint(abs(_6399.y) * 1000.0) * 2654435761u;
                        uint _6432 = (_6420 ^ 61u) ^ (_6420 >> 16u);
                        uint _6436 = _6432 + (_6432 << 3u);
                        uint _6442 = (_6436 ^ (_6436 >> 4u)) * 668265261u;
                        uint _6422 = uint(abs(_6399.x) * 1000.0) ^ (_6442 ^ (_6442 >> 15u));
                        uint _6454 = (_6422 ^ 61u) ^ (_6422 >> 16u);
                        uint _6458 = _6454 + (_6454 << 3u);
                        uint _6464 = (_6458 ^ (_6458 >> 4u)) * 668265261u;
                        _7064 = (float(_6464 ^ (_6464 >> 15u)) * 2.3283064365386962890625e-10) - 0.5;
                    }
                    else
                    {
                        _7064 = 0.0;
                    }
                    _7063 = _7064;
                }
                float _4287 = _7063 * _6958;
                _7390 = clamp(_7389 + vec4(_4287, _4287, _4287, 0.0), vec4(0.0), vec4(1.0));
            }
            else
            {
                _7390 = _7389;
            }
            float _4301 = _7390.w * _4675;
            _7409 = _7393 + (vec4(_7390.xyz * _4301, _4301) * (1.0 - _7393.w));
        }
        else
        {
            _7409 = _7393;
        }
        vec4 _7410 = vec4(0.0);
        if ((true && ((_6960 & 16777216u) != 0u)) && _3743)
        {
            vec2 _4324 = input_local_pos - _3553;
            bool _6528 = _4324.y < 0.0;
            float _6542 = (_4324.x < 0.0) ? (_6528 ? _4414 : _4416) : (_6528 ? _4422 : _4424);
            vec2 _6549 = (abs(_4324) - input_size) + vec2(_6542);
            float _4345 = _7385.w * (_4675 * smoothstep(-max(_3546, 1.0), 0.0, (min(max(_6549.x, _6549.y), 0.0) + length(max(_6549, vec2(0.0)))) - _6542));
            _7410 = _7409 + (vec4(_7385.xyz * _4345, _4345) * (1.0 - _7409.w));
        }
        else
        {
            _7410 = _7409;
        }
        vec4 _7411 = vec4(0.0);
        if (true && (_7070 > 0.0))
        {
            float _4373 = _6968.w * _7070;
            _7411 = _7410 + (vec4(_6968.xyz * _4373, _4373) * (1.0 - _7410.w));
        }
        else
        {
            _7411 = _7410;
        }
        vec4 _4393 = _7411 * _4699;
        if (_4393.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _7120 = _4393;
        break;
    } while(false);
    _entryPointOutput = _7120;
}

