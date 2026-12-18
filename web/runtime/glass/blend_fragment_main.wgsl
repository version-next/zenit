diagnostic(off, derivative_uniformity);
struct type_6 {
    member: vec2<f32>,
    member_1: vec2<f32>,
    member_2: vec2<f32>,
    member_3: vec2<f32>,
    member_4: vec4<f32>,
    member_5: vec4<f32>,
    member_6: vec4<f32>,
    member_7: vec4<f32>,
    member_8: vec4<f32>,
    member_9: vec4<f32>,
    member_10: vec4<f32>,
    member_11: vec4<f32>,
    member_12: vec4<f32>,
}

@group(0) @binding(0) 
var<uniform> global: type_6;
@group(1) @binding(1) 
var global_1: texture_2d<f32>;
@group(1) @binding(0) 
var global_2: texture_2d<f32>;
@group(2) @binding(0) 
var global_3: sampler;
var<private> global_4: vec4<f32>;
var<private> global_5: vec4<f32>;

fn function() {
    var phi_2096_: vec2<f32>;
    var phi_2097_: f32;
    var phi_2100_: f32;
    var phi_2098_: f32;
    var phi_2101_: f32;
    var phi_2106_: vec4<f32>;
    var phi_2107_: vec4<f32>;
    var phi_2108_: vec3<f32>;
    var phi_2109_: vec3<f32>;
    var phi_2110_: vec4<f32>;

    let _e44 = global_4;
    switch bitcast<i32>(0u) {
        default: {
            let _e46 = _e44.xy;
            let _e47 = vec2<i32>(_e46);
            let _e52 = textureLoad(global_1, vec3<i32>(_e47.x, _e47.y, 0i).xy, 0i);
            let _e55 = global.member_4[0u];
            let _e60 = global.member_4[2u];
            let _e66 = global.member_4[1u];
            let _e70 = global.member_4[3u];
            let _e75 = global.member_3;
            let _e76 = (vec2<f32>(((_e55 * _e44.x) + (_e60 * _e44.y)), ((_e66 * _e44.x) + (_e70 * _e44.y))) + _e75);
            let _e84 = global.member_1[0u];
            let _e89 = global.member_1[1u];
            if ((((_e76.x < 0f) || (_e76.y < 0f)) || (_e76.x >= _e84)) || (_e76.y >= _e89)) {
                phi_2110_ = _e52;
                break;
            }
            let _e94 = global.member_11[0u];
            let _e98 = global.member_11[1u];
            phi_2096_ = _e76;
            if ((_e94 != 0f) || (_e98 != 0f)) {
                let _e102 = global.member_1;
                let _e103 = (_e102 * 0.5f);
                let _e106 = global.member_5[3u];
                let _e109 = max((_e103 - vec2(_e106)), vec2<f32>(0.5f, 0.5f));
                let _e110 = (_e76 - _e103);
                let _e112 = global.member_6;
                let _e114 = (_e110.x < 0f);
                let _e116 = (_e110.y < 0f);
                let _e127 = min(select(select(_e112.z, _e112.y, _e116), select(_e112.w, _e112.x, _e116), _e114), min(_e109.x, _e109.y));
                let _e131 = ((abs(_e110) - _e109) + vec2(_e127));
                let _e154 = (select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e131.x > _e131.y))), normalize(_e131), vec2(((_e131.x > 0f) && (_e131.y > 0f)))) * vec2<f32>(select(1f, -1f, _e114), select(1f, -1f, _e116)));
                let _e160 = global.member_11[2u];
                let _e163 = global.member_11[3u];
                phi_2096_ = clamp((_e76 - ((_e154 * mix(_e94, _e98, (_e154.y * _e154.y))) * (1f - smoothstep(_e160, (_e160 + max(_e163, 0.01f)), max(-(((length(max(_e131, vec2<f32>(0f, 0f))) + min(max(_e131.x, _e131.y), 0f)) - _e127)), 0f))))), vec2<f32>(0f, 0f), (_e102 - vec2<f32>(1f, 1f)));
            }
            let _e174 = phi_2096_;
            let _e176 = global.member_12;
            let _e179 = global.member_1;
            let _e182 = global.member_2;
            let _e185 = textureSample(global_2, global_3, (_e176.xy + ((_e174 / _e179) * _e182)));
            let _e188 = global.member_5[3u];
            let _e195 = global.member_6;
            switch bitcast<i32>(0u) {
                default: {
                    let _e197 = ((_e179 - vec2((2f * _e188))) * 0.5f);
                    let _e198 = ((_e76 - vec2(_e188)) - _e197);
                    let _e202 = (_e198.y < 0f);
                    let _e209 = select(select(_e195.z, _e195.y, _e202), select(_e195.w, _e195.x, _e202), (_e198.x < 0f));
                    if (_e209 <= 0.5f) {
                        phi_2097_ = 1f;
                        break;
                    }
                    let _e214 = ((abs(_e198) - _e197) + vec2(_e209));
                    phi_2097_ = clamp((0.5f - ((length(max(_e214, vec2<f32>(0f, 0f))) + min(max(_e214.x, _e214.y), 0f)) - _e209)), 0f, 1f);
                    break;
                }
            }
            let _e226 = phi_2097_;
            let _e229 = global.member_7[2u];
            let _e233 = global.member_7[3u];
            phi_2100_ = 1f;
            if ((_e229 >= 0f) && (_e233 >= 0f)) {
                let _e237 = global.member_7;
                let _e239 = (_e237.zw * 0.5f);
                let _e244 = (abs((_e46 - (_e237.xy + _e239))) - _e239);
                phi_2100_ = clamp((0.5f - (length(max(_e244, vec2<f32>(0f, 0f))) + min(max(_e244.x, _e244.y), 0f))), 0f, 1f);
            }
            let _e255 = phi_2100_;
            let _e258 = global.member_8[0u];
            let _e259 = u32(_e258);
            let _e260 = (_e259 == 1u);
            phi_2101_ = _e255;
            if (_e260 || (_e259 == 2u)) {
                let _e264 = global.member_9;
                let _e266 = (_e264.zw * 0.5f);
                let _e269 = (_e46 - (_e264.xy + _e266));
                if _e260 {
                    let _e271 = global.member_10;
                    let _e275 = (_e269.y < 0f);
                    let _e286 = min(select(select(_e271.z, _e271.y, _e275), select(_e271.w, _e271.x, _e275), (_e269.x < 0f)), min(_e266.x, _e266.y));
                    let _e290 = ((abs(_e269) - _e266) + vec2(_e286));
                    phi_2098_ = ((length(max(_e290, vec2<f32>(0f, 0f))) + min(max(_e290.x, _e290.y), 0f)) - _e286);
                } else {
                    let _e299 = max(_e266, vec2<f32>(0.001f, 0.001f));
                    phi_2098_ = ((length((_e269 / _e299)) - 1f) * min(_e299.x, _e299.y));
                }
                let _e308 = phi_2098_;
                phi_2101_ = (_e255 * clamp((0.5f - _e308), 0f, 1f));
            }
            let _e313 = phi_2101_;
            let _e315 = (_e185 * (_e226 * _e313));
            switch bitcast<i32>(0u) {
                default: {
                    if (_e315.w < 0.0001f) {
                        phi_2106_ = vec4<f32>(0f, 0f, 0f, 0f);
                        break;
                    }
                    let _e321 = (_e315.xyz / vec3(_e315.w));
                    phi_2106_ = vec4<f32>(_e321.x, _e321.y, _e321.z, _e315.w);
                    break;
                }
            }
            let _e327 = phi_2106_;
            switch bitcast<i32>(0u) {
                default: {
                    if (_e52.w < 0.0001f) {
                        phi_2107_ = vec4<f32>(0f, 0f, 0f, 0f);
                        break;
                    }
                    let _e333 = (_e52.xyz / vec3(_e52.w));
                    phi_2107_ = vec4<f32>(_e333.x, _e333.y, _e333.z, _e52.w);
                    break;
                }
            }
            let _e339 = phi_2107_;
            let _e342 = global.member_5[1u];
            switch bitcast<i32>(u32(_e342)) {
                case 1: {
                    phi_2108_ = (_e327.xyz * _e339.xyz);
                    break;
                }
                case 2: {
                    let _e349 = _e327.xyz;
                    let _e350 = _e339.xyz;
                    phi_2108_ = ((_e349 + _e350) - (_e349 * _e350));
                    break;
                }
                case 3: {
                    let _e354 = _e327.xyz;
                    let _e355 = _e339.xyz;
                    let _e357 = ((_e355 * 2f) * _e354);
                    let _e362 = (vec3<f32>(1f, 1f, 1f) - (((vec3<f32>(1f, 1f, 1f) - _e355) * 2f) * (vec3<f32>(1f, 1f, 1f) - _e354)));
                    phi_2108_ = vec3<f32>(select(_e362.x, _e357.x, (_e339.x <= 0.5f)), select(_e362.y, _e357.y, (_e339.y <= 0.5f)), select(_e362.z, _e357.z, (_e339.z <= 0.5f)));
                    break;
                }
                case 4: {
                    phi_2108_ = min(_e327.xyz, _e339.xyz);
                    break;
                }
                case 5: {
                    phi_2108_ = max(_e327.xyz, _e339.xyz);
                    break;
                }
                case 6: {
                    phi_2108_ = vec3<f32>(select(min(1f, (_e339.x / max((1f - _e327.x), 0.0001f))), 1f, (_e327.x >= 1f)), select(min(1f, (_e339.y / max((1f - _e327.y), 0.0001f))), 1f, (_e327.y >= 1f)), select(min(1f, (_e339.z / max((1f - _e327.z), 0.0001f))), 1f, (_e327.z >= 1f)));
                    break;
                }
                case 7: {
                    phi_2108_ = vec3<f32>(select((1f - min(1f, ((1f - _e339.x) / max(_e327.x, 0.0001f)))), 0f, (_e327.x <= 0f)), select((1f - min(1f, ((1f - _e339.y) / max(_e327.y, 0.0001f)))), 0f, (_e327.y <= 0f)), select((1f - min(1f, ((1f - _e339.z) / max(_e327.z, 0.0001f)))), 0f, (_e327.z <= 0f)));
                    break;
                }
                case 8: {
                    let _e438 = _e327.xyz;
                    let _e439 = _e339.xyz;
                    let _e441 = ((_e438 * 2f) * _e439);
                    let _e446 = (vec3<f32>(1f, 1f, 1f) - (((vec3<f32>(1f, 1f, 1f) - _e438) * 2f) * (vec3<f32>(1f, 1f, 1f) - _e439)));
                    phi_2108_ = vec3<f32>(select(_e446.x, _e441.x, (_e327.x <= 0.5f)), select(_e446.y, _e441.y, (_e327.y <= 0.5f)), select(_e446.z, _e441.z, (_e327.z <= 0.5f)));
                    break;
                }
                case 9: {
                    let _e464 = _e339.xyz;
                    let _e493 = (_e327.xyz * 2f);
                    let _e498 = (_e464 - (((vec3<f32>(1f, 1f, 1f) - _e493) * _e464) * (vec3<f32>(1f, 1f, 1f) - _e464)));
                    let _e502 = (_e464 + ((_e493 - vec3<f32>(1f, 1f, 1f)) * (vec3<f32>(select(sqrt(_e339.x), (((((16f * _e339.x) - 12f) * _e339.x) + 4f) * _e339.x), (_e339.x <= 0.25f)), select(sqrt(_e339.y), (((((16f * _e339.y) - 12f) * _e339.y) + 4f) * _e339.y), (_e339.y <= 0.25f)), select(sqrt(_e339.z), (((((16f * _e339.z) - 12f) * _e339.z) + 4f) * _e339.z), (_e339.z <= 0.25f))) - _e464)));
                    phi_2108_ = vec3<f32>(select(_e502.x, _e498.x, (_e327.x <= 0.5f)), select(_e502.y, _e498.y, (_e327.y <= 0.5f)), select(_e502.z, _e498.z, (_e327.z <= 0.5f)));
                    break;
                }
                case 10: {
                    phi_2108_ = abs((_e327.xyz - _e339.xyz));
                    break;
                }
                case 11: {
                    let _e523 = _e327.xyz;
                    let _e524 = _e339.xyz;
                    phi_2108_ = ((_e523 + _e524) - ((_e523 * 2f) * _e524));
                    break;
                }
                default: {
                    phi_2108_ = _e327.xyz;
                    break;
                }
            }
            let _e530 = phi_2108_;
            let _e534 = global.member_5[0u];
            let _e535 = (_e327.w * _e534);
            let _e537 = (1f - _e535);
            let _e539 = (_e535 + (_e339.w * _e537));
            phi_2109_ = vec3<f32>(0f, 0f, 0f);
            if (_e539 >= 0.0001f) {
                phi_2109_ = ((((_e339.xyz * (_e537 * _e339.w)) + (_e530 * (_e535 * _e339.w))) + (_e327.xyz * ((1f - _e339.w) * _e535))) / vec3(_e539));
            }
            let _e555 = phi_2109_;
            let _e556 = (_e555 * _e539);
            phi_2110_ = vec4<f32>(_e556.x, _e556.y, _e556.z, _e539);
            break;
        }
    }
    let _e562 = phi_2110_;
    global_5 = _e562;
    return;
}

@fragment 
fn blend_fragment_main(@builtin(position) param: vec4<f32>) -> @location(0) vec4<f32> {
    global_4 = param;
    function();
    let _e3 = global_5;
    return _e3;
}
