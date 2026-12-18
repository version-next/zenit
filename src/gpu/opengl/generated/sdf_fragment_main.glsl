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
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _6990 = vec4(0.0);
    do
    {
        vec4 _3451 = instances_1._data[input_instance_id].corner_radii * _1877.uniforms.scale_factor;
        float _3466 = instances_1._data[input_instance_id].border_width * _1877.uniforms.scale_factor;
        float _3470 = instances_1._data[input_instance_id].shadow_blur * _1877.uniforms.scale_factor;
        vec2 _3477 = vec2(instances_1._data[input_instance_id].shadow_offset_x, instances_1._data[input_instance_id].shadow_offset_y) * _1877.uniforms.scale_factor;
        bool _3481 = instances_1._data[input_instance_id].shape_type == 0u;
        float _6844 = 0.0;
        if (_3481)
        {
            bool _4336 = input_local_pos.y < 0.0;
            float _4350 = (input_local_pos.x < 0.0) ? (_4336 ? _3451.x : _3451.w) : (_4336 ? _3451.y : _3451.z);
            vec2 _4357 = (abs(input_local_pos) - input_size) + vec2(_4350);
            _6844 = (min(max(_4357.x, _4357.y), 0.0) + length(max(_4357, vec2(0.0)))) - _4350;
        }
        else
        {
            float _6845 = 0.0;
            if (instances_1._data[input_instance_id].shape_type == 1u)
            {
                _6845 = length(input_local_pos) - min(input_size.x, input_size.y);
            }
            else
            {
                float _6846 = 0.0;
                if (instances_1._data[input_instance_id].shape_type == 2u)
                {
                    _6846 = abs(input_local_pos.y) - _3451.x;
                }
                else
                {
                    float _6847 = 0.0;
                    if (instances_1._data[input_instance_id].shape_type == 3u)
                    {
                        float _3522 = _3451.x;
                        float _6843 = 0.0;
                        do
                        {
                            float _4399 = _3466 * 0.5;
                            float _4409 = abs(length(input_local_pos) - (_3522 - _4399)) - _4399;
                            float _4413 = clamp(instances_1._data[input_instance_id].shadow_offset_y - instances_1._data[input_instance_id].shadow_offset_x, 0.0, 6.283185482025146484375);
                            if (_4413 >= 6.283085346221923828125)
                            {
                                _6843 = _4409;
                                break;
                            }
                            if (_4413 <= 0.0)
                            {
                                _6843 = max(_4409, 0.0) + 1.0;
                                break;
                            }
                            float _4429 = max(_3522 - _3466, 0.0);
                            vec2 _4478 = vec2(cos(instances_1._data[input_instance_id].shadow_offset_x), sin(instances_1._data[input_instance_id].shadow_offset_x));
                            float _4485 = _3522 - _4429;
                            vec2 _4486 = _4478 * _4485;
                            vec2 _4489 = input_local_pos - (_4478 * _4429);
                            float _4437 = instances_1._data[input_instance_id].shadow_offset_x + _4413;
                            vec2 _4514 = vec2(cos(_4437), sin(_4437));
                            vec2 _4522 = _4514 * _4485;
                            vec2 _4525 = input_local_pos - (_4514 * _4429);
                            float _4442 = min(length(_4489 - (_4486 * clamp(dot(_4489, _4486) / max(dot(_4486, _4486), 9.9999999747524270787835121154785e-07), 0.0, 1.0))), length(_4525 - (_4522 * clamp(dot(_4525, _4522) / max(dot(_4522, _4522), 9.9999999747524270787835121154785e-07), 0.0, 1.0))));
                            float _4450 = atan(input_local_pos.y, input_local_pos.x) - instances_1._data[input_instance_id].shadow_offset_x;
                            _6843 = ((_4450 - (floor(_4450 * 0.15915493667125701904296875) * 6.283185482025146484375)) <= _4413) ? max(_4409, -_4442) : _4442;
                            break;
                        } while(false);
                        _6847 = _6843;
                    }
                    else
                    {
                        float _6848 = 0.0;
                        if (instances_1._data[input_instance_id].shape_type == 4u)
                        {
                            float _6842 = 0.0;
                            do
                            {
                                vec2 _4550 = max(input_size, vec2(0.001000000047497451305389404296875));
                                float _4555 = length(input_local_pos / _4550);
                                if (_4555 < 9.9999999747524270787835121154785e-07)
                                {
                                    _6842 = -min(_4550.x, _4550.y);
                                    break;
                                }
                                _6842 = (_4555 - 1.0) / max(length(input_local_pos / (_4550 * _4550)) / _4555, 9.9999999747524270787835121154785e-07);
                                break;
                            } while(false);
                            _6848 = _6842;
                        }
                        else
                        {
                            _6848 = 1.0;
                        }
                        _6847 = _6848;
                    }
                    _6846 = _6847;
                }
                _6845 = _6846;
            }
            _6844 = _6845;
        }
        float _4584 = dFdxFine(_6844);
        float _4586 = dFdyFine(_6844);
        float _3545 = max(length(vec2(_4584, _4586)) * 0.5, 0.5);
        float _4597 = -_3545;
        float _4599 = smoothstep(_3545, _4597, _6844);
        bvec2 _4606 = bvec2(_1877.uniforms.raster_clip_pos != 0u);
        vec2 _4607 = vec2(_4606.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4606.y ? gl_FragCoord.xy.y : input_screen_pos.y);
        float _6857 = 0.0;
        do
        {
            if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
            {
                _6857 = 1.0;
                break;
            }
            vec2 _4685 = abs(_4607 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1877.uniforms.scale_factor)) - ((input_rect_clip.zw * _1877.uniforms.scale_factor) * 0.5);
            float _4698 = min(max(_4685.x, _4685.y), 0.0) + length(max(_4685, vec2(0.0)));
            float _4671 = max((abs(dFdxFine(_4698)) + abs(dFdyFine(_4698))) * 0.5, 0.5);
            _6857 = smoothstep(_4671, -_4671, _4698);
            break;
        } while(false);
        float _6897 = 0.0;
        do
        {
            if (_1877.uniforms.clip_shape_kind == 0u)
            {
                _6897 = 1.0;
                break;
            }
            vec2 _4758 = (_1877.uniforms.clip_rect.xy + (_1877.uniforms.clip_rect.zw * 0.5)) * _1877.uniforms.scale_factor;
            vec2 _4765 = (_1877.uniforms.clip_rect.zw * _1877.uniforms.scale_factor) * 0.5;
            float _6895 = 0.0;
            if (_1877.uniforms.clip_shape_kind == 1u)
            {
                vec4 _4774 = _1877.uniforms.clip_radii * _1877.uniforms.scale_factor;
                vec2 _4777 = _4607 - _4758;
                bool _4931 = _4777.y < 0.0;
                float _4945 = (_4777.x < 0.0) ? (_4931 ? _4774.x : _4774.w) : (_4931 ? _4774.y : _4774.z);
                vec2 _4952 = (abs(_4777) - _4765) + vec2(_4945);
                _6895 = (min(max(_4952.x, _4952.y), 0.0) + length(max(_4952, vec2(0.0)))) - _4945;
            }
            else
            {
                float _6896 = 0.0;
                if (_1877.uniforms.clip_shape_kind == 2u)
                {
                    _6896 = length((_4607 - _4758) / max(_4765, vec2(0.001000000047497451305389404296875))) - 1.0;
                }
                else
                {
                    if (_1877.uniforms.clip_shape_kind == 3u)
                    {
                        uint _4798 = min(_1877.uniforms.clip_point_count, 32u);
                        uint _4801 = min(_1877.uniforms.clip_contour_count, 8u);
                        if ((_4798 < 3u) || (_4801 == 0u))
                        {
                            _6897 = 1.0;
                            break;
                        }
                        vec2 _4816 = _4607 - (_1877.uniforms.clip_rect.xy * _1877.uniforms.scale_factor);
                        bool _6878 = false;
                        do
                        {
                            if (_1877.uniforms.clip_fill_rule == 0u)
                            {
                                bool _6877 = false;
                                _6877 = false;
                                uint _5015 = 0u;
                                bool _7003 = false;
                                for (uint _6876 = 0u, _6887 = 0u; _6876 < _4801; _6887 = _5015, _6877 = _7003, _6876++)
                                {
                                    _5015 = min(_1877.uniforms.clip_polygon_end_points[_6876 / 4u][_6876 % 4u], _4798);
                                    if (_5015 <= (_6887 + 1u))
                                    {
                                        _7003 = _6877;
                                        continue;
                                    }
                                    bool _6890 = false;
                                    _6890 = _6877;
                                    bool _7008 = false;
                                    for (uint _6888 = _6887; _6888 < _5015; _6890 = _7008, _6888++)
                                    {
                                        uint _5031 = _6888 + 1u;
                                        uint _5037 = (_5031 < _5015) ? _5031 : _6887;
                                        uint _5130 = _6888 / 2u;
                                        bvec2 _5140 = bvec2((_6888 % 2u) == 0u);
                                        vec2 _5043 = vec2(_5140.x ? _1877.uniforms.clip_polygon_points[_5130].xy.x : _1877.uniforms.clip_polygon_points[_5130].zw.x, _5140.y ? _1877.uniforms.clip_polygon_points[_5130].xy.y : _1877.uniforms.clip_polygon_points[_5130].zw.y) * _1877.uniforms.scale_factor;
                                        uint _5146 = _5037 / 2u;
                                        bvec2 _5156 = bvec2((_5037 % 2u) == 0u);
                                        vec2 _5049 = vec2(_5156.x ? _1877.uniforms.clip_polygon_points[_5146].xy.x : _1877.uniforms.clip_polygon_points[_5146].zw.x, _5156.y ? _1877.uniforms.clip_polygon_points[_5146].xy.y : _1877.uniforms.clip_polygon_points[_5146].zw.y) * _1877.uniforms.scale_factor;
                                        float _5051 = _5049.y;
                                        float _5053 = _5043.y;
                                        float _5054 = _5051 - _5053;
                                        float _5066 = _4816.y;
                                        float _5079 = _5043.x;
                                        if (((_5053 > _5066) != (_5051 > _5066)) && (_4816.x < ((((_5049.x - _5079) * (_5066 - _5053)) / ((abs(_5054) < 9.9999997473787516355514526367188e-05) ? ((_5054 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5054)) + _5079)))
                                        {
                                            _7008 = !_6890;
                                        }
                                        else
                                        {
                                            _7008 = _6890;
                                        }
                                    }
                                    _7003 = _6890;
                                }
                                _6878 = _6877;
                                break;
                            }
                            int _6859 = 0;
                            _6859 = 0;
                            uint _5186 = 0u;
                            int _6991 = 0;
                            for (uint _6858 = 0u, _6860 = 0u; _6858 < _4801; _6860 = _5186, _6859 = _6991, _6858++)
                            {
                                _5186 = min(_1877.uniforms.clip_polygon_end_points[_6858 / 4u][_6858 % 4u], _4798);
                                if (_5186 <= (_6860 + 1u))
                                {
                                    _6991 = _6859;
                                    continue;
                                }
                                int _6863 = 0;
                                _6863 = _6859;
                                int _6998 = 0;
                                for (uint _6861 = _6860; _6861 < _5186; _6863 = _6998, _6861++)
                                {
                                    uint _5202 = _6861 + 1u;
                                    uint _5208 = (_5202 < _5186) ? _5202 : _6860;
                                    uint _5323 = _6861 / 2u;
                                    bvec2 _5333 = bvec2((_6861 % 2u) == 0u);
                                    vec2 _5214 = vec2(_5333.x ? _1877.uniforms.clip_polygon_points[_5323].xy.x : _1877.uniforms.clip_polygon_points[_5323].zw.x, _5333.y ? _1877.uniforms.clip_polygon_points[_5323].xy.y : _1877.uniforms.clip_polygon_points[_5323].zw.y) * _1877.uniforms.scale_factor;
                                    uint _5339 = _5208 / 2u;
                                    bvec2 _5349 = bvec2((_5208 % 2u) == 0u);
                                    vec2 _5220 = vec2(_5349.x ? _1877.uniforms.clip_polygon_points[_5339].xy.x : _1877.uniforms.clip_polygon_points[_5339].zw.x, _5349.y ? _1877.uniforms.clip_polygon_points[_5339].xy.y : _1877.uniforms.clip_polygon_points[_5339].zw.y) * _1877.uniforms.scale_factor;
                                    float _5222 = _5214.y;
                                    float _5224 = _4816.y;
                                    if (_5222 <= _5224)
                                    {
                                        float _5228 = _5220.y;
                                        int _6999 = 0;
                                        if (_5228 > _5224)
                                        {
                                            float _5236 = _5214.x;
                                            int _7000 = 0;
                                            if ((((_5220.x - _5236) * (_5224 - _5222)) - ((_4816.x - _5236) * (_5228 - _5222))) > 0.0)
                                            {
                                                _7000 = _6863 + 1;
                                            }
                                            else
                                            {
                                                _7000 = _6863;
                                            }
                                            _6999 = _7000;
                                        }
                                        else
                                        {
                                            _6999 = _6863;
                                        }
                                        _6998 = _6999;
                                    }
                                    else
                                    {
                                        float _5265 = _5220.y;
                                        int _7001 = 0;
                                        if (_5265 <= _5224)
                                        {
                                            float _5273 = _5214.x;
                                            int _7002 = 0;
                                            if ((((_5220.x - _5273) * (_5224 - _5222)) - ((_4816.x - _5273) * (_5265 - _5222))) < 0.0)
                                            {
                                                _7002 = _6863 - 1;
                                            }
                                            else
                                            {
                                                _7002 = _6863;
                                            }
                                            _7001 = _7002;
                                        }
                                        else
                                        {
                                            _7001 = _6863;
                                        }
                                        _6998 = _7001;
                                    }
                                }
                                _6991 = _6863;
                            }
                            _6878 = _6859 != 0;
                            break;
                        } while(false);
                        float _6880 = 0.0;
                        uint _6881 = 0u;
                        _6881 = 0u;
                        _6880 = uintBitsToFloat(0x7f800000u /* inf */);
                        uint _4833 = 0u;
                        float _7004 = 0.0;
                        for (uint _6879 = 0u; _6879 < _4801; _6881 = _4833, _6880 = _7004, _6879++)
                        {
                            _4833 = min(_1877.uniforms.clip_polygon_end_points[_6879 / 4u][_6879 % 4u], _4798);
                            if (_4833 <= (_6881 + 1u))
                            {
                                _7004 = _6880;
                                continue;
                            }
                            float _6884 = 0.0;
                            _6884 = _6880;
                            for (uint _6882 = _6881; _6882 < _4833; )
                            {
                                uint _4849 = _6882 + 1u;
                                uint _4855 = (_4849 < _4833) ? _4849 : _6881;
                                uint _5363 = _6882 / 2u;
                                bvec2 _5373 = bvec2((_6882 % 2u) == 0u);
                                vec2 _4861 = vec2(_5373.x ? _1877.uniforms.clip_polygon_points[_5363].xy.x : _1877.uniforms.clip_polygon_points[_5363].zw.x, _5373.y ? _1877.uniforms.clip_polygon_points[_5363].xy.y : _1877.uniforms.clip_polygon_points[_5363].zw.y) * _1877.uniforms.scale_factor;
                                uint _5379 = _4855 / 2u;
                                bvec2 _5389 = bvec2((_4855 % 2u) == 0u);
                                vec2 _5398 = (vec2(_5389.x ? _1877.uniforms.clip_polygon_points[_5379].xy.x : _1877.uniforms.clip_polygon_points[_5379].zw.x, _5389.y ? _1877.uniforms.clip_polygon_points[_5379].xy.y : _1877.uniforms.clip_polygon_points[_5379].zw.y) * _1877.uniforms.scale_factor) - _4861;
                                _6884 = min(_6884, length(_4816 - (_4861 + (_5398 * clamp(dot(_4816 - _4861, _5398) / max(dot(_5398, _5398), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                                _6882++;
                                continue;
                            }
                            _7004 = _6884;
                        }
                        float _4892 = max(length(vec2(dFdxFine(_4607.x), dFdyFine(_4607.y))) * 0.5, 0.75);
                        _6897 = smoothstep(_4892, -_4892, _6878 ? (-_6880) : _6880);
                        break;
                    }
                    _6896 = 1.0;
                }
                _6895 = _6896;
            }
            float _4914 = max((abs(dFdxFine(_6895)) + abs(dFdyFine(_6895))) * 0.5, 0.5);
            _6897 = smoothstep(_4914, -_4914, _6895);
            break;
        } while(false);
        float _4623 = _6857 * _6897;
        SPIRV_CROSS_BRANCH
        if ((((true && (instances_1._data[input_instance_id].packed_flags == 0u)) && (instances_1._data[input_instance_id].border_width == 0.0)) && all(equal(instances_1._data[input_instance_id].border_widths, vec4(0.0)))) && (instances_1._data[input_instance_id].shadow_color.w == 0.0))
        {
            float _3613 = instances_1._data[input_instance_id].fill_color.w * _4599;
            vec4 _3628 = vec4(instances_1._data[input_instance_id].fill_color.xyz * _3613, _3613) * _4623;
            if (_3628.w < 0.001000000047497451305389404296875)
            {
                discard;
            }
            _6990 = _3628;
            break;
        }
        vec4 _3639 = instances_1._data[input_instance_id].border_widths * _1877.uniforms.scale_factor;
        float _3641 = _3639.x;
        float _3643 = _3639.y;
        float _3646 = _3639.z;
        float _3649 = _3639.w;
        bool _3667 = _4599 > 0.0;
        float _6940 = 0.0;
        if (true && (((((_3641 + _3643) + _3646) + _3649) > 0.0) && _3481))
        {
            vec4 _3736 = max(_3451 - vec4(max(_3641, _3649), max(_3641, _3643), max(_3646, _3643), max(_3646, _3649)), vec4(0.0));
            vec2 _3740 = input_local_pos - vec2((_3649 - _3643) * 0.5, (_3641 - _3646) * 0.5);
            bool _5428 = _3740.y < 0.0;
            float _5442 = (_3740.x < 0.0) ? (_5428 ? _3736.x : _3736.w) : (_5428 ? _3736.y : _3736.z);
            vec2 _5449 = (abs(_3740) - max(vec2(input_size.x - ((_3643 + _3649) * 0.5), input_size.y - ((_3641 + _3646) * 0.5)), vec2(0.0))) + vec2(_5442);
            _6940 = _4599 - smoothstep(_3545, _4597, (min(max(_5449.x, _5449.y), 0.0) + length(max(_5449, vec2(0.0)))) - _5442);
        }
        else
        {
            float _6941 = 0.0;
            if (true && (_3466 > 0.0))
            {
                _6941 = _4599 - smoothstep(_3545, _4597, _6844 + _3466);
            }
            else
            {
                _6941 = 0.0;
            }
            _6940 = _6941;
        }
        uint _3837 = instances_1._data[input_instance_id].packed_flags & 255u;
        uint _3841 = (instances_1._data[input_instance_id].packed_flags >> 8u) & 255u;
        uint _3845 = (instances_1._data[input_instance_id].packed_flags >> 16u) & 255u;
        bool _3849 = (instances_1._data[input_instance_id].packed_flags & 33554432u) != 0u;
        vec4 _7270 = vec4(0.0);
        _7270 = vec4(0.0);
        vec4 _7295 = vec4(0.0);
        SPIRV_CROSS_LOOP
        for (uint _6918 = 0u; _6918 < 2u; _7270 = _7295, _6918++)
        {
            bool _3857 = _6918 == 0u;
            if (true && (_3857 ? (_3470 > 0.0) : _3849))
            {
                vec2 _6965 = vec2(0.0);
                vec2 _6967 = vec2(0.0);
                vec4 _6970 = vec4(0.0);
                vec4 _6976 = vec4(0.0);
                float _6980 = 0.0;
                if (_3857)
                {
                    float _3883 = ((instances_1._data[input_instance_id].packed_flags & 268435456u) != 0u) ? (instances_1._data[input_instance_id].noise_scale * _1877.uniforms.scale_factor) : 0.0;
                    vec2 _6968 = vec2(0.0);
                    vec4 _6971 = vec4(0.0);
                    if (_3481)
                    {
                        _6971 = max(_3451 + vec4(_3883), vec4(0.0));
                        _6968 = max(input_size + vec2(_3883), vec2(0.0));
                    }
                    else
                    {
                        _6971 = _3451;
                        _6968 = input_size;
                    }
                    _6980 = _3470;
                    _6976 = instances_1._data[input_instance_id].shadow_color;
                    _6970 = _6971;
                    _6967 = _6968;
                    _6965 = _3477;
                }
                else
                {
                    _6980 = shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].blur * _1877.uniforms.scale_factor;
                    _6976 = shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].color;
                    _6970 = _3451;
                    _6967 = input_size;
                    _6965 = vec2(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_x, shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_y) * _1877.uniforms.scale_factor;
                }
                vec2 _3948 = input_local_pos - _6965;
                float _6974 = 0.0;
                do
                {
                    if (_3481)
                    {
                        bool _5568 = _3948.y < 0.0;
                        float _5582 = (_3948.x < 0.0) ? (_5568 ? _6970.x : _6970.w) : (_5568 ? _6970.y : _6970.z);
                        vec2 _5589 = (abs(_3948) - _6967) + vec2(_5582);
                        _6974 = (min(max(_5589.x, _5589.y), 0.0) + length(max(_5589, vec2(0.0)))) - _5582;
                        break;
                    }
                    if (instances_1._data[input_instance_id].shape_type == 1u)
                    {
                        _6974 = length(_3948) - min(_6967.x, _6967.y);
                        break;
                    }
                    if (instances_1._data[input_instance_id].shape_type == 4u)
                    {
                        float _6973 = 0.0;
                        do
                        {
                            vec2 _5618 = max(_6967, vec2(0.001000000047497451305389404296875));
                            float _5623 = length(_3948 / _5618);
                            if (_5623 < 9.9999999747524270787835121154785e-07)
                            {
                                _6973 = -min(_5618.x, _5618.y);
                                break;
                            }
                            _6973 = (_5623 - 1.0) / max(length(_3948 / (_5618 * _5618)) / _5623, 9.9999999747524270787835121154785e-07);
                            break;
                        } while(false);
                        _6974 = _6973;
                        break;
                    }
                    _6974 = 1.0;
                    break;
                } while(false);
                float _3965 = _6976.w * (smoothstep(_6980, -_6980, _6974) * (1.0 - _4599));
                _7295 = _7270 + (vec4(_6976.xyz * _3965, _3965) * (1.0 - _7270.w));
            }
            else
            {
                _7295 = _7270;
            }
        }
        vec4 _7287 = vec4(0.0);
        if (true && _3667)
        {
            vec4 _7266 = vec4(0.0);
            if (_3837 > 0u)
            {
                float _5676 = (instances_1._data[input_instance_id].shape_type == 3u) ? 0.0 : (((instances_1._data[input_instance_id].shadow_blur * 2.0) + abs(instances_1._data[input_instance_id].shadow_offset_x)) + abs(instances_1._data[input_instance_id].shadow_offset_y));
                float _6919 = 0.0;
                if ((instances_1._data[input_instance_id].packed_flags & 268435456u) != 0u)
                {
                    _6919 = _5676 + max(instances_1._data[input_instance_id].noise_scale, 0.0);
                }
                else
                {
                    _6919 = _5676;
                }
                float _6920 = 0.0;
                if (_3849)
                {
                    _6920 = max(_6919, ((shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].blur * 2.0) + abs(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_x)) + abs(shadow_params_1._data[instances_1._data[input_instance_id].shadow2_index].offset_y));
                }
                else
                {
                    _6920 = _6919;
                }
                float _5725 = _6920 + (1.0 / _1877.uniforms.scale_factor);
                vec2 _4018 = ((input_uv * (instances_1._data[input_instance_id].rect.zw + vec2(_5725 * 2.0))) - vec2(_5725)) / max(instances_1._data[input_instance_id].rect.zw, vec2(0.001000000047497451305389404296875));
                float _6921 = 0.0;
                if (_3837 == 4u)
                {
                    vec2 _4028 = vec2(0.5 + instances_1._data[input_instance_id].shadow_offset_x, 0.5 + instances_1._data[input_instance_id].shadow_offset_y);
                    float _6922 = 0.0;
                    if ((instances_1._data[input_instance_id].packed_flags & 536870912u) != 0u)
                    {
                        _6922 = length((_4018 - _4028) / max(vec2(instances_1._data[input_instance_id].noise_scale, instances_1._data[input_instance_id].noise_intensity), vec2(9.9999997473787516355514526367188e-05)));
                    }
                    else
                    {
                        _6922 = length(_4018 - _4028) * 2.0;
                    }
                    _6921 = _6922;
                }
                else
                {
                    float _6923 = 0.0;
                    if (_3837 == 5u)
                    {
                        _6923 = fract(((atan(_4018.y - 0.5, _4018.x - 0.5) - uintBitsToFloat(instances_1._data[input_instance_id]._ext_reserved)) * 0.15915493667125701904296875) + 0.5);
                    }
                    else
                    {
                        vec2 _4075 = clamp(_4018, vec2(0.0), vec2(1.0));
                        float _6924 = 0.0;
                        if (_3837 == 1u)
                        {
                            _6924 = _4075.y;
                        }
                        else
                        {
                            float _6925 = 0.0;
                            if (_3837 == 2u)
                            {
                                _6925 = _4075.x;
                            }
                            else
                            {
                                _6925 = (_4075.x + _4075.y) * 0.5;
                            }
                            _6924 = _6925;
                        }
                        _6923 = _6924;
                    }
                    _6921 = _6923;
                }
                uint _4101 = (instances_1._data[input_instance_id].packed_flags >> 26u) & 3u;
                float _6926 = 0.0;
                if (_4101 == 1u)
                {
                    _6926 = fract(_6921);
                }
                else
                {
                    float _6927 = 0.0;
                    if (_4101 == 2u)
                    {
                        float _4113 = mod(abs(_6921), 2.0);
                        _6927 = (_4113 > 1.0) ? (2.0 - _4113) : _4113;
                    }
                    else
                    {
                        _6927 = clamp(_6921, 0.0, 1.0);
                    }
                    _6926 = _6927;
                }
                vec4 _7263 = vec4(0.0);
                if (instances_1._data[input_instance_id].gradient_stop_count > 0u)
                {
                    vec4 _6932 = vec4(0.0);
                    do
                    {
                        if (instances_1._data[input_instance_id].gradient_stop_count == 0u)
                        {
                            _6932 = vec4(0.0);
                            break;
                        }
                        if (instances_1._data[input_instance_id].gradient_stop_count > 16u)
                        {
                            _6932 = vec4(1.0, 0.0, 1.0, 1.0);
                            break;
                        }
                        if (instances_1._data[input_instance_id].gradient_stop_count == 1u)
                        {
                            _6932 = grad_stops_1._data[instances_1._data[input_instance_id].gradient_stop_offset].color;
                            break;
                        }
                        uint _5765 = (instances_1._data[input_instance_id].gradient_stop_offset + instances_1._data[input_instance_id].gradient_stop_count) - 1u;
                        float _5771 = clamp(_6926, grad_stops_1._data[instances_1._data[input_instance_id].gradient_stop_offset].position, grad_stops_1._data[_5765].position);
                        vec4 _6929 = vec4(0.0);
                        _6929 = grad_stops_1._data[_5765].color;
                        bool _7304 = false;
                        vec4 _7009 = vec4(0.0);
                        uint _6928 = 0u;
                        bool _6930 = false;
                        for (; _6928 < (instances_1._data[input_instance_id].gradient_stop_count - 1u); _6930 = _7304, _6929 = _7009, _6928++)
                        {
                            uint _5787 = instances_1._data[input_instance_id].gradient_stop_offset + _6928;
                            uint _5803 = _5787 + 1u;
                            bool _5827 = ((!_6930) && (_5771 >= grad_stops_1._data[_5787].position)) && (_5771 <= grad_stops_1._data[_5803].position);
                            if (_5827)
                            {
                                float _5833 = grad_stops_1._data[_5803].position - grad_stops_1._data[_5787].position;
                                vec4 _5851 = mix(vec4(grad_stops_1._data[_5787].color.xyz * grad_stops_1._data[_5787].color.w, grad_stops_1._data[_5787].color.w), vec4(grad_stops_1._data[_5803].color.xyz * grad_stops_1._data[_5803].color.w, grad_stops_1._data[_5803].color.w), vec4((_5833 > 9.9999999747524270787835121154785e-07) ? ((_5771 - grad_stops_1._data[_5787].position) / _5833) : 0.0));
                                float _5890 = _5851.w;
                                vec4 _5903 = vec4(_5851.xyz / vec3(_5890), _5890);
                                bvec4 _5904 = bvec4(_5890 > 9.9999999747524270787835121154785e-07);
                                _7009 = vec4(_5904.x ? _5903.x : vec4(0.0).x, _5904.y ? _5903.y : vec4(0.0).y, _5904.z ? _5903.z : vec4(0.0).z, _5904.w ? _5903.w : vec4(0.0).w);
                            }
                            else
                            {
                                _7009 = _6929;
                            }
                            _7304 = _5827 ? true : _6930;
                        }
                        _6932 = _6929;
                        break;
                    } while(false);
                    _7263 = _6932;
                }
                else
                {
                    vec4 _4146 = mix(vec4(instances_1._data[input_instance_id].fill_color.xyz * instances_1._data[input_instance_id].fill_color.w, instances_1._data[input_instance_id].fill_color.w), vec4(instances_1._data[input_instance_id].gradient_to_color.xyz * instances_1._data[input_instance_id].gradient_to_color.w, instances_1._data[input_instance_id].gradient_to_color.w), vec4(_6926));
                    float _5935 = _4146.w;
                    vec4 _5948 = vec4(_4146.xyz / vec3(_5935), _5935);
                    bvec4 _5949 = bvec4(_5935 > 9.9999999747524270787835121154785e-07);
                    _7263 = vec4(_5949.x ? _5948.x : vec4(0.0).x, _5949.y ? _5948.y : vec4(0.0).y, _5949.z ? _5948.z : vec4(0.0).z, _5949.w ? _5948.w : vec4(0.0).w);
                }
                vec3 _4159 = clamp(_7263.xyz + vec3((float(_653[((uint(input_screen_pos.y) & 15u) * 16u) + (uint(input_screen_pos.x) & 15u)]) - 127.5) * 1.5378700481960549950599670410156e-05), vec3(0.0), vec3(1.0));
                vec4 _7200 = _7263;
                _7200.x = _4159.x;
                _7200.y = _4159.y;
                _7200.z = _4159.z;
                _7266 = _7200;
            }
            else
            {
                _7266 = instances_1._data[input_instance_id].fill_color;
            }
            vec4 _7267 = vec4(0.0);
            if ((_3841 > 0u) && (instances_1._data[input_instance_id].noise_scale > 0.0))
            {
                float _6933 = 0.0;
                if (_3841 == 1u)
                {
                    float _5993 = float(_3845);
                    vec2 _5999 = ((input_local_pos / vec2(_1877.uniforms.scale_factor)) / vec2(max(instances_1._data[input_instance_id].noise_scale, 0.001000000047497451305389404296875))) + vec2(_5993 * 17.299999237060546875, _5993 * 31.700000762939453125);
                    vec2 _6001 = floor(_5999);
                    vec2 _6003 = fract(_5999);
                    vec2 _6011 = (_6003 * _6003) * (vec2(3.0) - (_6003 * 2.0));
                    uint _6054 = uint(abs(_6001.y) * 1000.0) * 2654435761u;
                    uint _6066 = (_6054 ^ 61u) ^ (_6054 >> 16u);
                    uint _6070 = _6066 + (_6066 << 3u);
                    uint _6076 = (_6070 ^ (_6070 >> 4u)) * 668265261u;
                    uint _6056 = uint(abs(_6001.x) * 1000.0) ^ (_6076 ^ (_6076 >> 15u));
                    uint _6088 = (_6056 ^ 61u) ^ (_6056 >> 16u);
                    uint _6092 = _6088 + (_6088 << 3u);
                    uint _6098 = (_6092 ^ (_6092 >> 4u)) * 668265261u;
                    vec2 _6015 = _6001 + vec2(1.0, 0.0);
                    uint _6122 = uint(abs(_6015.y) * 1000.0) * 2654435761u;
                    uint _6134 = (_6122 ^ 61u) ^ (_6122 >> 16u);
                    uint _6138 = _6134 + (_6134 << 3u);
                    uint _6144 = (_6138 ^ (_6138 >> 4u)) * 668265261u;
                    uint _6124 = uint(abs(_6015.x) * 1000.0) ^ (_6144 ^ (_6144 >> 15u));
                    uint _6156 = (_6124 ^ 61u) ^ (_6124 >> 16u);
                    uint _6160 = _6156 + (_6156 << 3u);
                    uint _6166 = (_6160 ^ (_6160 >> 4u)) * 668265261u;
                    vec2 _6018 = _6001 + vec2(0.0, 1.0);
                    uint _6190 = uint(abs(_6018.y) * 1000.0) * 2654435761u;
                    uint _6202 = (_6190 ^ 61u) ^ (_6190 >> 16u);
                    uint _6206 = _6202 + (_6202 << 3u);
                    uint _6212 = (_6206 ^ (_6206 >> 4u)) * 668265261u;
                    uint _6192 = uint(abs(_6018.x) * 1000.0) ^ (_6212 ^ (_6212 >> 15u));
                    uint _6224 = (_6192 ^ 61u) ^ (_6192 >> 16u);
                    uint _6228 = _6224 + (_6224 << 3u);
                    uint _6234 = (_6228 ^ (_6228 >> 4u)) * 668265261u;
                    vec2 _6021 = _6001 + vec2(1.0);
                    uint _6258 = uint(abs(_6021.y) * 1000.0) * 2654435761u;
                    uint _6270 = (_6258 ^ 61u) ^ (_6258 >> 16u);
                    uint _6274 = _6270 + (_6270 << 3u);
                    uint _6280 = (_6274 ^ (_6274 >> 4u)) * 668265261u;
                    uint _6260 = uint(abs(_6021.x) * 1000.0) ^ (_6280 ^ (_6280 >> 15u));
                    uint _6292 = (_6260 ^ 61u) ^ (_6260 >> 16u);
                    uint _6296 = _6292 + (_6292 << 3u);
                    uint _6302 = (_6296 ^ (_6296 >> 4u)) * 668265261u;
                    float _6026 = _6011.x;
                    _6933 = mix(mix(float(_6098 ^ (_6098 >> 15u)) * 2.3283064365386962890625e-10, float(_6166 ^ (_6166 >> 15u)) * 2.3283064365386962890625e-10, _6026), mix(float(_6234 ^ (_6234 >> 15u)) * 2.3283064365386962890625e-10, float(_6302 ^ (_6302 >> 15u)) * 2.3283064365386962890625e-10, _6026), _6011.y) - 0.5;
                }
                else
                {
                    float _6934 = 0.0;
                    if (_3841 == 2u)
                    {
                        uint _4200 = _3845 ^ (_1877.uniforms.frame_seed & 255u);
                        vec2 _6323 = floor(input_screen_pos) + vec2(float(_4200 & 255u) * 3.7000000476837158203125, float((_4200 >> 8u) & 255u) * 5.099999904632568359375);
                        uint _6344 = uint(abs(_6323.y) * 1000.0) * 2654435761u;
                        uint _6356 = (_6344 ^ 61u) ^ (_6344 >> 16u);
                        uint _6360 = _6356 + (_6356 << 3u);
                        uint _6366 = (_6360 ^ (_6360 >> 4u)) * 668265261u;
                        uint _6346 = uint(abs(_6323.x) * 1000.0) ^ (_6366 ^ (_6366 >> 15u));
                        uint _6378 = (_6346 ^ 61u) ^ (_6346 >> 16u);
                        uint _6382 = _6378 + (_6378 << 3u);
                        uint _6388 = (_6382 ^ (_6382 >> 4u)) * 668265261u;
                        _6934 = (float(_6388 ^ (_6388 >> 15u)) * 2.3283064365386962890625e-10) - 0.5;
                    }
                    else
                    {
                        _6934 = 0.0;
                    }
                    _6933 = _6934;
                }
                float _4211 = _6933 * instances_1._data[input_instance_id].noise_intensity;
                _7267 = clamp(_7266 + vec4(_4211, _4211, _4211, 0.0), vec4(0.0), vec4(1.0));
            }
            else
            {
                _7267 = _7266;
            }
            float _4225 = _7267.w * _4599;
            _7287 = _7270 + (vec4(_7267.xyz * _4225, _4225) * (1.0 - _7270.w));
        }
        else
        {
            _7287 = _7270;
        }
        vec4 _7289 = vec4(0.0);
        if ((true && ((instances_1._data[input_instance_id].packed_flags & 16777216u) != 0u)) && _3667)
        {
            vec2 _4248 = input_local_pos - _3477;
            float _6936 = 0.0;
            do
            {
                if (_3481)
                {
                    bool _6452 = _4248.y < 0.0;
                    float _6466 = (_4248.x < 0.0) ? (_6452 ? _3451.x : _3451.w) : (_6452 ? _3451.y : _3451.z);
                    vec2 _6473 = (abs(_4248) - input_size) + vec2(_6466);
                    _6936 = (min(max(_6473.x, _6473.y), 0.0) + length(max(_6473, vec2(0.0)))) - _6466;
                    break;
                }
                if (instances_1._data[input_instance_id].shape_type == 1u)
                {
                    _6936 = length(_4248) - min(input_size.x, input_size.y);
                    break;
                }
                if (instances_1._data[input_instance_id].shape_type == 4u)
                {
                    float _6935 = 0.0;
                    do
                    {
                        vec2 _6502 = max(input_size, vec2(0.001000000047497451305389404296875));
                        float _6507 = length(_4248 / _6502);
                        if (_6507 < 9.9999999747524270787835121154785e-07)
                        {
                            _6935 = -min(_6502.x, _6502.y);
                            break;
                        }
                        _6935 = (_6507 - 1.0) / max(length(_4248 / (_6502 * _6502)) / _6507, 9.9999999747524270787835121154785e-07);
                        break;
                    } while(false);
                    _6936 = _6935;
                    break;
                }
                _6936 = -1.0;
                break;
            } while(false);
            float _4269 = instances_1._data[input_instance_id].shadow_color.w * (_4599 * smoothstep(-max(_3470, 1.0), 0.0, _6936));
            _7289 = _7287 + (vec4(instances_1._data[input_instance_id].shadow_color.xyz * _4269, _4269) * (1.0 - _7287.w));
        }
        else
        {
            _7289 = _7287;
        }
        vec4 _7290 = vec4(0.0);
        if (true && (_6940 > 0.0))
        {
            float _4297 = instances_1._data[input_instance_id].border_color.w * _6940;
            _7290 = _7289 + (vec4(instances_1._data[input_instance_id].border_color.xyz * _4297, _4297) * (1.0 - _7289.w));
        }
        else
        {
            _7290 = _7289;
        }
        vec4 _4317 = _7290 * _4623;
        if (_4317.w < 0.001000000047497451305389404296875)
        {
            discard;
        }
        _6990 = _4317;
        break;
    } while(false);
    _entryPointOutput = _6990;
}

