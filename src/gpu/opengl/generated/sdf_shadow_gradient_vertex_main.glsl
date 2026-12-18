#version 430
#ifdef GL_ARB_shader_draw_parameters
#extension GL_ARB_shader_draw_parameters : enable
#endif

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

const vec2 _114[4] = vec2[](vec2(0.0), vec2(1.0, 0.0), vec2(0.0, 1.0), vec2(1.0));
const uint _122[6] = uint[](0u, 1u, 2u, 1u, 3u, 2u);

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

struct ShadowParam
{
    vec4 color;
    float blur;
    float offset_x;
    float offset_y;
    float _pad;
};

layout(binding = 1, std430) readonly buffer instances
{
    InstanceData _data[];
} instances_1;

layout(binding = 0, std140) uniform Params
{
    Uniforms uniforms;
} _146;

layout(binding = 3, std430) readonly buffer shadow_params
{
    ShadowParam _data[];
} shadow_params_1;

uniform int zenit_first_instance;
layout(location = 0) out vec2 _entryPointOutput_local_pos;
layout(location = 1) out vec2 _entryPointOutput_size;
layout(location = 2) out vec2 _entryPointOutput_uv;
layout(location = 3) out vec2 _entryPointOutput_screen_pos;
layout(location = 4) out vec4 _entryPointOutput_rect_clip;
layout(location = 5) flat out uint _entryPointOutput_instance_id;
layout(location = 6) flat out vec4 _entryPointOutput_solid_fill;
layout(location = 7) flat out vec4 _entryPointOutput_solid_border;
layout(location = 8) flat out vec4 _entryPointOutput_solid_radii;
layout(location = 9) flat out vec4 _entryPointOutput_solid_widths;
layout(location = 10) flat out vec3 _entryPointOutput_solid_metrics;
layout(location = 11) flat out uint _entryPointOutput_solid_shape;
layout(location = 12) flat out vec3 _entryPointOutput_second_shadow_metrics;

void main()
{
    bool _932 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.w == 0.0) && (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.w > 0.0);
    uint _937 = _932 ? uint(gl_VertexID) : (uint(gl_VertexID) % 6u);
    uint _1040 = _932 ? (_937 % 6u) : _937;
    float _1062 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shape_type == 3u) ? 0.0 : (((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_blur * 2.0) + abs(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_x)) + abs(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_y));
    uint _1065 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].packed_flags & 268435456u;
    float _1469 = 0.0;
    if (_1065 != 0u)
    {
        _1469 = _1062 + max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].noise_scale, 0.0);
    }
    else
    {
        _1469 = _1062;
    }
    float _1470 = 0.0;
    if ((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].packed_flags & 33554432u) != 0u)
    {
        _1470 = max(_1469, ((shadow_params_1._data[instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow2_index].blur * 2.0) + abs(shadow_params_1._data[instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow2_index].offset_x)) + abs(shadow_params_1._data[instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow2_index].offset_y));
    }
    else
    {
        _1470 = _1469;
    }
    float _1471 = 0.0;
    if (((((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shape_type == 0u) && (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].packed_flags == 0u)) && (_1470 == 0.0)) && all(greaterThan(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw, vec2(0.0)))) && (min(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.z * _146.uniforms.scale_factor, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.w * _146.uniforms.scale_factor) <= 2.0))
    {
        _1471 = 0.5 / _146.uniforms.scale_factor;
    }
    else
    {
        _1471 = _1470;
    }
    vec2 _1146 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy - vec2(_1471)) * _146.uniforms.scale_factor;
    vec2 _1155 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw + vec2(_1471 * 2.0)) * _146.uniforms.scale_factor;
    vec2 _1472 = vec2(0.0);
    if (_932)
    {
        vec2 _1181 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw * _146.uniforms.scale_factor) * 0.5;
        vec2 _1188 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy * _146.uniforms.scale_factor) + _1181;
        vec2 _1196 = max((_1181 - vec2(max(max(max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.y), max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.z, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.w)) * _146.uniforms.scale_factor, 0.0))) - vec2(2.0), vec2(0.0));
        vec2 _1199 = _1188 - _1196;
        vec2 _1202 = _1188 + _1196;
        vec2 _1206 = _1146 + _1155;
        vec2 _1512 = vec2(0.0);
        vec2 _1513 = vec2(0.0);
        switch (_937 / 6u)
        {
            case 0u:
            {
                vec2 _1497 = _1206;
                _1497.x = _1199.x;
                _1513 = _1497;
                _1512 = _1146;
                break;
            }
            case 1u:
            {
                vec2 _1500 = _1146;
                _1500.x = _1202.x;
                _1513 = _1206;
                _1512 = _1500;
                break;
            }
            case 2u:
            {
                vec2 _1503 = _1146;
                _1503.x = _1199.x;
                _1513 = vec2(_1202.x, _1199.y);
                _1512 = _1503;
                break;
            }
            default:
            {
                vec2 _1494 = _1206;
                _1494.x = _1202.x;
                _1513 = _1494;
                _1512 = vec2(_1199.x, _1202.y);
                break;
            }
        }
        _1472 = mix(_1512, _1513, _114[_122[_1040]]);
    }
    else
    {
        _1472 = _1146 + (_114[_122[_1040]] * _1155);
    }
    vec2 _1248 = ((_1472 / _146.uniforms.viewport_size) * 2.0) - vec2(1.0);
    vec4 _1256 = vec4(_1248.x, -_1248.y, 0.0, 1.0);
    vec2 _1268 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw * _146.uniforms.scale_factor) * 0.5;
    uint _1473 = 0u;
    vec4 _1475 = vec4(0.0);
    vec4 _1479 = vec4(0.0);
    if (_932)
    {
        _1479 = _1256;
        _1475 = vec4(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_blur, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].noise_scale, 0.0, 0.0);
        _1473 = 2147483648u | _1065;
    }
    else
    {
        bvec4 _1515 = bvec4(uint(gl_VertexID) >= 6u);
        _1479 = vec4(_1515.x ? vec4(0.0, 0.0, 0.0, 1.0).x : _1256.x, _1515.y ? vec4(0.0, 0.0, 0.0, 1.0).y : _1256.y, _1515.z ? vec4(0.0, 0.0, 0.0, 1.0).z : _1256.z, _1515.w ? vec4(0.0, 0.0, 0.0, 1.0).w : _1256.w);
        _1475 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_color;
        _1473 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shape_type;
    }
    bvec4 _1517 = bvec4(_932);
    vec4 _1511 = _1479;
    _1511.y = -_1479.y;
    gl_Position = _1511;
    _entryPointOutput_local_pos = _1472 - ((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy * _146.uniforms.scale_factor) + _1268);
    _entryPointOutput_size = _1268;
    _entryPointOutput_uv = _114[_122[_1040]];
    _entryPointOutput_screen_pos = _1472;
    _entryPointOutput_rect_clip = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip;
    _entryPointOutput_instance_id = uint((gl_InstanceID + zenit_first_instance));
    _entryPointOutput_solid_fill = vec4(_1517.x ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.x : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.x, _1517.y ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.y : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.y, _1517.z ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.z : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.z, _1517.w ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.w : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.w);
    _entryPointOutput_solid_border = _1475;
    _entryPointOutput_solid_radii = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii;
    _entryPointOutput_solid_widths = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths;
    _entryPointOutput_solid_metrics = vec3(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_width, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_y);
    _entryPointOutput_solid_shape = _1473;
    _entryPointOutput_second_shadow_metrics = vec3(0.0);
    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;
}

