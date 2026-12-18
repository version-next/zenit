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

layout(binding = 3, std430) readonly buffer shadow_params
{
    ShadowParam _data[];
} shadow_params_1;

layout(binding = 0, std140) uniform Params
{
    Uniforms uniforms;
} _1877;

layout(location = 0) in vec2 input_local_pos;
layout(location = 1) in vec2 input_size;
layout(location = 2) in vec2 input_uv;
layout(location = 3) in vec2 input_screen_pos;
layout(location = 4) in vec4 input_rect_clip;
layout(location = 6) flat in vec4 input_solid_fill;
layout(location = 7) flat in vec4 input_solid_border;
layout(location = 8) flat in vec4 input_solid_radii;
layout(location = 10) flat in vec3 input_solid_metrics;
layout(location = 11) flat in uint input_solid_shape;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    uint _3169 = input_solid_shape & 268435456u;
    vec4 _3411 = input_solid_radii * _1877.uniforms.scale_factor;
    float _3430 = input_solid_border.x * _1877.uniforms.scale_factor;
    vec2 _3437 = vec2(input_solid_metrics.y, input_solid_metrics.z) * _1877.uniforms.scale_factor;
    bool _4296 = input_local_pos.y < 0.0;
    float _4298 = _3411.x;
    float _4300 = _3411.w;
    float _4306 = _3411.y;
    float _4308 = _3411.z;
    float _4310 = (input_local_pos.x < 0.0) ? (_4296 ? _4298 : _4300) : (_4296 ? _4306 : _4308);
    vec2 _4317 = (abs(input_local_pos) - input_size) + vec2(_4310);
    float _4329 = (min(max(_4317.x, _4317.y), 0.0) + length(max(_4317, vec2(0.0)))) - _4310;
    float _4544 = dFdxFine(_4329);
    float _4546 = dFdyFine(_4329);
    float _3505 = max(length(vec2(_4544, _4546)) * 0.5, 0.5);
    float _4559 = smoothstep(_3505, -_3505, _4329);
    bvec2 _4566 = bvec2(_1877.uniforms.raster_clip_pos != 0u);
    vec2 _4567 = vec2(_4566.x ? gl_FragCoord.xy.x : input_screen_pos.x, _4566.y ? gl_FragCoord.xy.y : input_screen_pos.y);
    float _6846 = 0.0;
    do
    {
        if ((input_rect_clip.z < 0.0) || (input_rect_clip.w < 0.0))
        {
            _6846 = 1.0;
            break;
        }
        vec2 _4645 = abs(_4567 - ((input_rect_clip.xy + (input_rect_clip.zw * 0.5)) * _1877.uniforms.scale_factor)) - ((input_rect_clip.zw * _1877.uniforms.scale_factor) * 0.5);
        float _4658 = min(max(_4645.x, _4645.y), 0.0) + length(max(_4645, vec2(0.0)));
        float _4631 = max((abs(dFdxFine(_4658)) + abs(dFdyFine(_4658))) * 0.5, 0.5);
        _6846 = smoothstep(_4631, -_4631, _4658);
        break;
    } while(false);
    float _6886 = 0.0;
    do
    {
        if (_1877.uniforms.clip_shape_kind == 0u)
        {
            _6886 = 1.0;
            break;
        }
        vec2 _4718 = (_1877.uniforms.clip_rect.xy + (_1877.uniforms.clip_rect.zw * 0.5)) * _1877.uniforms.scale_factor;
        vec2 _4725 = (_1877.uniforms.clip_rect.zw * _1877.uniforms.scale_factor) * 0.5;
        float _6884 = 0.0;
        if (_1877.uniforms.clip_shape_kind == 1u)
        {
            vec4 _4734 = _1877.uniforms.clip_radii * _1877.uniforms.scale_factor;
            vec2 _4737 = _4567 - _4718;
            bool _4891 = _4737.y < 0.0;
            float _4905 = (_4737.x < 0.0) ? (_4891 ? _4734.x : _4734.w) : (_4891 ? _4734.y : _4734.z);
            vec2 _4912 = (abs(_4737) - _4725) + vec2(_4905);
            _6884 = (min(max(_4912.x, _4912.y), 0.0) + length(max(_4912, vec2(0.0)))) - _4905;
        }
        else
        {
            float _6885 = 0.0;
            if (_1877.uniforms.clip_shape_kind == 2u)
            {
                _6885 = length((_4567 - _4718) / max(_4725, vec2(0.001000000047497451305389404296875))) - 1.0;
            }
            else
            {
                if (_1877.uniforms.clip_shape_kind == 3u)
                {
                    uint _4758 = min(_1877.uniforms.clip_point_count, 32u);
                    uint _4761 = min(_1877.uniforms.clip_contour_count, 8u);
                    if ((_4758 < 3u) || (_4761 == 0u))
                    {
                        _6886 = 1.0;
                        break;
                    }
                    vec2 _4776 = _4567 - (_1877.uniforms.clip_rect.xy * _1877.uniforms.scale_factor);
                    bool _6867 = false;
                    do
                    {
                        if (_1877.uniforms.clip_fill_rule == 0u)
                        {
                            bool _6866 = false;
                            _6866 = false;
                            uint _4975 = 0u;
                            bool _6992 = false;
                            for (uint _6865 = 0u, _6876 = 0u; _6865 < _4761; _6876 = _4975, _6866 = _6992, _6865++)
                            {
                                _4975 = min(_1877.uniforms.clip_polygon_end_points[_6865 / 4u][_6865 % 4u], _4758);
                                if (_4975 <= (_6876 + 1u))
                                {
                                    _6992 = _6866;
                                    continue;
                                }
                                bool _6879 = false;
                                _6879 = _6866;
                                bool _6997 = false;
                                for (uint _6877 = _6876; _6877 < _4975; _6879 = _6997, _6877++)
                                {
                                    uint _4991 = _6877 + 1u;
                                    uint _4997 = (_4991 < _4975) ? _4991 : _6876;
                                    uint _5090 = _6877 / 2u;
                                    bvec2 _5100 = bvec2((_6877 % 2u) == 0u);
                                    vec2 _5003 = vec2(_5100.x ? _1877.uniforms.clip_polygon_points[_5090].xy.x : _1877.uniforms.clip_polygon_points[_5090].zw.x, _5100.y ? _1877.uniforms.clip_polygon_points[_5090].xy.y : _1877.uniforms.clip_polygon_points[_5090].zw.y) * _1877.uniforms.scale_factor;
                                    uint _5106 = _4997 / 2u;
                                    bvec2 _5116 = bvec2((_4997 % 2u) == 0u);
                                    vec2 _5009 = vec2(_5116.x ? _1877.uniforms.clip_polygon_points[_5106].xy.x : _1877.uniforms.clip_polygon_points[_5106].zw.x, _5116.y ? _1877.uniforms.clip_polygon_points[_5106].xy.y : _1877.uniforms.clip_polygon_points[_5106].zw.y) * _1877.uniforms.scale_factor;
                                    float _5011 = _5009.y;
                                    float _5013 = _5003.y;
                                    float _5014 = _5011 - _5013;
                                    float _5026 = _4776.y;
                                    float _5039 = _5003.x;
                                    if (((_5013 > _5026) != (_5011 > _5026)) && (_4776.x < ((((_5009.x - _5039) * (_5026 - _5013)) / ((abs(_5014) < 9.9999997473787516355514526367188e-05) ? ((_5014 < 0.0) ? (-9.9999997473787516355514526367188e-05) : 9.9999997473787516355514526367188e-05) : _5014)) + _5039)))
                                    {
                                        _6997 = !_6879;
                                    }
                                    else
                                    {
                                        _6997 = _6879;
                                    }
                                }
                                _6992 = _6879;
                            }
                            _6867 = _6866;
                            break;
                        }
                        int _6848 = 0;
                        _6848 = 0;
                        uint _5146 = 0u;
                        int _6980 = 0;
                        for (uint _6847 = 0u, _6849 = 0u; _6847 < _4761; _6849 = _5146, _6848 = _6980, _6847++)
                        {
                            _5146 = min(_1877.uniforms.clip_polygon_end_points[_6847 / 4u][_6847 % 4u], _4758);
                            if (_5146 <= (_6849 + 1u))
                            {
                                _6980 = _6848;
                                continue;
                            }
                            int _6852 = 0;
                            _6852 = _6848;
                            int _6987 = 0;
                            for (uint _6850 = _6849; _6850 < _5146; _6852 = _6987, _6850++)
                            {
                                uint _5162 = _6850 + 1u;
                                uint _5168 = (_5162 < _5146) ? _5162 : _6849;
                                uint _5283 = _6850 / 2u;
                                bvec2 _5293 = bvec2((_6850 % 2u) == 0u);
                                vec2 _5174 = vec2(_5293.x ? _1877.uniforms.clip_polygon_points[_5283].xy.x : _1877.uniforms.clip_polygon_points[_5283].zw.x, _5293.y ? _1877.uniforms.clip_polygon_points[_5283].xy.y : _1877.uniforms.clip_polygon_points[_5283].zw.y) * _1877.uniforms.scale_factor;
                                uint _5299 = _5168 / 2u;
                                bvec2 _5309 = bvec2((_5168 % 2u) == 0u);
                                vec2 _5180 = vec2(_5309.x ? _1877.uniforms.clip_polygon_points[_5299].xy.x : _1877.uniforms.clip_polygon_points[_5299].zw.x, _5309.y ? _1877.uniforms.clip_polygon_points[_5299].xy.y : _1877.uniforms.clip_polygon_points[_5299].zw.y) * _1877.uniforms.scale_factor;
                                float _5182 = _5174.y;
                                float _5184 = _4776.y;
                                if (_5182 <= _5184)
                                {
                                    float _5188 = _5180.y;
                                    int _6988 = 0;
                                    if (_5188 > _5184)
                                    {
                                        float _5196 = _5174.x;
                                        int _6989 = 0;
                                        if ((((_5180.x - _5196) * (_5184 - _5182)) - ((_4776.x - _5196) * (_5188 - _5182))) > 0.0)
                                        {
                                            _6989 = _6852 + 1;
                                        }
                                        else
                                        {
                                            _6989 = _6852;
                                        }
                                        _6988 = _6989;
                                    }
                                    else
                                    {
                                        _6988 = _6852;
                                    }
                                    _6987 = _6988;
                                }
                                else
                                {
                                    float _5225 = _5180.y;
                                    int _6990 = 0;
                                    if (_5225 <= _5184)
                                    {
                                        float _5233 = _5174.x;
                                        int _6991 = 0;
                                        if ((((_5180.x - _5233) * (_5184 - _5182)) - ((_4776.x - _5233) * (_5225 - _5182))) < 0.0)
                                        {
                                            _6991 = _6852 - 1;
                                        }
                                        else
                                        {
                                            _6991 = _6852;
                                        }
                                        _6990 = _6991;
                                    }
                                    else
                                    {
                                        _6990 = _6852;
                                    }
                                    _6987 = _6990;
                                }
                            }
                            _6980 = _6852;
                        }
                        _6867 = _6848 != 0;
                        break;
                    } while(false);
                    float _6869 = 0.0;
                    uint _6870 = 0u;
                    _6870 = 0u;
                    _6869 = uintBitsToFloat(0x7f800000u /* inf */);
                    uint _4793 = 0u;
                    float _6993 = 0.0;
                    for (uint _6868 = 0u; _6868 < _4761; _6870 = _4793, _6869 = _6993, _6868++)
                    {
                        _4793 = min(_1877.uniforms.clip_polygon_end_points[_6868 / 4u][_6868 % 4u], _4758);
                        if (_4793 <= (_6870 + 1u))
                        {
                            _6993 = _6869;
                            continue;
                        }
                        float _6873 = 0.0;
                        _6873 = _6869;
                        for (uint _6871 = _6870; _6871 < _4793; )
                        {
                            uint _4809 = _6871 + 1u;
                            uint _4815 = (_4809 < _4793) ? _4809 : _6870;
                            uint _5323 = _6871 / 2u;
                            bvec2 _5333 = bvec2((_6871 % 2u) == 0u);
                            vec2 _4821 = vec2(_5333.x ? _1877.uniforms.clip_polygon_points[_5323].xy.x : _1877.uniforms.clip_polygon_points[_5323].zw.x, _5333.y ? _1877.uniforms.clip_polygon_points[_5323].xy.y : _1877.uniforms.clip_polygon_points[_5323].zw.y) * _1877.uniforms.scale_factor;
                            uint _5339 = _4815 / 2u;
                            bvec2 _5349 = bvec2((_4815 % 2u) == 0u);
                            vec2 _5358 = (vec2(_5349.x ? _1877.uniforms.clip_polygon_points[_5339].xy.x : _1877.uniforms.clip_polygon_points[_5339].zw.x, _5349.y ? _1877.uniforms.clip_polygon_points[_5339].xy.y : _1877.uniforms.clip_polygon_points[_5339].zw.y) * _1877.uniforms.scale_factor) - _4821;
                            _6873 = min(_6873, length(_4776 - (_4821 + (_5358 * clamp(dot(_4776 - _4821, _5358) / max(dot(_5358, _5358), 9.9999997473787516355514526367188e-05), 0.0, 1.0)))));
                            _6871++;
                            continue;
                        }
                        _6993 = _6873;
                    }
                    float _4852 = max(length(vec2(dFdxFine(_4567.x), dFdyFine(_4567.y))) * 0.5, 0.75);
                    _6886 = smoothstep(_4852, -_4852, _6867 ? (-_6869) : _6869);
                    break;
                }
                _6885 = 1.0;
            }
            _6884 = _6885;
        }
        float _4874 = max((abs(dFdxFine(_6884)) + abs(dFdyFine(_6884))) * 0.5, 0.5);
        _6886 = smoothstep(_4874, -_4874, _6884);
        break;
    } while(false);
    SPIRV_CROSS_BRANCH
    if ((((true && (_3169 == 0u)) && true) && all(bvec4(true))) && (input_solid_fill.w == 0.0))
    {
        discard;
    }
    bool _3627 = _4559 > 0.0;
    uint _3797 = _3169 & 255u;
    bool _3809 = (_3169 & 33554432u) != 0u;
    vec4 _7227 = vec4(0.0);
    _7227 = vec4(0.0);
    vec4 _7241 = vec4(0.0);
    SPIRV_CROSS_LOOP
    for (uint _6907 = 0u; _6907 < 2u; _7227 = _7241, _6907++)
    {
        bool _3817 = _6907 == 0u;
        if (true && (_3817 ? (_3430 > 0.0) : _3809))
        {
            vec2 _6954 = vec2(0.0);
            vec2 _6956 = vec2(0.0);
            vec4 _6959 = vec4(0.0);
            vec4 _6965 = vec4(0.0);
            float _6969 = 0.0;
            if (_3817)
            {
                float _3843 = ((_3169 & 268435456u) != 0u) ? (input_solid_border.y * _1877.uniforms.scale_factor) : 0.0;
                _6969 = _3430;
                _6965 = input_solid_fill;
                _6959 = max(_3411 + vec4(_3843), vec4(0.0));
                _6956 = max(input_size + vec2(_3843), vec2(0.0));
                _6954 = _3437;
            }
            else
            {
                _6969 = shadow_params_1._data[0u].blur * _1877.uniforms.scale_factor;
                _6965 = shadow_params_1._data[0u].color;
                _6959 = _3411;
                _6956 = input_size;
                _6954 = vec2(shadow_params_1._data[0u].offset_x, shadow_params_1._data[0u].offset_y) * _1877.uniforms.scale_factor;
            }
            vec2 _3908 = input_local_pos - _6954;
            bool _5528 = _3908.y < 0.0;
            float _5542 = (_3908.x < 0.0) ? (_5528 ? _6959.x : _6959.w) : (_5528 ? _6959.y : _6959.z);
            vec2 _5549 = (abs(_3908) - _6956) + vec2(_5542);
            float _3925 = _6965.w * (smoothstep(_6969, -_6969, (min(max(_5549.x, _5549.y), 0.0) + length(max(_5549, vec2(0.0)))) - _5542) * (1.0 - _4559));
            _7241 = _7227 + (vec4(_6965.xyz * _3925, _3925) * (1.0 - _7227.w));
        }
        else
        {
            _7241 = _7227;
        }
    }
    vec4 _7237 = vec4(0.0);
    if (true && _3627)
    {
        vec4 _7223 = vec4(0.0);
        if (_3797 > 0u)
        {
            float _5635 = ((input_solid_border.x * 2.0) + abs(input_solid_metrics.y)) + abs(input_solid_metrics.z);
            float _6908 = 0.0;
            if ((_3169 & 268435456u) != 0u)
            {
                _6908 = _5635 + max(input_solid_border.y, 0.0);
            }
            else
            {
                _6908 = _5635;
            }
            float _6909 = 0.0;
            if (_3809)
            {
                _6909 = max(_6908, ((shadow_params_1._data[0u].blur * 2.0) + abs(shadow_params_1._data[0u].offset_x)) + abs(shadow_params_1._data[0u].offset_y));
            }
            else
            {
                _6909 = _6908;
            }
            float _5685 = _6909 + (1.0 / _1877.uniforms.scale_factor);
            vec2 _3978 = ((input_uv * vec2(_5685 * 2.0)) - vec2(_5685)) * vec2(999.99993896484375);
            float _6910 = 0.0;
            if (_3797 == 4u)
            {
                vec2 _3988 = vec2(0.5 + input_solid_metrics.y, 0.5 + input_solid_metrics.z);
                float _6911 = 0.0;
                if ((_3169 & 536870912u) != 0u)
                {
                    _6911 = length((_3978 - _3988) / max(vec2(input_solid_border.y, 0.0), vec2(9.9999997473787516355514526367188e-05)));
                }
                else
                {
                    _6911 = length(_3978 - _3988) * 2.0;
                }
                _6910 = _6911;
            }
            else
            {
                float _6912 = 0.0;
                if (_3797 == 5u)
                {
                    _6912 = fract((atan(_3978.y - 0.5, _3978.x - 0.5) * 0.15915493667125701904296875) + 0.5);
                }
                else
                {
                    vec2 _4035 = clamp(_3978, vec2(0.0), vec2(1.0));
                    float _6913 = 0.0;
                    if (_3797 == 1u)
                    {
                        _6913 = _4035.y;
                    }
                    else
                    {
                        float _6914 = 0.0;
                        if (_3797 == 2u)
                        {
                            _6914 = _4035.x;
                        }
                        else
                        {
                            _6914 = (_4035.x + _4035.y) * 0.5;
                        }
                        _6913 = _6914;
                    }
                    _6912 = _6913;
                }
                _6910 = _6912;
            }
            uint _4061 = (_3169 >> 26u) & 3u;
            float _6915 = 0.0;
            if (_4061 == 1u)
            {
                _6915 = fract(_6910);
            }
            else
            {
                float _6916 = 0.0;
                if (_4061 == 2u)
                {
                    float _4073 = mod(abs(_6910), 2.0);
                    _6916 = (_4073 > 1.0) ? (2.0 - _4073) : _4073;
                }
                else
                {
                    _6916 = clamp(_6910, 0.0, 1.0);
                }
                _6915 = _6916;
            }
            vec4 _4106 = mix(vec4(0.0), vec4(0.0), vec4(_6915));
            float _5895 = _4106.w;
            vec4 _5908 = vec4(_4106.xyz / vec3(_5895), _5895);
            bvec4 _5909 = bvec4(_5895 > 9.9999999747524270787835121154785e-07);
            vec4 _5910 = vec4(_5909.x ? _5908.x : vec4(0.0).x, _5909.y ? _5908.y : vec4(0.0).y, _5909.z ? _5908.z : vec4(0.0).z, _5909.w ? _5908.w : vec4(0.0).w);
            vec3 _4119 = clamp(_5910.xyz + vec3((float(_653[((uint(input_screen_pos.y) & 15u) * 16u) + (uint(input_screen_pos.x) & 15u)]) - 127.5) * 1.5378700481960549950599670410156e-05), vec3(0.0), vec3(1.0));
            vec4 _7175 = _5910;
            _7175.x = _4119.x;
            _7175.y = _4119.y;
            _7175.z = _4119.z;
            _7223 = _7175;
        }
        else
        {
            _7223 = vec4(0.0);
        }
        vec4 _7224 = vec4(0.0);
        if ((((_3169 >> 8u) & 255u) > 0u) && (input_solid_border.y > 0.0))
        {
            _7224 = clamp(_7223, vec4(0.0), vec4(1.0));
        }
        else
        {
            _7224 = _7223;
        }
        float _4185 = _7224.w * _4559;
        _7237 = _7227 + (vec4(_7224.xyz * _4185, _4185) * (1.0 - _7227.w));
    }
    else
    {
        _7237 = _7227;
    }
    vec4 _7238 = vec4(0.0);
    if ((true && ((_3169 & 16777216u) != 0u)) && _3627)
    {
        vec2 _4208 = input_local_pos - _3437;
        bool _6412 = _4208.y < 0.0;
        float _6426 = (_4208.x < 0.0) ? (_6412 ? _4298 : _4300) : (_6412 ? _4306 : _4308);
        vec2 _6433 = (abs(_4208) - input_size) + vec2(_6426);
        float _4229 = input_solid_fill.w * (_4559 * smoothstep(-max(_3430, 1.0), 0.0, (min(max(_6433.x, _6433.y), 0.0) + length(max(_6433, vec2(0.0)))) - _6426));
        _7238 = _7237 + (vec4(input_solid_fill.xyz * _4229, _4229) * (1.0 - _7237.w));
    }
    else
    {
        _7238 = _7237;
    }
    vec4 _4277 = _7238 * (_6846 * _6886);
    if (_4277.w < 0.001000000047497451305389404296875)
    {
        discard;
    }
    _entryPointOutput = _4277;
}

