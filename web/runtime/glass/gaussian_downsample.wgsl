struct type_5 {
    member: vec2<f32>,
    member_1: f32,
    member_2: f32,
    member_3: vec4<f32>,
}

@group(1) @binding(0) 
var global: texture_2d<f32>;
@group(2) @binding(0) 
var global_1: sampler;
@group(0) @binding(0) 
var<uniform> global_2: type_5;
var<private> global_3: vec2<f32>;
var<private> global_4: vec4<f32>;

fn function() {
    let _e10 = global_3;
    let _e12 = global_2.member_3;
    let _e13 = _e12.xy;
    let _e14 = _e12.zw;
    let _e16 = global_2.member;
    let _e17 = (_e16 * 0.5f);
    let _e19 = -(_e17.x);
    let _e21 = -(_e17.y);
    let _e25 = textureSampleLevel(global, global_1, clamp((_e10 + vec2<f32>(_e19, _e21)), _e13, _e14), 0f);
    let _e29 = textureSampleLevel(global, global_1, clamp((_e10 + vec2<f32>(_e17.x, _e21)), _e13, _e14), 0f);
    let _e34 = textureSampleLevel(global, global_1, clamp((_e10 + vec2<f32>(_e19, _e17.y)), _e13, _e14), 0f);
    let _e38 = textureSampleLevel(global, global_1, clamp((_e10 + _e17), _e13, _e14), 0f);
    global_4 = ((((_e25 + _e29) + _e34) + _e38) * 0.25f);
    return;
}

@fragment 
fn gaussian_downsample(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
