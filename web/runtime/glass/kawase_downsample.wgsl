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
    let _e14 = global_3;
    let _e16 = global_2.member_3;
    let _e17 = _e16.xy;
    let _e18 = _e16.zw;
    let _e20 = global_2.member;
    let _e21 = (_e20 * 0.5f);
    let _e24 = mix((_e17 - _e21), (_e18 + _e21), _e14);
    let _e26 = global_2.member_1;
    let _e28 = (_e20 * (0.75f * _e26));
    let _e30 = textureSampleLevel(global, global_1, clamp(_e24, _e17, _e18), 0f);
    let _e33 = -(_e28.x);
    let _e35 = -(_e28.y);
    let _e39 = textureSampleLevel(global, global_1, clamp((_e24 + vec2<f32>(_e33, _e35)), _e17, _e18), 0f);
    let _e44 = textureSampleLevel(global, global_1, clamp((_e24 + vec2<f32>(_e28.x, _e35)), _e17, _e18), 0f);
    let _e49 = textureSampleLevel(global, global_1, clamp((_e24 + vec2<f32>(_e33, _e28.y)), _e17, _e18), 0f);
    let _e53 = textureSampleLevel(global, global_1, clamp((_e24 + _e28), _e17, _e18), 0f);
    global_4 = ((((((_e30 * 4f) + _e39) + _e44) + _e49) + _e53) * vec4<f32>(0.125f, 0.125f, 0.125f, 0.125f));
    return;
}

@fragment 
fn kawase_downsample(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
