#version 430

struct PlLayer
{
    vec4 view_proj[4];
    vec4 inv_view_proj[4];
    vec2 half_viewport_px;
    float clip_fix_x;
    float px_scale;
};

struct PlDraw
{
    vec4 color;
    vec4 highlight;
    vec2 value_range;
    vec2 z_range;
    float size_px;
    uint shape;
    uint color_mode;
    uint stride;
    float alpha;
    float glow;
    uvec2 pad;
};

struct PlPoint
{
    float x;
    float y;
    float z;
    uint attr;
};

layout(binding = 0, std140) uniform PlLayerBlock
{
    PlLayer L;
} _118;

layout(binding = 1, std140) uniform PlDrawBlock
{
    PlDraw D;
} _318;

layout(binding = 3, std430) readonly buffer pl_points
{
    PlPoint _data[];
} pl_points_1;

layout(location = 0) flat out vec4 _entryPointOutput_color;
layout(location = 1) out vec2 _entryPointOutput_uv;

void main()
{
    uint _570 = (uint(gl_VertexID) / 6u) * _318.D.stride;
    vec4 _646 = (((_118.L.view_proj[0] * pl_points_1._data[_570].x) + (_118.L.view_proj[1] * pl_points_1._data[_570].y)) + (_118.L.view_proj[2] * pl_points_1._data[_570].z)) + (_118.L.view_proj[3] * 1.0);
    vec4 _1021 = _646;
    _1021.x = _646.x * _118.L.clip_fix_x;
    uint _590 = uint(gl_VertexID) % 6u;
    vec3 _1005 = vec3(0.0);
    if (_318.D.color_mode == 1u)
    {
        float _728 = clamp(clamp(((float(pl_points_1._data[_570].attr & 65535u) * 1.525902189314365386962890625e-05) - _318.D.value_range.x) / max(_318.D.value_range.y - _318.D.value_range.x, 9.9999999747524270787835121154785e-07), 0.0, 1.0), 0.0, 1.0);
        float _732 = _728 * _728;
        vec4 _738 = vec4(1.0, _728, _732, _732 * _728);
        vec2 _743 = _738.zw * _732;
        _1005 = clamp(vec3(dot(_738, vec4(0.135721385478973388671875, 4.6153926849365234375, -42.6603240966796875, 132.1310882568359375)) + dot(_743, vec2(-152.9423980712890625, 59.286380767822265625)), dot(_738, vec4(0.091402612626552581787109375, 2.1941883563995361328125, 4.842966556549072265625, -14.1850337982177734375)) + dot(_743, vec2(4.277298450469970703125, 2.82956600189208984375)), dot(_738, vec4(0.106673300266265869140625, 12.64194583892822265625, -60.5820465087890625, 110.36277008056640625)) + dot(_743, vec2(-89.903106689453125, 27.3482494354248046875))), vec3(0.0), vec3(1.0));
    }
    else
    {
        vec3 _1006 = vec3(0.0);
        if (_318.D.color_mode == 2u)
        {
            float _782 = clamp(clamp((pl_points_1._data[_570].z - _318.D.z_range.x) / max(_318.D.z_range.y - _318.D.z_range.x, 9.9999999747524270787835121154785e-07), 0.0, 1.0), 0.0, 1.0);
            float _786 = _782 * _782;
            vec4 _792 = vec4(1.0, _782, _786, _786 * _782);
            vec2 _797 = _792.zw * _786;
            _1006 = clamp(vec3(dot(_792, vec4(0.135721385478973388671875, 4.6153926849365234375, -42.6603240966796875, 132.1310882568359375)) + dot(_797, vec2(-152.9423980712890625, 59.286380767822265625)), dot(_792, vec4(0.091402612626552581787109375, 2.1941883563995361328125, 4.842966556549072265625, -14.1850337982177734375)) + dot(_797, vec2(4.277298450469970703125, 2.82956600189208984375)), dot(_792, vec4(0.106673300266265869140625, 12.64194583892822265625, -60.5820465087890625, 110.36277008056640625)) + dot(_797, vec2(-89.903106689453125, 27.3482494354248046875))), vec3(0.0), vec3(1.0));
        }
        else
        {
            vec3 _1007 = vec3(0.0);
            if (_318.D.color_mode == 3u)
            {
                vec3 _1004 = vec3(0.0);
                do
                {
                    uint _829 = ((pl_points_1._data[_570].attr >> uint(16)) & 255u) & 7u;
                    if (_829 == 0u)
                    {
                        _1004 = vec3(0.4000000059604644775390625, 0.800000011920928955078125, 1.0);
                        break;
                    }
                    if (_829 == 1u)
                    {
                        _1004 = vec3(0.550000011920928955078125, 0.949999988079071044921875, 0.550000011920928955078125);
                        break;
                    }
                    if (_829 == 2u)
                    {
                        _1004 = vec3(1.0, 0.85000002384185791015625, 0.3499999940395355224609375);
                        break;
                    }
                    if (_829 == 3u)
                    {
                        _1004 = vec3(0.949999988079071044921875, 0.550000011920928955078125, 1.0);
                        break;
                    }
                    if (_829 == 4u)
                    {
                        _1004 = vec3(1.0, 0.60000002384185791015625, 0.4000000059604644775390625);
                        break;
                    }
                    if (_829 == 5u)
                    {
                        _1004 = vec3(0.60000002384185791015625, 0.699999988079071044921875, 1.0);
                        break;
                    }
                    if (_829 == 6u)
                    {
                        _1004 = vec3(0.85000002384185791015625);
                        break;
                    }
                    _1004 = vec3(0.5, 1.0, 0.89999997615814208984375);
                    break;
                } while(false);
                _1007 = _1004;
            }
            else
            {
                _1007 = _318.D.color.xyz;
            }
            _1006 = _1007;
        }
        _1005 = _1006;
    }
    float _866 = _318.D.alpha * _318.D.color.w;
    vec3 _1008 = vec3(0.0);
    float _1009 = 0.0;
    if (((pl_points_1._data[_570].attr >> uint(24)) & 1u) != 0u)
    {
        _1009 = max(_866, _318.D.highlight.w);
        _1008 = _318.D.highlight.xyz;
    }
    else
    {
        _1009 = _866;
        _1008 = _1005;
    }
    vec4 _888 = clamp(vec4(_1008 * _1009, _1009), vec4(0.0), vec4(1.0));
    bool _907 = _590 == 5u;
    float _909 = float(((_590 == 1u) || (_590 == 4u)) || _907);
    float _918 = float(((_590 == 2u) || (_590 == 3u)) || _907);
    float _941 = _646.w;
    vec2 _946 = _1021.xy + (((vec2(_909 - 0.5, 0.5 - _918) * max(1.0, _318.D.size_px * _118.L.px_scale)) / _118.L.half_viewport_px) * _941);
    vec4 _1034 = _1021;
    _1034.x = _946.x;
    _1034.y = _946.y;
    bvec4 _1044 = bvec4((_941 <= 0.0) || (_888.w <= 0.0));
    vec4 _1045 = vec4(_1044.x ? vec4(2.0, 2.0, 2.0, 1.0).x : _1034.x, _1044.y ? vec4(2.0, 2.0, 2.0, 1.0).y : _1034.y, _1044.z ? vec4(2.0, 2.0, 2.0, 1.0).z : _1034.z, _1044.w ? vec4(2.0, 2.0, 2.0, 1.0).w : _1034.w);
    _1045.y = -_1045.y;
    gl_Position = _1045;
    _entryPointOutput_color = _888;
    _entryPointOutput_uv = vec2(_909, _918);
    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;
}

