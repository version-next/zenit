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
    let _e15 = global_3;
    let _e17 = global_2.member_3;
    let _e18 = _e17.xy;
    let _e19 = _e17.zw;
    let _e21 = global_2.member;
    let _e22 = (_e21 * 0.5f);
    let _e25 = mix((_e18 - _e22), (_e19 + _e22), _e15);
    let _e27 = global_2.member_1;
    let _e29 = (_e21 * (0.65f * _e27));
    let _e35 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>((_e29.x * -2f), 0f)), _e18, _e19), 0f);
    let _e40 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>((_e29.x * 2f), 0f)), _e18, _e19), 0f);
    let _e47 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>(0f, (_e29.y * -2f))), _e18, _e19), 0f);
    let _e53 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>(0f, (_e29.y * 2f))), _e18, _e19), 0f);
    let _e55 = -(_e29.x);
    let _e56 = -(_e29.y);
    let _e60 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>(_e55, _e56)), _e18, _e19), 0f);
    let _e66 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>(_e29.x, _e56)), _e18, _e19), 0f);
    let _e72 = textureSampleLevel(global, global_1, clamp((_e25 + vec2<f32>(_e55, _e29.y)), _e18, _e19), 0f);
    let _e77 = textureSampleLevel(global, global_1, clamp((_e25 + _e29), _e18, _e19), 0f);
    global_4 = ((((((((_e35 + _e40) + _e47) + _e53) + (_e60 * 2f)) + (_e66 * 2f)) + (_e72 * 2f)) + (_e77 * 2f)) * vec4<f32>(0.083333336f, 0.083333336f, 0.083333336f, 0.083333336f));
    return;
}

@fragment 
fn kawase_upsample(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
