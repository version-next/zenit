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
    uint _1048 = uint(gl_VertexID) % 6u;
    vec2 _1101 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy * _231.uniforms.scale_factor;
    vec2 _1110 = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.xy + instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw) * _231.uniforms.scale_factor;
    vec2 _1146 = vec2(((max(max(max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.y), max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.z, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii.w)), 0.0) + max(max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_width, max(max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths.x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths.y), max(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths.z, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths.w))), 0.0)) * _231.uniforms.scale_factor) + 2.0);
    vec2 _1147 = _1101 + _1146;
    vec2 _1151 = _1110 - _1146;
    vec2 _1834 = vec2(0.0);
    vec2 _1835 = vec2(0.0);
    if ((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip.z >= 0.0) && (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip.w >= 0.0))
    {
        _1835 = max(_1147, (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip.xy * _231.uniforms.scale_factor) + vec2(2.0));
        _1834 = min(_1151, ((instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip.xy + instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip.zw) * _231.uniforms.scale_factor) - vec2(2.0));
    }
    else
    {
        _1835 = _1147;
        _1834 = _1151;
    }
    vec2 _1837 = vec2(0.0);
    vec2 _1839 = vec2(0.0);
    if (any(lessThanEqual(_1834, _1835)))
    {
        vec2 _1191 = (_1101 + _1110) * 0.5;
        _1839 = _1191;
        _1837 = _1191;
    }
    else
    {
        _1839 = _1834;
        _1837 = _1835;
    }
    vec2 _1836 = vec2(0.0);
    vec2 _1838 = vec2(0.0);
    if (instances_1._data[uint((gl_InstanceID + zenit_first_instance))]._ext_reserved == 1u)
    {
        _1838 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].gradient_to_color.zw;
        _1836 = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].gradient_to_color.xy;
    }
    else
    {
        _1838 = _1839;
        _1836 = _1837;
    }
    vec2 _1206 = _1101 - vec2(1.0);
    vec2 _1209 = _1110 + vec2(1.0);
    uint _1211 = uint(gl_VertexID) / 6u;
    vec2 _1840 = vec2(0.0);
    vec2 _1841 = vec2(0.0);
    switch (_1211)
    {
        case 0u:
        {
            vec2 _1830 = _1209;
            _1830.x = _1836.x;
            _1841 = _1830;
            _1840 = _1206;
            break;
        }
        case 1u:
        {
            vec2 _1827 = _1206;
            _1827.x = _1838.x;
            _1841 = _1209;
            _1840 = _1827;
            break;
        }
        case 2u:
        {
            vec2 _1822 = _1206;
            _1822.x = _1836.x;
            _1841 = vec2(_1838.x, _1836.y);
            _1840 = _1822;
            break;
        }
        case 3u:
        {
            vec2 _1819 = _1209;
            _1819.x = _1838.x;
            _1841 = _1819;
            _1840 = vec2(_1836.x, _1838.y);
            break;
        }
        default:
        {
            _1841 = _1838;
            _1840 = _1836;
            break;
        }
    }
    vec2 _1247 = mix(_1840, _1841, _200[_207[_1048]]);
    vec2 _1253 = ((_1247 / _231.uniforms.viewport_size) * vec2(2.0, -2.0)) + vec2(-1.0, 1.0);
    vec4 _1256 = vec4(_1253, 0.0, 1.0);
    _1256.y = -_1253.y;
    gl_Position = _1256;
    _entryPointOutput_local_pos = _1247 - ((_1101 + _1110) * 0.5);
    _entryPointOutput_size = (instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect.zw * _231.uniforms.scale_factor) * 0.5;
    _entryPointOutput_uv = _200[_207[_1048]];
    _entryPointOutput_screen_pos = _1247;
    _entryPointOutput_rect_clip = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].rect_clip;
    _entryPointOutput_instance_id = uint((gl_InstanceID + zenit_first_instance));
    _entryPointOutput_solid_fill = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].fill_color;
    _entryPointOutput_solid_border = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_color;
    _entryPointOutput_solid_radii = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].corner_radii;
    _entryPointOutput_solid_widths = instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_widths;
    _entryPointOutput_solid_metrics = vec3(instances_1._data[uint((gl_InstanceID + zenit_first_instance))].border_width, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_x, instances_1._data[uint((gl_InstanceID + zenit_first_instance))].shadow_offset_y);
    _entryPointOutput_solid_shape = (_1211 == 4u) ? 99u : 0u;
    _entryPointOutput_second_shadow_metrics = vec3(0.0);
    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;
}

