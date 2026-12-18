#version 430
#ifdef GL_ARB_shader_draw_parameters
#extension GL_ARB_shader_draw_parameters : enable
#endif

struct ShadowParam
{
    vec4 color;
    float blur;
    float offset_x;
    float offset_y;
    float _pad;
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

const vec2 _200[4] = vec2[](vec2(0.0), vec2(1.0, 0.0), vec2(0.0, 1.0), vec2(1.0));
const uint _207[6] = uint[](0u, 1u, 2u, 1u, 3u, 2u);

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

layout(binding = 1, std430) readonly buffer instances
{
    InstanceData _data[];
} instances_1;

layout(binding = 0, std140) uniform Params
{
    Uniforms uniforms;
} _231;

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
    bool _917 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.w == 0.0) && (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.w > 0.0);
    uint _922 = _917 ? uint(gl_VertexID) : (uint(gl_VertexID) % 6u);
    uint _1025 = _917 ? (_922 % 6u) : _922;
    float _1232 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shape_type == 3u) ? 0.0 : (((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_blur * 2.0) + abs(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_x)) + abs(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_y));
    uint _1235 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].packed_flags & 268435456u;
    float _1471 = 0.0;
    if (_1235 != 0u)
    {
        _1471 = _1232 + max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].noise_scale, 0.0);
    }
    else
    {
        _1471 = _1232;
    }
    float _1472 = 0.0;
    if ((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].packed_flags & 33554432u) != 0u)
    {
        _1472 = max(_1471, ((shadow_params_1._data[instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow2_index].blur * 2.0) + abs(shadow_params_1._data[instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow2_index].offset_x)) + abs(shadow_params_1._data[instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow2_index].offset_y));
    }
    else
    {
        _1472 = _1471;
    }
    float _1281 = _1472 + (1.0 / _231.uniforms.scale_factor);
    vec2 _1043 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy - vec2(_1281)) * _231.uniforms.scale_factor;
    vec2 _1052 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw + vec2(_1281 * 2.0)) * _231.uniforms.scale_factor;
    vec2 _1473 = vec2(0.0);
    if (_917)
    {
        vec2 _1078 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw * _231.uniforms.scale_factor) * 0.5;
        vec2 _1085 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy * _231.uniforms.scale_factor) + _1078;
        vec2 _1093 = max((_1078 - vec2(max(max(max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.y), max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.z, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.w)) * _231.uniforms.scale_factor, 0.0))) - vec2(2.0), vec2(0.0));
        vec2 _1096 = _1085 - _1093;
        vec2 _1099 = _1085 + _1093;
        vec2 _1103 = _1043 + _1052;
        vec2 _1511 = vec2(0.0);
        vec2 _1512 = vec2(0.0);
        switch (_922 / 6u)
        {
            case 0u:
            {
                vec2 _1496 = _1103;
                _1496.x = _1096.x;
                _1512 = _1496;
                _1511 = _1043;
                break;
            }
            case 1u:
            {
                vec2 _1499 = _1043;
                _1499.x = _1099.x;
                _1512 = _1103;
                _1511 = _1499;
                break;
            }
            case 2u:
            {
                vec2 _1502 = _1043;
                _1502.x = _1096.x;
                _1512 = vec2(_1099.x, _1096.y);
                _1511 = _1502;
                break;
            }
            default:
            {
                vec2 _1493 = _1103;
                _1493.x = _1099.x;
                _1512 = _1493;
                _1511 = vec2(_1096.x, _1099.y);
                break;
            }
        }
        _1473 = mix(_1511, _1512, _200[_207[_1025]]);
    }
    else
    {
        _1473 = _1043 + (_200[_207[_1025]] * _1052);
    }
    vec2 _1145 = ((_1473 / _231.uniforms.viewport_size) * 2.0) - vec2(1.0);
    vec4 _1153 = vec4(_1145.x, -_1145.y, 0.0, 1.0);
    vec2 _1165 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw * _231.uniforms.scale_factor) * 0.5;
    uint _1474 = 0u;
    vec4 _1476 = vec4(0.0);
    vec4 _1480 = vec4(0.0);
    if (_917)
    {
        _1480 = _1153;
        _1476 = vec4(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_blur, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].noise_scale, 0.0, 0.0);
        _1474 = 2147483648u | _1235;
    }
    else
    {
        bvec4 _1514 = bvec4(uint(gl_VertexID) >= 6u);
        _1480 = vec4(_1514.x ? vec4(0.0, 0.0, 0.0, 1.0).x : _1153.x, _1514.y ? vec4(0.0, 0.0, 0.0, 1.0).y : _1153.y, _1514.z ? vec4(0.0, 0.0, 0.0, 1.0).z : _1153.z, _1514.w ? vec4(0.0, 0.0, 0.0, 1.0).w : _1153.w);
        _1476 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_color;
        _1474 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shape_type;
    }
    bvec4 _1516 = bvec4(_917);
    vec4 _1510 = _1480;
    _1510.y = -_1480.y;
    gl_Position = _1510;
    _entryPointOutput_local_pos = _1473 - ((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy * _231.uniforms.scale_factor) + _1165);
    _entryPointOutput_size = _1165;
    _entryPointOutput_uv = _200[_207[_1025]];
    _entryPointOutput_screen_pos = _1473;
    _entryPointOutput_rect_clip = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip;
    _entryPointOutput_instance_id = uint((gl_InstanceID + zenit_first_instance));
    _entryPointOutput_solid_fill = vec4(_1516.x ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.x : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.x, _1516.y ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.y : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.y, _1516.z ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.z : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.z, _1516.w ? instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_color.w : instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color.w);
    _entryPointOutput_solid_border = _1476;
    _entryPointOutput_solid_radii = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii;
    _entryPointOutput_solid_widths = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths;
    _entryPointOutput_solid_metrics = vec3(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_width, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_y);
    _entryPointOutput_solid_shape = _1474;
    _entryPointOutput_second_shadow_metrics = vec3(0.0);
    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;
}

