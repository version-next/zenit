struct type_6 {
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
var<uniform> global_2: type_6;
var<private> global_3: vec2<f32>;
var<private> global_4: vec4<f32>;

fn function() {
    let _e7 = global_3;
    let _e9 = global_2.member_3;
    let _e13 = textureSampleLevel(global, global_1, clamp(_e7, _e9.xy, _e9.zw), 0f);
    global_4 = _e13;
    return;
}

@fragment 
fn gaussian_encode(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
