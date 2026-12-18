@group(1) @binding(0) 
var global: texture_2d<f32>;
@group(2) @binding(0) 
var global_1: sampler;
var<private> global_2: vec2<f32>;
var<private> global_3: vec4<f32>;

fn function() {
    let _e5 = global_2;
    let _e6 = textureSampleLevel(global, global_1, _e5, 0f);
    global_3 = _e6;
    return;
}

@fragment 
fn gaussian_decode(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_2 = param;
    function();
    let _e3 = global_3;
    return _e3;
}
