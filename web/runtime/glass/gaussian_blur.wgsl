struct type_5 {
    member: vec2<f32>,
    member_1: vec2<f32>,
    member_2: vec4<f32>,
    member_3: array<vec4<f32>, 97>,
}

@group(0) @binding(0) 
var<uniform> global: type_5;
@group(1) @binding(0) 
var global_1: texture_2d<f32>;
@group(2) @binding(0) 
var global_2: sampler;
var<private> global_3: vec2<f32>;
var<private> global_4: vec4<f32>;

fn function() {
    var phi_299_: vec4<f32>;
    var phi_298_: u32;
    var local: vec4<f32>;

    let _e16 = global_3;
    let _e18 = global.member_2;
    let _e19 = _e18.xy;
    let _e20 = _e18.zw;
    let _e22 = global.member_1;
    let _e24 = global.member;
    let _e29 = global.member_3[96i][1u];
    let _e33 = textureSampleLevel(global_1, global_2, clamp(_e16, _e19, _e20), 0f);
    let _e37 = global.member_3[0u][0u];
    phi_299_ = (_e33 * _e37);
    phi_298_ = 1u;
    loop {
        let _e40 = phi_299_;
        let _e42 = phi_298_;
        local = _e40;
        if (_e42 <= min(bitcast<u32>(_e29), 384u)) {
            continue;
        } else {
            break;
        }
        continuing {
            let _e45 = ((_e22 * _e24) * f32(_e42));
            let _e48 = textureSampleLevel(global_1, global_2, clamp((_e16 + _e45), _e19, _e20), 0f);
            let _e51 = textureSampleLevel(global_1, global_2, clamp((_e16 - _e45), _e19, _e20), 0f);
            let _e59 = global.member_3[(_e42 >> bitcast<u32>(2i))][(_e42 & 3u)];
            phi_299_ = (_e40 + ((_e48 + _e51) * _e59));
            phi_298_ = (_e42 + bitcast<u32>(1i));
        }
    }
    let _e65 = local;
    global_4 = _e65;
    return;
}

@fragment 
fn gaussian_blur(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
