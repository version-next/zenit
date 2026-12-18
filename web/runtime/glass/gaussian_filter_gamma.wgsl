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
    var phi_343_: vec4<f32>;
    var phi_342_: u32;
    var local: vec4<f32>;

    let _e18 = global_3;
    let _e20 = global.member_1;
    let _e22 = global.member;
    let _e25 = global.member_2;
    let _e26 = _e25.xy;
    let _e27 = _e25.zw;
    let _e31 = global.member_3[96i][1u];
    let _e32 = bitcast<u32>(_e31);
    let _e34 = textureSampleLevel(global_1, global_2, clamp(_e18, _e26, _e27), 0f);
    let _e38 = global.member_3[0u][0u];
    phi_343_ = (_e34 * _e38);
    phi_342_ = 1u;
    loop {
        let _e41 = phi_343_;
        let _e43 = phi_342_;
        local = _e41;
        if (_e43 <= min(_e32, 384u)) {
            continue;
        } else {
            break;
        }
        continuing {
            let _e52 = global.member_3[(_e43 >> bitcast<u32>(2i))][(_e43 & 3u)];
            let _e54 = (_e43 + 1u);
            let _e61 = global.member_3[(_e54 >> bitcast<u32>(2i))][(_e54 & 3u)];
            let _e62 = select(0f, _e61, (_e43 < _e32));
            let _e63 = (_e52 + _e62);
            let _e68 = ((_e20 * _e22) * (f32(_e43) + (_e62 / max(_e63, 0.00000000000000000001f))));
            let _e71 = textureSampleLevel(global_1, global_2, clamp((_e18 + _e68), _e26, _e27), 0f);
            let _e74 = textureSampleLevel(global_1, global_2, clamp((_e18 - _e68), _e26, _e27), 0f);
            phi_343_ = (_e41 + ((_e71 + _e74) * _e63));
            phi_342_ = (_e43 + 2u);
        }
    }
    let _e80 = local;
    global_4 = _e80;
    return;
}

@fragment 
fn gaussian_filter_gamma(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
