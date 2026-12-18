struct type_5 {
    member: vec2<f32>,
    member_1: vec2<f32>,
    member_2: f32,
    member_3: f32,
    member_4: f32,
    member_5: f32,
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
    var phi_286_: vec4<f32>;
    var phi_285_: i32;
    var phi_289_: vec4<f32>;
    var phi_287_: i32;
    var phi_292_: vec4<f32>;
    var local: vec4<f32>;
    var local_1: vec4<f32>;
    var local_2: vec4<f32>;

    let _e15 = global_3;
    let _e17 = global_2.member;
    let _e19 = global_2.member_1;
    let _e20 = (_e17 / _e19);
    let _e23 = (floor((_e15 * _e19)) * _e20);
    phi_286_ = vec4<f32>(0f, 0f, 0f, 0f);
    phi_285_ = 0i;
    loop {
        let _e28 = phi_286_;
        let _e30 = phi_285_;
        local = _e28;
        if (_e30 < 4i) {
            phi_289_ = _e28;
            phi_287_ = 0i;
            loop {
                let _e33 = phi_289_;
                let _e35 = phi_287_;
                local_1 = _e33;
                if (_e35 < 4i) {
                    let _e39 = vec2<f32>((vec2<i32>(floor(_e23)) + vec2<i32>(_e35, _e30)));
                    let _e44 = max((min((_e39 + vec2<f32>(1f, 1f)), (_e23 + _e20)) - max(_e39, _e23)), vec2<f32>(0f, 0f));
                    let _e47 = (_e44.x * _e44.y);
                    phi_292_ = _e33;
                    if (_e47 > 0f) {
                        let _e51 = textureSampleLevel(global, global_1, ((_e39 + vec2<f32>(0.5f, 0.5f)) / _e17), 0f);
                        phi_292_ = (_e33 + (_e51 * _e47));
                    }
                    let _e55 = phi_292_;
                    local_2 = _e55;
                    continue;
                } else {
                    break;
                }
                continuing {
                    let _e71 = local_2;
                    phi_289_ = _e71;
                    phi_287_ = (_e35 + 1i);
                }
            }
            continue;
        } else {
            break;
        }
        continuing {
            let _e67 = local_1;
            phi_286_ = _e67;
            phi_285_ = (_e30 + 1i);
        }
    }
    let _e63 = local;
    global_4 = (_e63 / vec4((_e20.x * _e20.y)));
    return;
}

@fragment 
fn gaussian_downsample_gamma(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_3 = param;
    function();
    let _e3 = global_4;
    return _e3;
}
