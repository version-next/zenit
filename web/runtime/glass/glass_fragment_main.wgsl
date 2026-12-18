diagnostic(off, derivative_uniformity);
struct type_7 {
    member: array<vec4<f32>>,
}

struct type_21 {
    member: vec2<f32>,
    member_1: f32,
    member_2: f32,
    member_3: vec2<f32>,
    member_4: f32,
    member_5: f32,
    member_6: vec4<f32>,
    member_7: vec4<f32>,
    member_8: vec4<f32>,
    member_9: vec4<f32>,
    member_10: vec4<f32>,
    member_11: vec4<f32>,
    member_12: vec4<f32>,
    member_13: vec4<f32>,
    member_14: vec4<f32>,
    member_15: vec4<f32>,
    member_16: vec4<f32>,
    member_17: vec4<f32>,
    member_18: vec4<f32>,
    member_19: vec4<f32>,
    member_20: vec4<f32>,
    member_21: vec4<f32>,
    member_22: vec4<f32>,
    member_23: vec4<f32>,
    member_24: vec4<f32>,
    member_25: vec4<f32>,
    member_26: vec4<f32>,
    member_27: array<vec4<f32>, 8>,
    member_28: array<vec4<f32>, 8>,
    member_29: array<vec4<f32>, 8>,
    member_30: array<vec4<f32>, 8>,
    member_31: array<vec4<f32>, 8>,
    member_32: array<vec4<f32>, 8>,
    member_33: array<vec4<f32>, 8>,
    member_34: array<vec4<f32>, 8>,
    member_35: vec4<f32>,
    member_36: vec4<f32>,
    member_37: vec4<f32>,
    member_38: vec4<f32>,
    member_39: vec4<f32>,
    member_40: vec4<f32>,
    member_41: array<vec4<f32>, 5>,
    member_42: array<vec4<f32>, 6>,
}

struct type_22 {
    member: type_21,
}

@group(0) @binding(0) 
var<uniform> global: type_22;
@group(1) @binding(0) 
var global_1: texture_2d<f32>;
@group(1) @binding(1) 
var global_2: texture_2d<f32>;
@group(1) @binding(2) 
var global_3: texture_2d<f32>;
@group(1) @binding(3) 
var global_4: texture_2d<f32>;
@group(1) @binding(4) 
var global_5: texture_2d<f32>;
@group(2) @binding(0) 
var global_6: sampler;
@group(0) @binding(1) 
var<storage> global_7: type_7;
var<private> global_8: vec2<f32>;
var<private> global_9: vec4<f32>;

fn function() {
    var local: array<f32, 8>;
    var local_1: array<i32, 8>;
    var local_2: array<f32, 8>;
    var local_3: array<i32, 8>;
    var local_4: array<f32, 8>;
    var local_5: array<i32, 8>;
    var local_6: array<f32, 8>;
    var local_7: array<f32, 8>;
    var local_8: array<f32, 7>;
    var local_9: array<vec2<f32>, 7>;
    var local_10: array<f32, 7>;
    var local_11: array<vec2<f32>, 7>;
    var local_12: array<f32, 7>;
    var local_13: array<f32, 8>;
    var local_14: array<f32, 8>;
    var local_15: array<f32, 8>;
    var local_16: array<f32, 8>;
    var phi_23837_: i32;
    var phi_25102_: i32;
    var local_17: i32;
    var local_18: i32;
    var phi_23838_: vec2<f32>;
    var phi_23839_: i32;
    var phi_23840_: i32;
    var local_19: vec2<f32>;
    var phi_23845_: vec2<f32>;
    var phi_23844_: f32;
    var phi_23843_: i32;
    var phi_23842_: i32;
    var phi_23869_: vec2<f32>;
    var phi_25114_: vec2<f32>;
    var phi_25113_: f32;
    var phi_25112_: i32;
    var local_20: i32;
    var local_21: f32;
    var local_22: vec2<f32>;
    var local_23: vec2<f32>;
    var phi_23847_: vec2<f32>;
    var phi_23846_: f32;
    var phi_23858_: vec2<f32>;
    var phi_23852_: f32;
    var phi_23857_: vec2<f32>;
    var phi_23851_: f32;
    var phi_23854_: vec2<f32>;
    var phi_23848_: f32;
    var phi_23862_: f32;
    var phi_23861_: f32;
    var phi_23860_: f32;
    var phi_23879_: f32;
    var phi_23878_: vec2<f32>;
    var phi_23877_: f32;
    var phi_23875_: i32;
    var local_24: i32;
    var local_25: i32;
    var local_26: vec2<f32>;
    var local_27: i32;
    var local_28: i32;
    var local_29: i32;
    var local_30: i32;
    var phi_23827_: f32;
    var phi_23829_: f32;
    var phi_23831_: f32;
    var phi_23833_: f32;
    var phi_23835_: f32;
    var phi_23826_: vec2<f32>;
    var phi_23825_: vec2<f32>;
    var phi_26065_: vec2<f32>;
    var phi_23888_: f32;
    var phi_26064_: vec2<f32>;
    var phi_23886_: f32;
    var phi_26063_: vec2<f32>;
    var phi_24248_: f32;
    var phi_23881_: f32;
    var phi_26270_: vec4<f32>;
    var phi_26159_: vec4<f32>;
    var phi_26079_: vec2<f32>;
    var phi_26062_: vec2<f32>;
    var phi_26038_: vec4<f32>;
    var phi_24926_: f32;
    var phi_24480_: f32;
    var phi_24295_: f32;
    var phi_24247_: f32;
    var phi_24139_: f32;
    var phi_24109_: f32;
    var phi_24081_: f32;
    var phi_24053_: f32;
    var phi_24025_: f32;
    var phi_23978_: f32;
    var phi_23912_: f32;
    var phi_23901_: i32;
    var phi_23890_: i32;
    var phi_23880_: f32;
    var phi_23923_: i32;
    var phi_25100_: i32;
    var local_31: i32;
    var local_32: i32;
    var phi_23925_: i32;
    var phi_23926_: i32;
    var phi_23930_: f32;
    var phi_23929_: i32;
    var phi_23928_: i32;
    var phi_25120_: f32;
    var phi_25119_: i32;
    var local_33: i32;
    var local_34: f32;
    var phi_23932_: f32;
    var phi_23938_: f32;
    var phi_23937_: f32;
    var phi_23934_: f32;
    var phi_23961_: f32;
    var phi_25008_: f32;
    var phi_25007_: f32;
    var phi_24136_: f32;
    var phi_24161_: vec2<f32>;
    var phi_24387_: f32;
    var phi_24163_: vec2<f32>;
    var phi_24386_: f32;
    var phi_24162_: vec2<f32>;
    var phi_24164_: i32;
    var phi_25095_: i32;
    var local_35: i32;
    var local_36: i32;
    var phi_24166_: i32;
    var phi_24167_: i32;
    var phi_24171_: f32;
    var phi_24170_: i32;
    var phi_24169_: i32;
    var phi_25135_: f32;
    var phi_25134_: i32;
    var local_37: i32;
    var local_38: f32;
    var phi_24173_: f32;
    var phi_24179_: f32;
    var phi_24178_: f32;
    var phi_24175_: f32;
    var phi_24202_: f32;
    var phi_24236_: f32;
    var phi_24283_: f32;
    var phi_24282_: i32;
    var phi_25145_: f32;
    var local_39: f32;
    var phi_24285_: vec2<f32>;
    var phi_24340_: vec2<f32>;
    var phi_24376_: vec3<f32>;
    var phi_24371_: vec3<f32>;
    var phi_24370_: vec3<f32>;
    var phi_24369_: vec3<f32>;
    var phi_24368_: vec3<f32>;
    var phi_24367_: f32;
    var phi_24366_: i32;
    var local_40: bool;
    var phi_25088_: vec2<f32>;
    var local_41: f32;
    var local_42: f32;
    var local_43: f32;
    var local_44: f32;
    var local_45: vec3<f32>;
    var local_46: vec3<f32>;
    var local_47: vec3<f32>;
    var local_48: vec3<f32>;
    var phi_24377_: vec3<f32>;
    var phi_24375_: vec3<f32>;
    var phi_24372_: vec3<f32>;
    var phi_25063_: bool;
    var phi_24432_: i32;
    var phi_25062_: bool;
    var phi_24437_: vec3<f32>;
    var phi_24433_: i32;
    var phi_25082_: vec3<f32>;
    var phi_25081_: vec3<f32>;
    var phi_25080_: f32;
    var phi_25079_: i32;
    var local_49: f32;
    var local_50: f32;
    var local_51: f32;
    var local_52: f32;
    var local_53: vec3<f32>;
    var local_54: vec3<f32>;
    var phi_25075_: vec2<f32>;
    var phi_25076_: vec2<f32>;
    var phi_25157_: vec3<f32>;
    var local_55: vec3<f32>;
    var phi_24438_: vec3<f32>;
    var phi_24439_: vec3<f32>;
    var phi_24440_: vec3<f32>;
    var local_56: bool;
    var phi_24531_: vec3<f32>;
    var phi_24532_: vec3<f32>;
    var phi_24530_: vec3<f32>;
    var phi_24545_: vec3<f32>;
    var phi_24534_: vec3<f32>;
    var phi_24792_: vec3<f32>;
    var phi_24535_: vec3<f32>;
    var phi_24554_: vec3<f32>;
    var phi_24555_: vec3<f32>;
    var phi_24553_: vec3<f32>;
    var phi_24548_: vec3<f32>;
    var phi_24549_: vec3<f32>;
    var phi_24550_: vec3<f32>;
    var phi_24803_: vec3<f32>;
    var phi_24796_: i32;
    var phi_25049_: vec3<f32>;
    var phi_24806_: f32;
    var phi_24799_: vec3<f32>;
    var phi_24798_: vec3<f32>;
    var phi_24797_: i32;
    var phi_25039_: f32;
    var phi_25038_: i32;
    var phi_25286_: f32;
    var local_57: f32;
    var phi_25041_: vec3<f32>;
    var phi_25045_: vec3<f32>;
    var phi_25055_: vec3<f32>;
    var phi_25289_: vec3<f32>;
    var phi_25215_: f32;
    var phi_25206_: vec3<f32>;
    var phi_25205_: vec3<f32>;
    var local_58: vec3<f32>;
    var local_59: vec3<f32>;
    var phi_24804_: vec3<f32>;
    var local_60: f32;
    var local_61: f32;
    var local_62: f32;
    var phi_24892_: vec3<f32>;
    var phi_24899_: f32;
    var phi_24893_: vec3<f32>;
    var phi_24898_: f32;
    var phi_24891_: vec3<f32>;
    var phi_24894_: vec3<f32>;
    var phi_24895_: vec3<f32>;
    var phi_25098_: vec4<f32>;
    var phi_23711_: f32;
    var phi_23712_: vec2<f32>;
    var phi_23713_: f32;
    var phi_23716_: f32;
    var phi_23715_: f32;
    var phi_23719_: f32;
    var phi_23718_: f32;
    var phi_23717_: f32;
    var local_63: bool;
    var local_64: bool;
    var local_65: bool;
    var phi_23724_: f32;
    var phi_23723_: f32;
    var local_66: bool;
    var local_67: f32;
    var local_68: f32;
    var local_69: f32;
    var local_70: f32;
    var local_71: f32;
    var local_72: f32;
    var phi_23727_: f32;
    var phi_23726_: f32;
    var phi_23744_: f32;
    var phi_23743_: f32;
    var phi_23742_: f32;
    var phi_23745_: f32;
    var phi_26030_: vec2<f32>;
    var phi_26031_: vec2<f32>;
    var phi_23764_: f32;
    var phi_23762_: f32;
    var phi_23760_: f32;
    var phi_23763_: f32;
    var phi_23761_: f32;
    var phi_23759_: f32;
    var phi_23770_: f32;
    var phi_23768_: f32;
    var phi_23767_: i32;
    var phi_25104_: f32;
    var local_73: f32;
    var phi_23771_: f32;
    var phi_23769_: f32;
    var phi_23772_: vec2<f32>;
    var local_74: bool;
    var phi_23773_: vec2<f32>;
    var local_75: bool;
    var phi_23774_: vec2<f32>;
    var phi_23776_: vec4<f32>;
    var phi_23775_: i32;
    var phi_23823_: vec4<f32>;
    var phi_23821_: i32;
    var local_76: vec4<f32>;
    var local_77: vec4<f32>;
    var local_78: vec4<f32>;
    var phi_23778_: vec3<f32>;
    var local_79: bool;
    var phi_23779_: vec2<f32>;
    var phi_23781_: vec4<f32>;
    var phi_23780_: i32;
    var phi_23820_: vec4<f32>;
    var phi_23818_: i32;
    var local_80: vec4<f32>;
    var local_81: vec4<f32>;
    var local_82: vec4<f32>;
    var phi_23785_: vec3<f32>;
    var phi_23786_: vec3<f32>;
    var phi_23791_: vec3<f32>;
    var phi_23792_: vec3<f32>;
    var phi_23793_: vec3<f32>;
    var phi_23795_: vec3<f32>;
    var phi_23794_: vec3<f32>;
    var phi_23814_: vec3<f32>;
    var phi_23817_: vec3<f32>;
    var phi_23815_: f32;
    var phi_25099_: vec4<f32>;
    var local_83: i32;
    var local_84: f32;
    var local_85: i32;
    var local_86: vec3<f32>;
    var local_87: vec3<f32>;
    var local_88: vec3<f32>;
    var local_89: vec3<f32>;
    var local_90: f32;
    var local_91: bool;
    var local_92: vec3<f32>;
    var local_93: f32;
    var local_94: i32;
    var local_95: vec4<f32>;
    var local_96: vec4<f32>;

    let _e430 = global_8;
    switch bitcast<i32>(0u) {
        default: {
            let _e435 = global.member.member_9[0u];
            let _e436 = round(_e435);
            let _e441 = global.member.member_17[0u];
            if (false || ((_e436 == 5f) && (_e441 > 0f))) {
                switch bitcast<i32>(0u) {
                    default: {
                        let _e448 = global.member.member_4;
                        let _e449 = max(_e448, 0.1f);
                        let _e452 = global.member.member_3;
                        let _e454 = max((_e452 * _e449), vec2<f32>(2f, 2f));
                        let _e455 = (_e454 * 0.5f);
                        let _e459 = max(min(_e455.x, _e455.y), 1f);
                        let _e462 = global.member.member_1;
                        let _e464 = clamp((_e462 * _e449), 0f, _e459);
                        let _e467 = global.member.member_12;
                        let _e468 = _e467.xy;
                        let _e470 = max(_e467.zw, vec2<f32>(0.0001f, 0.0001f));
                        let _e472 = ((_e430 - _e468) / _e470);
                        let _e474 = ((_e472 - vec2<f32>(0.5f, 0.5f)) * _e454);
                        let _e477 = global.member.member_6;
                        let _e480 = global.member.member_22;
                        let _e483 = global.member.member_25;
                        let _e487 = global.member.member_7[0u];
                        let _e491 = global.member.member_3[0u];
                        let _e495 = global.member.member_3[1u];
                        let _e499 = global.member.member_5;
                        let _e504 = global.member.member_17[1u];
                        let _e509 = global.member.member_17[2u];
                        let _e514 = global.member.member_17[3u];
                        let _e519 = global.member.member_26[0u];
                        let _e521 = i32(round(_e519));
                        let _e525 = global.member.member_39[0u];
                        let _e527 = (true && (_e525 > 0.5f));
                        let _e530 = global.member.member_38;
                        let _e533 = clamp((_e530 * _e449), vec4<f32>(0f, 0f, 0f, 0f), vec4(_e459));
                        let _e534 = (_e521 == 0i);
                        let _e535 = (true && _e534);
                        let _e552 = ((_e535 && (false || (_e525 < 0.5f))) && (((abs((_e533.x - _e533.y)) + abs((_e533.y - _e533.z))) + abs((_e533.z - _e533.w))) > 0.01f));
                        let _e553 = (_e521 > 0i);
                        if _e553 {
                            switch bitcast<i32>(0u) {
                                default: {
                                    let _e555 = min(_e521, 8i);
                                    phi_23837_ = 0i;
                                    loop {
                                        let _e557 = phi_23837_;
                                        if (_e557 < _e555) {
                                            let _e562 = global.member.member_27[_e557];
                                            let _e569 = global.member.member_28[_e557][0u];
                                            let _e575 = clamp((_e569 * _e449), 0f, max(min(_e562.z, _e562.w), 0f));
                                            let _e580 = ((abs((_e474 - _e562.xy)) - _e562.zw) + vec2(_e575));
                                            let _e588 = ((min(max(_e580.x, _e580.y), 0f) + length(max(_e580, vec2<f32>(0f, 0f)))) - _e575);
                                            phi_25102_ = _e557;
                                            loop {
                                                let _e590 = phi_25102_;
                                                let _e592 = (_e590 - 1i);
                                                let _e595 = local_4[max(_e592, 0i)];
                                                local_17 = _e590;
                                                local_18 = _e590;
                                                if ((_e590 > 0i) && (_e595 > _e588)) {
                                                    continue;
                                                } else {
                                                    break;
                                                }
                                                continuing {
                                                    let _e599 = local_4[_e592];
                                                    local_4[_e590] = _e599;
                                                    let _e602 = local_5[_e592];
                                                    local_5[_e590] = _e602;
                                                    phi_25102_ = _e592;
                                                }
                                            }
                                            let _e605 = local_17;
                                            local_4[_e605] = _e588;
                                            let _e608 = local_18;
                                            local_5[_e608] = _e557;
                                            continue;
                                        } else {
                                            break;
                                        }
                                        continuing {
                                            phi_23837_ = (_e557 + 1i);
                                        }
                                    }
                                    let _e612 = local_5[0i];
                                    let _e616 = global.member.member_27[_e612];
                                    let _e621 = global.member.member_28[_e612][0u];
                                    let _e627 = clamp((_e621 * _e449), 0f, max(min(_e616.z, _e616.w), 0f));
                                    let _e628 = _e616.xy;
                                    let _e629 = (_e474 - _e628);
                                    let _e630 = _e616.zw;
                                    local_24 = _e612;
                                    local_25 = _e612;
                                    local_26 = _e630;
                                    local_27 = _e612;
                                    local_28 = _e612;
                                    local_29 = _e612;
                                    local_30 = _e612;
                                    local_83 = _e612;
                                    switch bitcast<i32>(0u) {
                                        default: {
                                            let _e634 = vec2(_e627);
                                            let _e635 = ((abs(_e629) - _e630) + _e634);
                                            let _e636 = max(_e635, vec2<f32>(0f, 0f));
                                            let _e638 = select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e629 >= vec2<f32>(0f, 0f)));
                                            local_19 = _e634;
                                            if (dot(_e636, _e636) > 0.00000001f) {
                                                phi_23838_ = (normalize(_e636) * _e638);
                                                break;
                                            }
                                            phi_23838_ = select(vec2<f32>(0f, _e638.y), vec2<f32>(_e638.x, 0f), vec2((_e635.x > _e635.y)));
                                            break;
                                        }
                                    }
                                    let _e653 = phi_23838_;
                                    let _e655 = local_4[0i];
                                    let _e660 = global.member.member_26[1u];
                                    let _e664 = global.member.member_26[3u];
                                    if ((_e555 < 2i) || (max(_e660, _e664) <= 0f)) {
                                        phi_23879_ = _e655;
                                        phi_23878_ = _e653;
                                        phi_23877_ = 1f;
                                        phi_23875_ = _e612;
                                        break;
                                    }
                                    let _e668 = local_4[0i];
                                    let _e673 = global.member.member_34[_e612][0u];
                                    phi_23839_ = 1i;
                                    loop {
                                        let _e675 = phi_23839_;
                                        phi_23840_ = -1i;
                                        if (_e675 < _e555) {
                                            let _e678 = local_5[_e675];
                                            let _e683 = global.member.member_34[_e678][0u];
                                            if (_e683 >= 0.99f) {
                                                phi_23840_ = _e675;
                                                break;
                                            }
                                            continue;
                                        } else {
                                            break;
                                        }
                                        continuing {
                                            phi_23839_ = (_e675 + 1i);
                                        }
                                    }
                                    let _e687 = phi_23840_;
                                    phi_23854_ = _e653;
                                    phi_23848_ = _e668;
                                    if ((_e673 >= 0.99f) && (_e687 > 0i)) {
                                        let _e692 = local_5[_e687];
                                        let _e696 = global.member.member_27[_e692];
                                        let _e701 = global.member.member_28[_e692][0u];
                                        let _e707 = clamp((_e701 * _e449), 0f, max(min(_e696.z, _e696.w), 0f));
                                        let _e712 = local_19;
                                        let _e727 = global.member.member_26[2u];
                                        let _e730 = max((_e660 + (_e727 * max(((length(max(((abs((_e628 - _e696.xy)) - (_e630 - _e712)) - (_e696.zw - vec2(_e707))), vec2<f32>(0f, 0f))) - _e627) - _e707), 0f))), _e664);
                                        phi_23857_ = _e653;
                                        phi_23851_ = _e668;
                                        if (_e730 > 0.5f) {
                                            phi_23845_ = vec2<f32>(0f, 0f);
                                            phi_23844_ = 0f;
                                            phi_23843_ = 0i;
                                            phi_23842_ = 0i;
                                            loop {
                                                let _e733 = phi_23845_;
                                                let _e735 = phi_23844_;
                                                let _e737 = phi_23843_;
                                                let _e739 = phi_23842_;
                                                local_20 = _e737;
                                                local_21 = _e735;
                                                local_22 = _e733;
                                                local_23 = _e733;
                                                if (_e739 < _e555) {
                                                    let _e742 = local_5[_e739];
                                                    let _e748 = global.member.member_34[_e742][0u];
                                                    if ((_e742 != _e612) && (_e748 < 0.99f)) {
                                                        phi_25114_ = _e733;
                                                        phi_25113_ = _e735;
                                                        phi_25112_ = _e737;
                                                        continue;
                                                    }
                                                    let _e752 = local_4[_e739];
                                                    let _e754 = max((_e730 - _e752), 0f);
                                                    if (_e754 <= 0f) {
                                                        phi_25114_ = _e733;
                                                        phi_25113_ = _e735;
                                                        phi_25112_ = _e737;
                                                        continue;
                                                    }
                                                    let _e759 = global.member.member_27[_e742];
                                                    let _e762 = (_e474 - _e759.xy);
                                                    let _e767 = global.member.member_28[_e742][0u];
                                                    switch bitcast<i32>(0u) {
                                                        default: {
                                                            let _e779 = ((abs(_e762) - _e759.zw) + vec2(clamp((_e767 * _e449), 0f, max(min(_e759.z, _e759.w), 0f))));
                                                            let _e780 = max(_e779, vec2<f32>(0f, 0f));
                                                            let _e782 = select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e762 >= vec2<f32>(0f, 0f)));
                                                            if (dot(_e780, _e780) > 0.00000001f) {
                                                                phi_23869_ = (normalize(_e780) * _e782);
                                                                break;
                                                            }
                                                            phi_23869_ = select(vec2<f32>(0f, _e782.y), vec2<f32>(_e782.x, 0f), vec2((_e779.x > _e779.y)));
                                                            break;
                                                        }
                                                    }
                                                    let _e797 = phi_23869_;
                                                    phi_25114_ = (_e733 + (select(_e797, _e653, vec2((_e742 == _e612))) * _e754));
                                                    phi_25113_ = (_e735 + (_e754 * _e754));
                                                    phi_25112_ = (_e737 + 1i);
                                                    continue;
                                                } else {
                                                    break;
                                                }
                                                continuing {
                                                    let _e806 = phi_25114_;
                                                    let _e808 = phi_25113_;
                                                    let _e810 = phi_25112_;
                                                    phi_23845_ = _e806;
                                                    phi_23844_ = _e808;
                                                    phi_23843_ = _e810;
                                                    phi_23842_ = (_e739 + 1i);
                                                }
                                            }
                                            let _e813 = local_20;
                                            phi_23858_ = _e653;
                                            phi_23852_ = _e668;
                                            if (_e813 >= 2i) {
                                                let _e815 = local_4[0i];
                                                let _e818 = local_21;
                                                let _e820 = (max(_e730, _e815) - sqrt(_e818));
                                                let _e822 = local_22;
                                                let _e826 = local_23;
                                                let _e829 = select(_e653, normalize(_e826), vec2((length(_e822) > 0.0001f)));
                                                let _e830 = local_4[0i];
                                                phi_23847_ = _e829;
                                                phi_23846_ = _e820;
                                                if (_e830 < 0f) {
                                                    let _e833 = smoothstep(0f, (-6f * _e449), _e830);
                                                    let _e836 = mix(_e829, _e653, vec2(_e833));
                                                    phi_23847_ = select(_e653, normalize(_e836), vec2((length(_e836) > 0.0001f)));
                                                    phi_23846_ = mix(_e820, _e830, _e833);
                                                }
                                                let _e843 = phi_23847_;
                                                let _e845 = phi_23846_;
                                                let _e846 = local_4[0i];
                                                let _e848 = local_4[0i];
                                                phi_23858_ = select(_e653, _e843, vec2((_e845 < _e848)));
                                                phi_23852_ = min(_e845, _e846);
                                            }
                                            let _e853 = phi_23858_;
                                            let _e855 = phi_23852_;
                                            phi_23857_ = _e853;
                                            phi_23851_ = _e855;
                                        }
                                        let _e857 = phi_23857_;
                                        let _e859 = phi_23851_;
                                        phi_23854_ = _e857;
                                        phi_23848_ = _e859;
                                    }
                                    let _e861 = phi_23854_;
                                    let _e863 = phi_23848_;
                                    let _e865 = local_5[1i];
                                    let _e866 = local_4[0i];
                                    let _e868 = local_4[1i];
                                    let _e873 = global.member.member_32[_e612][3u];
                                    let _e874 = (_e873 < 0.5f);
                                    let _e879 = global.member.member_32[_e865][3u];
                                    let _e886 = global.member.member_34[_e865][0u];
                                    let _e887 = (_e868 <= 0f);
                                    if (_e887 && (abs((_e673 - _e886)) > 0.02f)) {
                                        phi_23860_ = select(smoothstep((-0.75f * _e449), (0.75f * _e449), _e868), 1f, (_e673 > _e886));
                                    } else {
                                        if _e887 {
                                            phi_23861_ = select(select(smoothstep((-0.75f * _e449), (0.75f * _e449), _e868), 1f, _e874), 1f, (_e874 == (_e879 < 0.5f)));
                                        } else {
                                            if (_e866 <= 0f) {
                                                phi_23862_ = 1f;
                                            } else {
                                                phi_23862_ = smoothstep((_e449 * -4f), (4f * _e449), (_e868 - _e866));
                                            }
                                            let _e908 = phi_23862_;
                                            phi_23861_ = _e908;
                                        }
                                        let _e910 = phi_23861_;
                                        phi_23860_ = _e910;
                                    }
                                    let _e912 = phi_23860_;
                                    phi_23879_ = _e863;
                                    phi_23878_ = _e861;
                                    phi_23877_ = _e912;
                                    phi_23875_ = _e865;
                                    break;
                                }
                            }
                            let _e914 = phi_23879_;
                            let _e916 = phi_23878_;
                            let _e918 = phi_23877_;
                            let _e920 = phi_23875_;
                            let _e924 = global.member.member_28[_e920];
                            let _e928 = local_24;
                            let _e930 = global.member.member_28[_e928];
                            let _e931 = vec4(_e918);
                            let _e932 = mix(_e924, _e930, _e931);
                            let _e936 = global.member.member_32[_e920];
                            let _e940 = local_25;
                            let _e942 = global.member.member_32[_e940];
                            let _e943 = mix(_e936, _e942, _e931);
                            let _e947 = global.member.member_27[_e920];
                            let _e951 = local_26;
                            let _e952 = mix(_e947.zw, _e951, vec2(_e918));
                            let _e956 = max(min(_e952.x, _e952.y), 1f);
                            let _e971 = global.member.member_29[_e920];
                            let _e975 = local_27;
                            let _e977 = global.member.member_29[_e975];
                            let _e982 = global.member.member_30[_e920];
                            let _e986 = local_28;
                            let _e988 = global.member.member_30[_e986];
                            let _e993 = global.member.member_31[_e920];
                            let _e997 = local_29;
                            let _e999 = global.member.member_31[_e997];
                            let _e1008 = global.member.member_34[_e920][0u];
                            let _e1012 = local_30;
                            let _e1015 = global.member.member_34[_e1012][0u];
                            phi_26270_ = mix(_e993, _e999, _e931);
                            phi_26159_ = mix(_e982, _e988, _e931);
                            phi_26079_ = _e952;
                            phi_26062_ = _e916;
                            phi_26038_ = mix(_e971, _e977, _e931);
                            phi_24926_ = _e943.y;
                            phi_24480_ = mix(_e1008, _e1015, _e918);
                            phi_24295_ = clamp(_e943.z, 0f, 1f);
                            phi_24247_ = _e956;
                            phi_24139_ = clamp((_e932.x * _e449), 0f, _e956);
                            phi_24109_ = (_e932.w * _e449);
                            phi_24081_ = (_e932.z * _e449);
                            phi_24053_ = (_e932.y * _e449);
                            phi_24025_ = _e943.x;
                            phi_23978_ = _e943.w;
                            phi_23912_ = _e918;
                            let _e6750 = local_83;
                            phi_23901_ = _e6750;
                            phi_23890_ = _e920;
                            phi_23880_ = _e914;
                        } else {
                            if _e527 {
                                let _e1019 = global.member.member_39;
                                let _e1021 = (_e1019.yzw * _e449);
                                let _e1027 = i32(round(_e1019.x));
                                let _e1036 = select(select(select(vec2<f32>(1f, 0f), vec2<f32>(-1f, 0f), vec2((_e1027 == 3i))), vec2<f32>(0f, -1f), vec2((_e1027 == 2i))), vec2<f32>(0f, 1f), vec2((_e1027 == 1i)));
                                let _e1037 = abs(_e1036);
                                let _e1038 = (_e1021.y * 0.5f);
                                let _e1041 = max((_e455 - (_e1037 * _e1038)), vec2<f32>(1f, 1f));
                                let _e1043 = (-(_e1036) * _e1038);
                                let _e1046 = min(_e1041.x, _e1041.y);
                                let _e1047 = min(_e464, _e1046);
                                let _e1051 = vec2(_e1047);
                                let _e1052 = ((abs((_e474 - _e1043)) - _e1041) + _e1051);
                                let _e1060 = ((min(max(_e1052.x, _e1052.y), 0f) + length(max(_e1052, vec2<f32>(0f, 0f)))) - _e1047);
                                let _e1063 = vec2<f32>(_e1037.y, _e1037.x);
                                let _e1064 = dot(_e1041, _e1037);
                                let _e1067 = min((8f * _e449), _e1064);
                                let _e1068 = (_e1021.y + _e1067);
                                let _e1070 = min(_e1021.z, (0.5f * _e1068));
                                let _e1072 = (_e1068 + (_e1070 * 0.41421357f));
                                let _e1074 = (2f * _e449);
                                let _e1076 = max(((dot(_e1041, _e1063) - _e1072) - _e1074), 0f);
                                let _e1083 = ((_e1043 + (_e1036 * (_e1064 - _e1067))) + (_e1063 * clamp(_e1021.x, -(_e1076), _e1076)));
                                let _e1084 = (_e474 - _e1083);
                                let _e1092 = vec2((_e1072 * 0.70710677f));
                                let _e1095 = vec2(_e1070);
                                let _e1096 = ((abs((vec2<f32>((_e1084.x + _e1084.y), (_e1084.y - _e1084.x)) * 0.70710677f)) - _e1092) + _e1095);
                                let _e1104 = ((min(max(_e1096.x, _e1096.y), 0f) + length(max(_e1096, vec2<f32>(0f, 0f)))) - _e1070);
                                let _e1105 = min(_e1104, _e1060);
                                let _e1107 = vec2(_e1074);
                                let _e1112 = (max(_e1074, _e1105) - length(max((_e1107 - vec2<f32>(_e1104, _e1060)), vec2<f32>(0f, 0f))));
                                phi_23827_ = _e1112;
                                if (_e1105 < 0f) {
                                    phi_23827_ = mix(_e1112, _e1105, smoothstep(0f, (-6f * _e449), _e1105));
                                }
                                let _e1118 = phi_23827_;
                                let _e1119 = (_e474 + vec2<f32>(0.5f, 0f));
                                let _e1123 = ((abs((_e1119 - _e1043)) - _e1041) + _e1051);
                                let _e1131 = ((min(max(_e1123.x, _e1123.y), 0f) + length(max(_e1123, vec2<f32>(0f, 0f)))) - _e1047);
                                let _e1132 = (_e1119 - _e1083);
                                let _e1141 = ((abs((vec2<f32>((_e1132.x + _e1132.y), (_e1132.y - _e1132.x)) * 0.70710677f)) - _e1092) + _e1095);
                                let _e1149 = ((min(max(_e1141.x, _e1141.y), 0f) + length(max(_e1141, vec2<f32>(0f, 0f)))) - _e1070);
                                let _e1150 = min(_e1149, _e1131);
                                let _e1156 = (max(_e1074, _e1150) - length(max((_e1107 - vec2<f32>(_e1149, _e1131)), vec2<f32>(0f, 0f))));
                                phi_23829_ = _e1156;
                                if (_e1150 < 0f) {
                                    phi_23829_ = mix(_e1156, _e1150, smoothstep(0f, (-6f * _e449), _e1150));
                                }
                                let _e1162 = phi_23829_;
                                let _e1163 = (_e474 - vec2<f32>(0.5f, 0f));
                                let _e1167 = ((abs((_e1163 - _e1043)) - _e1041) + _e1051);
                                let _e1175 = ((min(max(_e1167.x, _e1167.y), 0f) + length(max(_e1167, vec2<f32>(0f, 0f)))) - _e1047);
                                let _e1176 = (_e1163 - _e1083);
                                let _e1185 = ((abs((vec2<f32>((_e1176.x + _e1176.y), (_e1176.y - _e1176.x)) * 0.70710677f)) - _e1092) + _e1095);
                                let _e1193 = ((min(max(_e1185.x, _e1185.y), 0f) + length(max(_e1185, vec2<f32>(0f, 0f)))) - _e1070);
                                let _e1194 = min(_e1193, _e1175);
                                let _e1200 = (max(_e1074, _e1194) - length(max((_e1107 - vec2<f32>(_e1193, _e1175)), vec2<f32>(0f, 0f))));
                                phi_23831_ = _e1200;
                                if (_e1194 < 0f) {
                                    phi_23831_ = mix(_e1200, _e1194, smoothstep(0f, (-6f * _e449), _e1194));
                                }
                                let _e1206 = phi_23831_;
                                let _e1208 = (_e474 + vec2<f32>(0f, 0.5f));
                                let _e1212 = ((abs((_e1208 - _e1043)) - _e1041) + _e1051);
                                let _e1220 = ((min(max(_e1212.x, _e1212.y), 0f) + length(max(_e1212, vec2<f32>(0f, 0f)))) - _e1047);
                                let _e1221 = (_e1208 - _e1083);
                                let _e1230 = ((abs((vec2<f32>((_e1221.x + _e1221.y), (_e1221.y - _e1221.x)) * 0.70710677f)) - _e1092) + _e1095);
                                let _e1238 = ((min(max(_e1230.x, _e1230.y), 0f) + length(max(_e1230, vec2<f32>(0f, 0f)))) - _e1070);
                                let _e1239 = min(_e1238, _e1220);
                                let _e1245 = (max(_e1074, _e1239) - length(max((_e1107 - vec2<f32>(_e1238, _e1220)), vec2<f32>(0f, 0f))));
                                phi_23833_ = _e1245;
                                if (_e1239 < 0f) {
                                    phi_23833_ = mix(_e1245, _e1239, smoothstep(0f, (-6f * _e449), _e1239));
                                }
                                let _e1251 = phi_23833_;
                                let _e1252 = (_e474 - vec2<f32>(0f, 0.5f));
                                let _e1256 = ((abs((_e1252 - _e1043)) - _e1041) + _e1051);
                                let _e1264 = ((min(max(_e1256.x, _e1256.y), 0f) + length(max(_e1256, vec2<f32>(0f, 0f)))) - _e1047);
                                let _e1265 = (_e1252 - _e1083);
                                let _e1274 = ((abs((vec2<f32>((_e1265.x + _e1265.y), (_e1265.y - _e1265.x)) * 0.70710677f)) - _e1092) + _e1095);
                                let _e1282 = ((min(max(_e1274.x, _e1274.y), 0f) + length(max(_e1274, vec2<f32>(0f, 0f)))) - _e1070);
                                let _e1283 = min(_e1282, _e1264);
                                let _e1289 = (max(_e1074, _e1283) - length(max((_e1107 - vec2<f32>(_e1282, _e1264)), vec2<f32>(0f, 0f))));
                                phi_23835_ = _e1289;
                                if (_e1283 < 0f) {
                                    phi_23835_ = mix(_e1289, _e1283, smoothstep(0f, (-6f * _e449), _e1283));
                                }
                                let _e1295 = phi_23835_;
                                let _e1297 = vec2<f32>((_e1162 - _e1206), (_e1251 - _e1295));
                                phi_26063_ = select(vec2<f32>(0f, 1f), normalize(_e1297), vec2((length(_e1297) > 0.00001f)));
                                phi_24248_ = max(_e1046, 1f);
                                phi_23881_ = _e1118;
                            } else {
                                if _e552 {
                                    let _e1307 = (_e474.y > 0f);
                                    let _e1310 = select(select(_e533.x, _e533.w, _e1307), select(_e533.y, _e533.z, _e1307), (_e474.x > 0f));
                                    let _e1314 = ((abs(_e474) - _e455) + vec2(_e1310));
                                    let _e1319 = max(_e1314, vec2<f32>(0f, 0f));
                                    switch bitcast<i32>(0u) {
                                        default: {
                                            let _e1325 = select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e474 >= vec2<f32>(0f, 0f)));
                                            if (dot(_e1319, _e1319) > 0.00000001f) {
                                                phi_23826_ = (normalize(_e1319) * _e1325);
                                                break;
                                            }
                                            phi_23826_ = select(vec2<f32>(0f, _e1325.y), vec2<f32>(_e1325.x, 0f), vec2((_e1314.x > _e1314.y)));
                                            break;
                                        }
                                    }
                                    let _e1338 = phi_23826_;
                                    phi_26064_ = _e1338;
                                    phi_23886_ = ((min(max(_e1314.x, _e1314.y), 0f) + length(_e1319)) - _e1310);
                                } else {
                                    let _e1343 = global.member.member_42[0i][0u];
                                    if (_e535 && (_e1343 > 0f)) {
                                        let _e1347 = max(abs(_e464), 0.001f);
                                        let _e1348 = (_e1347 * 1.528665f);
                                        let _e1349 = vec2(_e1348);
                                        let _e1354 = clamp(((_e1349 - _e455) / vec2((0.528665f * _e1347))), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                                        let _e1358 = (abs(_e474) - _e455);
                                        let _e1364 = (_e1358 + vec2(mix(_e1348, _e1347, max(_e1354.x, _e1354.y))));
                                        let _e1367 = max(vec2<f32>(0f, 0f), ((_e1358 + _e1349) / _e1349));
                                        let _e1368 = length(_e1367);
                                        let _e1371 = max(_e1367.x, _e1367.y);
                                        let _e1376 = select(clamp((min(_e1367.x, _e1367.y) / _e1371), 0f, 1f), 0f, (_e1371 == 0f));
                                        let _e1392 = ((_e1368 + 1f) - (1f / (1f - (((_e1376 * _e1376) * clamp(_e1368, 0f, 1f)) * ((((((((-0.926054f * _e1376) + 3.15601f) * _e1376) - 3.64122f) * _e1376) + 1.26803f) * _e1376) + 0.268531f)))));
                                        let _e1398 = ((length(max(vec2<f32>(0f, 0f), ((_e1367 * 1.528665f) - vec2<f32>(0.528665f, 0.528665f)))) * 0.654166f) + 0.345834f);
                                        let _e1400 = select(-1f, 1f, (_e1367.y > _e1367.x));
                                        let _e1414 = (min(max(_e1364.x, _e1364.y), 0f) + (_e1348 * (mix(mix(_e1392, _e1398, _e1354.x), mix(_e1392, _e1398, _e1354.y), clamp(((0.5f - _e1400) + (_e1400 * _e1376)), 0f, 1f)) - 1f)));
                                        let _e1415 = max(_e1364, vec2<f32>(0f, 0f));
                                        let _e1425 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e1364.x > _e1364.y))), normalize(_e1415), vec2(((_e1415.x + _e1415.y) > 0f)));
                                        let _e1428 = select((_e1425 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e474 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e1425 <= vec2<f32>(0f, 0f)));
                                        phi_26065_ = vec3<f32>(_e1414, _e1428.x, _e1428.y).yz;
                                        phi_23888_ = _e1414;
                                    } else {
                                        let _e1436 = ((abs(_e474) - _e455) + vec2(_e464));
                                        let _e1441 = max(_e1436, vec2<f32>(0f, 0f));
                                        switch bitcast<i32>(0u) {
                                            default: {
                                                let _e1447 = select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e474 >= vec2<f32>(0f, 0f)));
                                                if (dot(_e1441, _e1441) > 0.00000001f) {
                                                    phi_23825_ = (normalize(_e1441) * _e1447);
                                                    break;
                                                }
                                                phi_23825_ = select(vec2<f32>(0f, _e1447.y), vec2<f32>(_e1447.x, 0f), vec2((_e1436.x > _e1436.y)));
                                                break;
                                            }
                                        }
                                        let _e1460 = phi_23825_;
                                        phi_26065_ = _e1460;
                                        phi_23888_ = ((min(max(_e1436.x, _e1436.y), 0f) + length(_e1441)) - _e464);
                                    }
                                    let _e1462 = phi_26065_;
                                    let _e1464 = phi_23888_;
                                    phi_26064_ = _e1462;
                                    phi_23886_ = _e1464;
                                }
                                let _e1466 = phi_26064_;
                                let _e1468 = phi_23886_;
                                phi_26063_ = _e1466;
                                phi_24248_ = _e459;
                                phi_23881_ = _e1468;
                            }
                            let _e1470 = phi_26063_;
                            let _e1472 = phi_24248_;
                            let _e1474 = phi_23881_;
                            phi_26270_ = _e483;
                            phi_26159_ = _e480;
                            phi_26079_ = _e455;
                            phi_26062_ = _e1470;
                            phi_26038_ = _e477;
                            phi_24926_ = min(_e491, _e495);
                            phi_24480_ = 1f;
                            phi_24295_ = clamp(_e514, 0f, 1f);
                            phi_24247_ = _e1472;
                            phi_24139_ = _e464;
                            phi_24109_ = (_e509 * _e449);
                            phi_24081_ = (_e504 * _e449);
                            phi_24053_ = (_e441 * _e449);
                            phi_24025_ = _e487;
                            phi_23978_ = _e499;
                            phi_23912_ = 1f;
                            phi_23901_ = 0i;
                            phi_23890_ = 0i;
                            phi_23880_ = _e1474;
                        }
                        let _e1476 = phi_26270_;
                        let _e1478 = phi_26159_;
                        let _e1480 = phi_26079_;
                        let _e1482 = phi_26062_;
                        let _e1484 = phi_26038_;
                        let _e1486 = phi_24926_;
                        let _e1488 = phi_24480_;
                        let _e1490 = phi_24295_;
                        let _e1492 = phi_24247_;
                        let _e1494 = phi_24139_;
                        let _e1496 = phi_24109_;
                        let _e1498 = phi_24081_;
                        let _e1500 = phi_24053_;
                        let _e1502 = phi_24025_;
                        let _e1504 = phi_23978_;
                        let _e1506 = phi_23912_;
                        let _e1508 = phi_23901_;
                        let _e1510 = phi_23890_;
                        let _e1512 = phi_23880_;
                        let _e1513 = dpdxFine(_e1512);
                        let _e1515 = dpdyFine(_e1512);
                        let _e1519 = max(((abs(_e1513) + abs(_e1515)) * 0.5f), 0.5f);
                        let _e1521 = smoothstep(-(_e1519), _e1519, _e1512);
                        let _e1522 = (1f - _e1521);
                        phi_25007_ = 0f;
                        if (_e553 && (_e1522 < 0.999f)) {
                            let _e1528 = global.member.member_33[_e1510];
                            let _e1532 = global.member.member_33[_e1508];
                            let _e1534 = mix(_e1528, _e1532, vec4(_e1506));
                            let _e1537 = max((_e1534.y * _e449), 1f);
                            let _e1540 = _e1534.zw;
                            phi_25008_ = 0f;
                            if ((_e1534.x > 0.001f) && (_e1512 < ((_e1537 + (length(_e1540) * _e449)) + (2f * _e1519)))) {
                                switch bitcast<i32>(0u) {
                                    default: {
                                        let _e1551 = min(_e521, 8i);
                                        phi_23923_ = 0i;
                                        loop {
                                            let _e1553 = phi_23923_;
                                            if (_e1553 < _e1551) {
                                                let _e1558 = global.member.member_27[_e1553];
                                                let _e1565 = global.member.member_28[_e1553][0u];
                                                let _e1571 = clamp((_e1565 * _e449), 0f, max(min(_e1558.z, _e1558.w), 0f));
                                                let _e1576 = ((abs(((_e474 - (_e1540 * _e449)) - _e1558.xy)) - _e1558.zw) + vec2(_e1571));
                                                let _e1584 = ((min(max(_e1576.x, _e1576.y), 0f) + length(max(_e1576, vec2<f32>(0f, 0f)))) - _e1571);
                                                phi_25100_ = _e1553;
                                                loop {
                                                    let _e1586 = phi_25100_;
                                                    let _e1588 = (_e1586 - 1i);
                                                    let _e1591 = local_2[max(_e1588, 0i)];
                                                    local_31 = _e1586;
                                                    local_32 = _e1586;
                                                    if ((_e1586 > 0i) && (_e1591 > _e1584)) {
                                                        continue;
                                                    } else {
                                                        break;
                                                    }
                                                    continuing {
                                                        let _e1595 = local_2[_e1588];
                                                        local_2[_e1586] = _e1595;
                                                        let _e1598 = local_3[_e1588];
                                                        local_3[_e1586] = _e1598;
                                                        phi_25100_ = _e1588;
                                                    }
                                                }
                                                let _e1601 = local_31;
                                                local_2[_e1601] = _e1584;
                                                let _e1604 = local_32;
                                                local_3[_e1604] = _e1553;
                                                continue;
                                            } else {
                                                break;
                                            }
                                            continuing {
                                                phi_23923_ = (_e1553 + 1i);
                                            }
                                        }
                                        let _e1608 = local_3[0i];
                                        let _e1612 = global.member.member_27[_e1608];
                                        let _e1617 = global.member.member_28[_e1608][0u];
                                        let _e1623 = clamp((_e1617 * _e449), 0f, max(min(_e1612.z, _e1612.w), 0f));
                                        let _e1625 = local_2[0i];
                                        let _e1630 = global.member.member_26[1u];
                                        let _e1634 = global.member.member_26[3u];
                                        if ((_e1551 < 2i) || (max(_e1630, _e1634) <= 0f)) {
                                            phi_23961_ = _e1625;
                                            break;
                                        }
                                        let _e1638 = local_2[0i];
                                        let _e1643 = global.member.member_34[_e1608][0u];
                                        phi_23925_ = 1i;
                                        loop {
                                            let _e1645 = phi_23925_;
                                            phi_23926_ = -1i;
                                            if (_e1645 < _e1551) {
                                                let _e1648 = local_3[_e1645];
                                                let _e1653 = global.member.member_34[_e1648][0u];
                                                if (_e1653 >= 0.99f) {
                                                    phi_23926_ = _e1645;
                                                    break;
                                                }
                                                continue;
                                            } else {
                                                break;
                                            }
                                            continuing {
                                                phi_23925_ = (_e1645 + 1i);
                                            }
                                        }
                                        let _e1657 = phi_23926_;
                                        phi_23934_ = _e1638;
                                        if ((_e1643 >= 0.99f) && (_e1657 > 0i)) {
                                            let _e1662 = local_3[_e1657];
                                            let _e1666 = global.member.member_27[_e1662];
                                            let _e1671 = global.member.member_28[_e1662][0u];
                                            let _e1677 = clamp((_e1671 * _e449), 0f, max(min(_e1666.z, _e1666.w), 0f));
                                            let _e1698 = global.member.member_26[2u];
                                            let _e1701 = max((_e1630 + (_e1698 * max(((length(max(((abs((_e1612.xy - _e1666.xy)) - (_e1612.zw - vec2(_e1623))) - (_e1666.zw - vec2(_e1677))), vec2<f32>(0f, 0f))) - _e1623) - _e1677), 0f))), _e1634);
                                            phi_23937_ = _e1638;
                                            if (_e1701 > 0.5f) {
                                                phi_23930_ = 0f;
                                                phi_23929_ = 0i;
                                                phi_23928_ = 0i;
                                                loop {
                                                    let _e1704 = phi_23930_;
                                                    let _e1706 = phi_23929_;
                                                    let _e1708 = phi_23928_;
                                                    local_33 = _e1706;
                                                    local_34 = _e1704;
                                                    if (_e1708 < _e1551) {
                                                        let _e1711 = local_3[_e1708];
                                                        let _e1717 = global.member.member_34[_e1711][0u];
                                                        if ((_e1711 != _e1608) && (_e1717 < 0.99f)) {
                                                            phi_25120_ = _e1704;
                                                            phi_25119_ = _e1706;
                                                            continue;
                                                        }
                                                        let _e1721 = local_2[_e1708];
                                                        let _e1723 = max((_e1701 - _e1721), 0f);
                                                        if (_e1723 <= 0f) {
                                                            phi_25120_ = _e1704;
                                                            phi_25119_ = _e1706;
                                                            continue;
                                                        }
                                                        phi_25120_ = (_e1704 + (_e1723 * _e1723));
                                                        phi_25119_ = (_e1706 + 1i);
                                                        continue;
                                                    } else {
                                                        break;
                                                    }
                                                    continuing {
                                                        let _e1729 = phi_25120_;
                                                        let _e1731 = phi_25119_;
                                                        phi_23930_ = _e1729;
                                                        phi_23929_ = _e1731;
                                                        phi_23928_ = (_e1708 + 1i);
                                                    }
                                                }
                                                let _e1734 = local_33;
                                                phi_23938_ = _e1638;
                                                if (_e1734 >= 2i) {
                                                    let _e1736 = local_2[0i];
                                                    let _e1739 = local_34;
                                                    let _e1741 = (max(_e1701, _e1736) - sqrt(_e1739));
                                                    let _e1742 = local_2[0i];
                                                    phi_23932_ = _e1741;
                                                    if (_e1742 < 0f) {
                                                        phi_23932_ = mix(_e1741, _e1742, smoothstep(0f, (-6f * _e449), _e1742));
                                                    }
                                                    let _e1748 = phi_23932_;
                                                    let _e1749 = local_2[0i];
                                                    phi_23938_ = min(_e1748, _e1749);
                                                }
                                                let _e1752 = phi_23938_;
                                                phi_23937_ = _e1752;
                                            }
                                            let _e1754 = phi_23937_;
                                            phi_23934_ = _e1754;
                                        }
                                        let _e1756 = phi_23934_;
                                        phi_23961_ = _e1756;
                                        break;
                                    }
                                }
                                let _e1758 = phi_23961_;
                                phi_25008_ = ((_e1534.x * smoothstep(_e1537, -(_e1537), _e1758)) * _e1521);
                            }
                            let _e1764 = phi_25008_;
                            phi_25007_ = _e1764;
                        }
                        let _e1766 = phi_25007_;
                        let _e1770 = global.member.member_37[0u];
                        let _e1772 = (true && (_e1770 > 1.5f));
                        let _e1776 = ((_e1504 < 0.5f) && (_e1484.w > 0.01f));
                        if (_e1522 < 0.001f) {
                            if _e1772 {
                                let _e1778 = (_e449 * 0.5f);
                                let _e1781 = smoothstep((_e1778 - _e1519), (_e1778 + _e1519), _e1512);
                                let _e1782 = (1f - _e1781);
                                if (_e1782 > 0.002f) {
                                    let _e1789 = global.member.member_37[1u];
                                    let _e1792 = select(vec3(_e1789), clamp(_e1484.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3(_e1776));
                                    let _e1801 = (clamp((vec3<f32>(0.050980393f, 0.050980393f, 0.050980393f) + ((_e1792 - vec3(dot(_e1792, vec3<f32>(0.2126f, 0.7152f, 0.0722f)))) * 1.6f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)) * _e1782);
                                    phi_25098_ = vec4<f32>(_e1801.x, _e1801.y, _e1801.z, (_e1782 + (_e1766 * _e1781)));
                                    break;
                                }
                            }
                            if (_e1766 > 0.002f) {
                                phi_25098_ = vec4<f32>(0f, 0f, 0f, _e1766);
                                break;
                            }
                            discard;
                        }
                        let _e1808 = -(_e1512);
                        let _e1809 = max(_e1808, 0f);
                        let _e1812 = global.member.member_2;
                        let _e1813 = clamp(_e1812, 0f, 2f);
                        let _e1814 = clamp(_e1813, 0f, 1f);
                        let _e1818 = global.member.member_7[2u];
                        let _e1824 = global.member.member_7[3u];
                        let _e1825 = clamp(_e1824, 0f, 1f);
                        let _e1827 = (clamp(_e1502, 0f, 1f) * _e1814);
                        switch bitcast<i32>(0u) {
                            default: {
                                if (_e1500 <= 0.5f) {
                                    phi_24136_ = 0f;
                                    break;
                                }
                                let _e1833 = (max((_e1809 - (0.25f * _e449)), 0f) / _e1500);
                                if (_e1833 >= 1f) {
                                    phi_24136_ = 0f;
                                    break;
                                }
                                let _e1836 = (1f - clamp(_e1833, 0f, 1f));
                                let _e1840 = max((1f - ((_e1836 * _e1836) * _e1836)), 0.000001f);
                                let _e1847 = (((_e1498 * _e1836) * _e1836) / (_e1500 * pow(_e1840, 0.6666667f)));
                                let _e1850 = inverseSqrt((1f + (_e1847 * _e1847)));
                                let _e1851 = (_e1847 * _e1850);
                                let _e1852 = (_e1851 * 0.6666667f);
                                let _e1856 = sqrt(max((1f - (_e1852 * _e1852)), 0.000001f));
                                phi_24136_ = (((_e1498 * pow(_e1840, 0.33333334f)) + _e1496) * (((_e1851 * _e1856) - (_e1850 * _e1852)) / max(((_e1850 * _e1856) + (_e1851 * _e1852)), 0.0001f)));
                                break;
                            }
                        }
                        let _e1868 = phi_24136_;
                        let _e1869 = (_e1868 * (clamp(_e1818, -1f, 1f) * _e1814));
                        let _e1874 = global.member.member_42[0i][0u];
                        let _e1876 = (_e535 && (_e1874 > 0f));
                        let _e1880 = global.member.member_35[3u];
                        let _e1881 = clamp(_e1880, 0f, 1f);
                        let _e1882 = select(1f, _e1881, _e1876);
                        let _e1885 = select(1f, clamp((_e1882 * 4f), 0f, 1f), _e1876);
                        let _e1887 = abs(_e1482.y);
                        let _e1889 = abs(_e1482.x);
                        let _e1890 = atan2(_e1887, _e1889);
                        let _e1891 = (_e1890 * 57.29578f);
                        let _e1900 = vec2<f32>((select(-1f, 1f, (_e474.x >= 0f)) * _e1887), (select(1f, -1f, (_e474.y >= 0f)) * _e1889));
                        let _e1905 = global.member.member_42[0i][1u];
                        let _e1910 = global.member.member_42[0i][2u];
                        let _e1911 = max(_e1910, 0f);
                        let _e1912 = (_e1905 > 0.5f);
                        let _e1913 = (_e1876 && _e1912);
                        let _e1917 = global.member.member_42[2i];
                        if _e1913 {
                            let _e1918 = vec2(_e449);
                            let _e1919 = (_e474 / _e1918);
                            let _e1920 = (_e1480 / _e1918);
                            switch bitcast<i32>(0u) {
                                default: {
                                    let _e1926 = max(abs((_e1494 / _e449)), 0.001f);
                                    let _e1927 = (_e1926 * 1.528665f);
                                    let _e1928 = vec2(_e1927);
                                    let _e1933 = clamp(((_e1928 - _e1920) / vec2((0.528665f * _e1926))), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                                    let _e1937 = (abs(_e1919) - _e1920);
                                    let _e1942 = vec2(mix(_e1927, _e1926, max(_e1933.x, _e1933.y)));
                                    let _e1943 = (_e1937 + _e1942);
                                    let _e1946 = max(vec2<f32>(0f, 0f), ((_e1937 + _e1928) / _e1928));
                                    let _e1947 = length(_e1946);
                                    let _e1950 = max(_e1946.x, _e1946.y);
                                    let _e1955 = select(clamp((min(_e1946.x, _e1946.y) / _e1950), 0f, 1f), 0f, (_e1950 == 0f));
                                    let _e1971 = ((_e1947 + 1f) - (1f / (1f - (((_e1955 * _e1955) * clamp(_e1947, 0f, 1f)) * ((((((((-0.926054f * _e1955) + 3.15601f) * _e1955) - 3.64122f) * _e1955) + 1.26803f) * _e1955) + 0.268531f)))));
                                    let _e1977 = ((length(max(vec2<f32>(0f, 0f), ((_e1946 * 1.528665f) - vec2<f32>(0.528665f, 0.528665f)))) * 0.654166f) + 0.345834f);
                                    let _e1979 = select(-1f, 1f, (_e1946.y > _e1946.x));
                                    let _e1993 = (min(max(_e1943.x, _e1943.y), 0f) + (_e1927 * (mix(mix(_e1971, _e1977, _e1933.x), mix(_e1971, _e1977, _e1933.y), clamp(((0.5f - _e1979) + (_e1979 * _e1955)), 0f, 1f)) - 1f)));
                                    let _e1994 = max(_e1943, vec2<f32>(0f, 0f));
                                    let _e2004 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e1943.x > _e1943.y))), normalize(_e1994), vec2(((_e1994.x + _e1994.y) > 0f)));
                                    let _e2007 = select((_e2004 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e1919 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e2004 <= vec2<f32>(0f, 0f)));
                                    let _e2011 = -(_e1993);
                                    let _e2016 = clamp((_e2011 / max((_e1917.w * _e1882), 0.001f)), 0f, 1f);
                                    let _e2030 = (_e1919 - (vec3<f32>(_e1993, _e2007.x, _e2007.y).yz * select(0f, ((_e1917.z * _e1882) * (1f - clamp(sqrt(clamp(((2f - _e2016) * _e2016), 0f, 1f)), 0f, 1f))), (_e2011 > 0f))));
                                    if (_e1917.x <= 0f) {
                                        phi_24161_ = _e2030;
                                        break;
                                    }
                                    let _e2036 = (abs(_e2030) - _e1920);
                                    let _e2037 = (_e2036 + _e1942);
                                    let _e2040 = max(vec2<f32>(0f, 0f), ((_e2036 + _e1928) / _e1928));
                                    let _e2041 = length(_e2040);
                                    let _e2044 = max(_e2040.x, _e2040.y);
                                    let _e2049 = select(clamp((min(_e2040.x, _e2040.y) / _e2044), 0f, 1f), 0f, (_e2044 == 0f));
                                    let _e2065 = ((_e2041 + 1f) - (1f / (1f - (((_e2049 * _e2049) * clamp(_e2041, 0f, 1f)) * ((((((((-0.926054f * _e2049) + 3.15601f) * _e2049) - 3.64122f) * _e2049) + 1.26803f) * _e2049) + 0.268531f)))));
                                    let _e2071 = ((length(max(vec2<f32>(0f, 0f), ((_e2040 * 1.528665f) - vec2<f32>(0.528665f, 0.528665f)))) * 0.654166f) + 0.345834f);
                                    let _e2073 = select(-1f, 1f, (_e2040.y > _e2040.x));
                                    let _e2087 = (min(max(_e2037.x, _e2037.y), 0f) + (_e1927 * (mix(mix(_e2065, _e2071, _e1933.x), mix(_e2065, _e2071, _e1933.y), clamp(((0.5f - _e2073) + (_e2073 * _e2049)), 0f, 1f)) - 1f)));
                                    let _e2088 = max(_e2037, vec2<f32>(0f, 0f));
                                    let _e2098 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e2037.x > _e2037.y))), normalize(_e2088), vec2(((_e2088.x + _e2088.y) > 0f)));
                                    let _e2101 = select((_e2098 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e2030 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e2098 <= vec2<f32>(0f, 0f)));
                                    let _e2105 = -(_e2087);
                                    if (_e2105 <= 0f) {
                                        phi_24161_ = _e2030;
                                        break;
                                    }
                                    let _e2126 = (1f - clamp((_e2105 / max(_e1917.y, 0.001f)), 0f, 1f));
                                    phi_24161_ = (_e2030 + (normalize((mix(vec3<f32>(_e2087, _e2101.x, _e2101.y).yz, normalize((vec2<f32>(_e2030.x, ((_e2030.y * _e1920.x) / max(_e1920.y, 0.001f))) + vec2<f32>(0.00001f, 0f))), vec2(select(0.5f, 0f, (_e1905 > 2.5f)))) + vec2<f32>(0.00001f, 0f))) * ((_e1917.x * _e1882) * (1f - sqrt(clamp((1f - (_e2126 * _e2126)), 0f, 1f))))));
                                    break;
                                }
                            }
                            let _e2137 = phi_24161_;
                            let _e2138 = (_e2137 * _e449);
                            phi_24386_ = length((_e2138 - _e474));
                            phi_24162_ = _e2138;
                        } else {
                            if _e1876 {
                                let _e2141 = (_e1809 / _e449);
                                let _e2144 = (_e2141 / max(_e1882, 0.001f));
                                let _e2146 = clamp((_e1890 * 19.098595f), 0f, 29.999f);
                                let _e2148 = clamp((_e2144 * 3f), 0f, 71.999f);
                                let _e2149 = i32(_e2146);
                                let _e2150 = i32(_e2148);
                                let _e2156 = ((_e2149 * 73i) + _e2150);
                                let _e2160 = global_7.member[_e2156];
                                let _e2164 = global_7.member[(_e2156 + 1i)];
                                let _e2165 = vec4((_e2148 - f32(_e2150)));
                                let _e2169 = global_7.member[(_e2156 + 73i)];
                                let _e2173 = global_7.member[(_e2156 + 74i)];
                                let _e2176 = mix(mix(_e2160, _e2164, _e2165), mix(_e2169, _e2173, _e2165), vec4((_e2146 - f32(_e2149))));
                                let _e2177 = clamp(_e1891, 0f, 89.999f);
                                let _e2178 = i32(_e2177);
                                let _e2182 = global_7.member[(2263i + _e2178)];
                                let _e2187 = global_7.member[(_e2178 + 2264i)];
                                let _e2192 = mix(_e2182.xy, _e2187.xy, vec2((_e2177 - f32(_e2178))));
                                let _e2209 = select(((select(_e2176.xy, _e2176.zw, vec2(((_e2144 >= _e2192.x) && (_e2144 < _e2192.y)))) * clamp((1f - ((_e2144 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e2141 < 0f)));
                                let _e2215 = (((_e1900 * _e2209.y) - (_e1482 * _e2209.x)) * _e449);
                                phi_24387_ = length(_e2215);
                                phi_24163_ = (_e474 + _e2215);
                            } else {
                                phi_24387_ = _e1869;
                                phi_24163_ = (_e474 - (_e1482 * _e1869));
                            }
                            let _e2221 = phi_24387_;
                            let _e2223 = phi_24163_;
                            phi_24386_ = _e2221;
                            phi_24162_ = _e2223;
                        }
                        let _e2225 = phi_24386_;
                        let _e2227 = phi_24162_;
                        let _e2229 = ((_e2227 / _e454) + vec2<f32>(0.5f, 0.5f));
                        let _e2234 = global.member.member_16;
                        let _e2235 = _e2234.xy;
                        let _e2238 = global.member.member;
                        let _e2239 = (_e2238 * 0.5f);
                        let _e2240 = (_e2235 + _e2239);
                        let _e2241 = _e2234.zw;
                        let _e2243 = max((_e2241 - _e2239), _e2240);
                        let _e2244 = clamp((_e468 + (_e2229 * _e470)), _e2240, _e2243);
                        switch bitcast<i32>(0u) {
                            default: {
                                let _e2246 = min(_e521, 8i);
                                phi_24164_ = 0i;
                                loop {
                                    let _e2248 = phi_24164_;
                                    if (_e2248 < _e2246) {
                                        let _e2253 = global.member.member_27[_e2248];
                                        let _e2260 = global.member.member_28[_e2248][0u];
                                        let _e2266 = clamp((_e2260 * _e449), 0f, max(min(_e2253.z, _e2253.w), 0f));
                                        let _e2271 = ((abs((_e2227 - _e2253.xy)) - _e2253.zw) + vec2(_e2266));
                                        let _e2279 = ((min(max(_e2271.x, _e2271.y), 0f) + length(max(_e2271, vec2<f32>(0f, 0f)))) - _e2266);
                                        phi_25095_ = _e2248;
                                        loop {
                                            let _e2281 = phi_25095_;
                                            let _e2283 = (_e2281 - 1i);
                                            let _e2286 = local[max(_e2283, 0i)];
                                            local_35 = _e2281;
                                            local_36 = _e2281;
                                            if ((_e2281 > 0i) && (_e2286 > _e2279)) {
                                                continue;
                                            } else {
                                                break;
                                            }
                                            continuing {
                                                let _e2290 = local[_e2283];
                                                local[_e2281] = _e2290;
                                                let _e2293 = local_1[_e2283];
                                                local_1[_e2281] = _e2293;
                                                phi_25095_ = _e2283;
                                            }
                                        }
                                        let _e2296 = local_35;
                                        local[_e2296] = _e2279;
                                        let _e2299 = local_36;
                                        local_1[_e2299] = _e2248;
                                        continue;
                                    } else {
                                        break;
                                    }
                                    continuing {
                                        phi_24164_ = (_e2248 + 1i);
                                    }
                                }
                                let _e2303 = local_1[0i];
                                let _e2307 = global.member.member_27[_e2303];
                                let _e2312 = global.member.member_28[_e2303][0u];
                                let _e2318 = clamp((_e2312 * _e449), 0f, max(min(_e2307.z, _e2307.w), 0f));
                                let _e2320 = local[0i];
                                let _e2325 = global.member.member_26[1u];
                                let _e2329 = global.member.member_26[3u];
                                if ((_e2246 < 2i) || (max(_e2325, _e2329) <= 0f)) {
                                    phi_24202_ = _e2320;
                                    break;
                                }
                                let _e2333 = local[0i];
                                let _e2338 = global.member.member_34[_e2303][0u];
                                phi_24166_ = 1i;
                                loop {
                                    let _e2340 = phi_24166_;
                                    phi_24167_ = -1i;
                                    if (_e2340 < _e2246) {
                                        let _e2343 = local_1[_e2340];
                                        let _e2348 = global.member.member_34[_e2343][0u];
                                        if (_e2348 >= 0.99f) {
                                            phi_24167_ = _e2340;
                                            break;
                                        }
                                        continue;
                                    } else {
                                        break;
                                    }
                                    continuing {
                                        phi_24166_ = (_e2340 + 1i);
                                    }
                                }
                                let _e2352 = phi_24167_;
                                phi_24175_ = _e2333;
                                if ((_e2338 >= 0.99f) && (_e2352 > 0i)) {
                                    let _e2357 = local_1[_e2352];
                                    let _e2361 = global.member.member_27[_e2357];
                                    let _e2366 = global.member.member_28[_e2357][0u];
                                    let _e2372 = clamp((_e2366 * _e449), 0f, max(min(_e2361.z, _e2361.w), 0f));
                                    let _e2393 = global.member.member_26[2u];
                                    let _e2396 = max((_e2325 + (_e2393 * max(((length(max(((abs((_e2307.xy - _e2361.xy)) - (_e2307.zw - vec2(_e2318))) - (_e2361.zw - vec2(_e2372))), vec2<f32>(0f, 0f))) - _e2318) - _e2372), 0f))), _e2329);
                                    phi_24178_ = _e2333;
                                    if (_e2396 > 0.5f) {
                                        phi_24171_ = 0f;
                                        phi_24170_ = 0i;
                                        phi_24169_ = 0i;
                                        loop {
                                            let _e2399 = phi_24171_;
                                            let _e2401 = phi_24170_;
                                            let _e2403 = phi_24169_;
                                            local_37 = _e2401;
                                            local_38 = _e2399;
                                            if (_e2403 < _e2246) {
                                                let _e2406 = local_1[_e2403];
                                                let _e2412 = global.member.member_34[_e2406][0u];
                                                if ((_e2406 != _e2303) && (_e2412 < 0.99f)) {
                                                    phi_25135_ = _e2399;
                                                    phi_25134_ = _e2401;
                                                    continue;
                                                }
                                                let _e2416 = local[_e2403];
                                                let _e2418 = max((_e2396 - _e2416), 0f);
                                                if (_e2418 <= 0f) {
                                                    phi_25135_ = _e2399;
                                                    phi_25134_ = _e2401;
                                                    continue;
                                                }
                                                phi_25135_ = (_e2399 + (_e2418 * _e2418));
                                                phi_25134_ = (_e2401 + 1i);
                                                continue;
                                            } else {
                                                break;
                                            }
                                            continuing {
                                                let _e2424 = phi_25135_;
                                                let _e2426 = phi_25134_;
                                                phi_24171_ = _e2424;
                                                phi_24170_ = _e2426;
                                                phi_24169_ = (_e2403 + 1i);
                                            }
                                        }
                                        let _e2429 = local_37;
                                        phi_24179_ = _e2333;
                                        if (_e2429 >= 2i) {
                                            let _e2431 = local[0i];
                                            let _e2434 = local_38;
                                            let _e2436 = (max(_e2396, _e2431) - sqrt(_e2434));
                                            let _e2437 = local[0i];
                                            phi_24173_ = _e2436;
                                            if (_e2437 < 0f) {
                                                phi_24173_ = mix(_e2436, _e2437, smoothstep(0f, (-6f * _e449), _e2437));
                                            }
                                            let _e2443 = phi_24173_;
                                            let _e2444 = local[0i];
                                            phi_24179_ = min(_e2443, _e2444);
                                        }
                                        let _e2447 = phi_24179_;
                                        phi_24178_ = _e2447;
                                    }
                                    let _e2449 = phi_24178_;
                                    phi_24175_ = _e2449;
                                }
                                let _e2451 = phi_24175_;
                                phi_24202_ = _e2451;
                                break;
                            }
                        }
                        let _e2453 = phi_24202_;
                        let _e2458 = global.member.member_39;
                        let _e2460 = (_e2458.yzw * _e449);
                        let _e2466 = i32(round(_e2458.x));
                        let _e2475 = select(select(select(vec2<f32>(1f, 0f), vec2<f32>(-1f, 0f), vec2((_e2466 == 3i))), vec2<f32>(0f, -1f), vec2((_e2466 == 2i))), vec2<f32>(0f, 1f), vec2((_e2466 == 1i)));
                        let _e2476 = abs(_e2475);
                        let _e2477 = (_e2460.y * 0.5f);
                        let _e2480 = max((_e1480 - (_e2476 * _e2477)), vec2<f32>(1f, 1f));
                        let _e2482 = (-(_e2475) * _e2477);
                        let _e2486 = min(_e1494, min(_e2480.x, _e2480.y));
                        let _e2491 = ((abs((_e2227 - _e2482)) - _e2480) + vec2(_e2486));
                        let _e2499 = ((min(max(_e2491.x, _e2491.y), 0f) + length(max(_e2491, vec2<f32>(0f, 0f)))) - _e2486);
                        let _e2502 = vec2<f32>(_e2476.y, _e2476.x);
                        let _e2503 = dot(_e2480, _e2476);
                        let _e2506 = min((8f * _e449), _e2503);
                        let _e2507 = (_e2460.y + _e2506);
                        let _e2509 = min(_e2460.z, (0.5f * _e2507));
                        let _e2511 = (_e2507 + (_e2509 * 0.41421357f));
                        let _e2513 = (2f * _e449);
                        let _e2515 = max(((dot(_e2480, _e2502) - _e2511) - _e2513), 0f);
                        let _e2523 = (_e2227 - ((_e2482 + (_e2475 * (_e2503 - _e2506))) + (_e2502 * clamp(_e2460.x, -(_e2515), _e2515))));
                        let _e2535 = ((abs((vec2<f32>((_e2523.x + _e2523.y), (_e2523.y - _e2523.x)) * 0.70710677f)) - vec2((_e2511 * 0.70710677f))) + vec2(_e2509));
                        let _e2543 = ((min(max(_e2535.x, _e2535.y), 0f) + length(max(_e2535, vec2<f32>(0f, 0f)))) - _e2509);
                        let _e2544 = min(_e2543, _e2499);
                        let _e2551 = (max(_e2513, _e2544) - length(max((vec2(_e2513) - vec2<f32>(_e2543, _e2499)), vec2<f32>(0f, 0f))));
                        phi_24236_ = _e2551;
                        if (_e2544 < 0f) {
                            phi_24236_ = mix(_e2551, _e2544, smoothstep(0f, (-6f * _e449), _e2544));
                        }
                        let _e2557 = phi_24236_;
                        let _e2563 = (_e2227.y > 0f);
                        let _e2567 = select(_e1494, select(select(_e533.x, _e533.w, _e2563), select(_e533.y, _e533.z, _e2563), (_e2227.x > 0f)), _e552);
                        let _e2571 = ((abs(_e2227) - _e1480) + vec2(_e2567));
                        let _e2585 = clamp((select(select(max(-(((min(max(_e2571.x, _e2571.y), 0f) + length(max(_e2571, vec2<f32>(0f, 0f)))) - _e2567)), 0f), max(-(_e2557), 0f), _e527), max(-(_e2453), 0f), _e553) / _e1492), 0f, 1f);
                        switch bitcast<i32>(0u) {
                            default: {
                                let _e2590 = global.member.member_13[0u];
                                let _e2595 = global.member.member_13[2u];
                                let _e2597 = ((_e2590 > 0.5f) && (_e2595 > 0.001f));
                                local_56 = _e2597;
                                if !(_e2597) {
                                    phi_24285_ = vec2<f32>(_e1825, 1f);
                                    break;
                                }
                                let _e2601 = i32((_e2590 + 0.5f));
                                let _e2612 = clamp(select(select(select((1f - _e472.x), _e472.x, (_e2601 == 3i)), (1f - _e472.y), (_e2601 == 2i)), _e472.y, (_e2601 == 1i)), 0f, 1f);
                                let _e2616 = global.member.member_13[3u];
                                let _e2623 = global.member.member_15[0u];
                                phi_24283_ = _e2623;
                                phi_24282_ = 0i;
                                loop {
                                    let _e2625 = phi_24283_;
                                    let _e2627 = phi_24282_;
                                    local_39 = _e2625;
                                    if (_e2627 < (clamp(i32((_e2616 + 0.5f)), 2i, 4i) - 1i)) {
                                        let _e2633 = global.member.member_14[_e2627];
                                        let _e2634 = (_e2627 + 1i);
                                        let _e2638 = global.member.member_14[_e2634];
                                        local_85 = _e2634;
                                        phi_25145_ = _e2625;
                                        if (_e2612 >= _e2633) {
                                            let _e2645 = global.member.member_15[_e2627];
                                            let _e2649 = global.member.member_15[_e2634];
                                            phi_25145_ = mix(_e2645, _e2649, smoothstep(_e2633, max(_e2638, (_e2633 + 0.0001f)), _e2612));
                                        }
                                        let _e2653 = phi_25145_;
                                        local_84 = _e2653;
                                        continue;
                                    } else {
                                        break;
                                    }
                                    continuing {
                                        let _e6800 = local_84;
                                        phi_24283_ = _e6800;
                                        let _e6803 = local_85;
                                        phi_24282_ = _e6803;
                                    }
                                }
                                let _e2656 = local_39;
                                phi_24285_ = vec2<f32>(mix(_e1825, clamp(_e2656, 0f, 1f), clamp(_e2595, 0f, 1f)), f32());
                                break;
                            }
                        }
                        let _e2661 = phi_24285_;
                        let _e2669 = global.member.member_21[3u];
                        let _e2670 = (_e2669 > 0.5f);
                        let _e2673 = global.member.member_19;
                        let _e2674 = _e2673.xy;
                        let _e2675 = _e2673.zw;
                        let _e2677 = (_e2674 + (_e2229 * _e2675));
                        switch bitcast<i32>(0u) {
                            default: {
                                let _e2682 = global.member.member_8[3u];
                                let _e2683 = (_e2682 < 0.5f);
                                local_40 = _e2683;
                                if _e2683 {
                                    phi_24340_ = _e2244;
                                    break;
                                }
                                phi_24340_ = clamp(((_e2244 - _e2235) / max((max(_e2241, _e2235) - _e2235), _e2238)), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                                break;
                            }
                        }
                        let _e2691 = phi_24340_;
                        let _e2692 = vec2(_e2670);
                        let _e2693 = select(_e2691, _e2677, _e2692);
                        let _e2694 = textureSampleLevel(global_1, global_6, _e2693, 0f);
                        let _e2699 = (_e2694.xyz / vec3(max(_e2694.w, 0.001f)));
                        let _e2703 = global.member.member_8[1u];
                        let _e2708 = global.member.member_18[0u];
                        let _e2711 = (_e1814 > 0f);
                        let _e2713 = textureSampleLevel(global_3, global_6, _e2693, 0f);
                        let _e2714 = textureSampleLevel(global_2, global_6, _e2244, 0f);
                        let _e2715 = vec4((((_e2703 > 0.5f) || (_e2708 > 0f)) && _e2711));
                        let _e2716 = select(_e2714, _e2713, _e2715);
                        let _e2728 = global.member.member_23[3u];
                        let _e2731 = ((_e2670 && (_e2728 > 0f)) && _e2711);
                        phi_24376_ = _e2699;
                        if _e2731 {
                            let _e2732 = textureSampleLevel(global_5, global_6, _e2693, 0f);
                            phi_24376_ = mix(_e2699, (_e2732.xyz / vec3(max(_e2732.w, 0.001f))), vec3(clamp(_e2728, 0f, 1f)));
                        }
                        let _e2742 = phi_24376_;
                        let _e2744 = max(0.55f, (1f / _e449));
                        let _e2746 = max(0.3f, (0.5f / _e449));
                        let _e2747 = (_e1808 / _e449);
                        let _e2748 = !(_e1913);
                        let _e2750 = max(_e2747, 0f);
                        let _e2752 = (_e2750 - _e2746);
                        let _e2753 = max(_e1882, 0.001f);
                        let _e2755 = (_e2752 / _e2753);
                        let _e2757 = clamp((_e1890 * 19.098595f), 0f, 29.999f);
                        let _e2759 = clamp((_e2755 * 3f), 0f, 71.999f);
                        let _e2760 = i32(_e2757);
                        let _e2761 = i32(_e2759);
                        let _e2766 = (_e2760 * 73i);
                        let _e2767 = (_e2766 + _e2761);
                        let _e2771 = global_7.member[_e2767];
                        let _e2775 = global_7.member[(_e2767 + 1i)];
                        let _e2776 = vec4((_e2759 - f32(_e2761)));
                        let _e2780 = global_7.member[(_e2767 + 73i)];
                        let _e2784 = global_7.member[(_e2767 + 74i)];
                        let _e2786 = vec4((_e2757 - f32(_e2760)));
                        let _e2787 = mix(mix(_e2771, _e2775, _e2776), mix(_e2780, _e2784, _e2776), _e2786);
                        let _e2788 = clamp(_e1891, 0f, 89.999f);
                        let _e2789 = i32(_e2788);
                        let _e2793 = global_7.member[(2263i + _e2789)];
                        let _e2798 = global_7.member[(_e2789 + 2264i)];
                        let _e2803 = mix(_e2793.xy, _e2798.xy, vec2((_e2788 - f32(_e2789))));
                        let _e2820 = select(((select(_e2787.xy, _e2787.zw, vec2(((_e2755 >= _e2803.x) && (_e2755 < _e2803.y)))) * clamp((1f - ((_e2755 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e2752 < 0f)));
                        let _e2821 = (_e2750 + _e2746);
                        let _e2823 = (_e2821 / _e2753);
                        let _e2825 = clamp((_e2823 * 3f), 0f, 71.999f);
                        let _e2826 = i32(_e2825);
                        let _e2829 = (_e2766 + _e2826);
                        let _e2833 = global_7.member[_e2829];
                        let _e2837 = global_7.member[(_e2829 + 1i)];
                        let _e2838 = vec4((_e2825 - f32(_e2826)));
                        let _e2842 = global_7.member[(_e2829 + 73i)];
                        let _e2846 = global_7.member[(_e2829 + 74i)];
                        let _e2848 = mix(mix(_e2833, _e2837, _e2838), mix(_e2842, _e2846, _e2838), _e2786);
                        let _e2863 = select(((select(_e2848.xy, _e2848.zw, vec2(((_e2823 >= _e2803.x) && (_e2823 < _e2803.y)))) * clamp((1f - ((_e2823 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e2821 < 0f)));
                        phi_24375_ = _e2742;
                        phi_24372_ = mix(_e2699, (_e2716.xyz / vec3(max(_e2716.w, 0.001f))), vec3(clamp(_e2716.w, 0f, 1f)));
                        if ((_e1876 && _e2748) && (length(vec2<f32>(((_e2863.x - _e2820.x) + (2f * _e2746)), (_e2863.y - _e2820.y))) > (_e2746 * 4f))) {
                            phi_24371_ = vec3<f32>(0f, 0f, 0f);
                            phi_24370_ = vec3<f32>(0f, 0f, 0f);
                            phi_24369_ = vec3<f32>(0f, 0f, 0f);
                            phi_24368_ = vec3<f32>(0f, 0f, 0f);
                            phi_24367_ = 0f;
                            phi_24366_ = 0i;
                            loop {
                                let _e2877 = phi_24371_;
                                let _e2879 = phi_24370_;
                                let _e2881 = phi_24369_;
                                let _e2883 = phi_24368_;
                                let _e2885 = phi_24367_;
                                let _e2887 = phi_24366_;
                                local_41 = _e2885;
                                local_42 = _e2885;
                                local_43 = _e2885;
                                local_44 = _e2885;
                                local_45 = _e2883;
                                local_46 = _e2881;
                                local_47 = _e2879;
                                local_48 = _e2877;
                                if (_e2887 < 8i) {
                                    local_6 = array<f32, 8>(-0.6464f, -0.3876f, -0.2094f, -0.0646f, 0.0646f, 0.2094f, 0.3876f, 0.6464f);
                                    let _e2890 = local_6[_e2887];
                                    local_7 = array<f32, 8>(-0.6464f, -0.3876f, -0.2094f, -0.0646f, 0.0646f, 0.2094f, 0.3876f, 0.6464f);
                                    let _e2895 = local_7[(((_e2887 * 3i) + 5i) & 7i)];
                                    let _e2897 = (vec2<f32>(_e2890, _e2895) * _e2746);
                                    let _e2899 = (_e2747 - dot(_e2897, _e1482));
                                    let _e2901 = select(0f, 1f, (_e2899 >= 0f));
                                    let _e2902 = max(_e2899, 0f);
                                    let _e2904 = (_e2902 / _e2753);
                                    let _e2906 = clamp((_e2904 * 3f), 0f, 71.999f);
                                    let _e2907 = i32(_e2906);
                                    let _e2910 = (_e2766 + _e2907);
                                    let _e2914 = global_7.member[_e2910];
                                    let _e2918 = global_7.member[(_e2910 + 1i)];
                                    let _e2919 = vec4((_e2906 - f32(_e2907)));
                                    let _e2923 = global_7.member[(_e2910 + 73i)];
                                    let _e2927 = global_7.member[(_e2910 + 74i)];
                                    let _e2929 = mix(mix(_e2914, _e2918, _e2919), mix(_e2923, _e2927, _e2919), _e2786);
                                    let _e2944 = select(((select(_e2929.xy, _e2929.zw, vec2(((_e2904 >= _e2803.x) && (_e2904 < _e2803.y)))) * clamp((1f - ((_e2904 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e2902 < 0f)));
                                    let _e2954 = (((_e474 + (((_e2897 + (_e1900 * _e2944.y)) - (_e1482 * _e2944.x)) * _e449)) / _e454) + vec2<f32>(0.5f, 0.5f));
                                    let _e2957 = clamp((_e468 + (_e2954 * _e470)), _e2240, _e2243);
                                    switch bitcast<i32>(0u) {
                                        default: {
                                            let _e2962 = local_40;
                                            if _e2962 {
                                                phi_25088_ = _e2957;
                                                break;
                                            }
                                            phi_25088_ = clamp(((_e2957 - _e2235) / max((max(_e2241, _e2235) - _e2235), _e2238)), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                                            break;
                                        }
                                    }
                                    let _e2970 = phi_25088_;
                                    let _e2971 = select(_e2970, (_e2674 + (_e2954 * _e2675)), _e2692);
                                    let _e2972 = textureSampleLevel(global_1, global_6, _e2971, 0f);
                                    let _e2973 = textureSampleLevel(global_3, global_6, _e2971, 0f);
                                    let _e2974 = textureSampleLevel(global_2, global_6, _e2957, 0f);
                                    let _e2975 = select(_e2974, _e2973, _e2715);
                                    let _e2980 = (_e2972.xyz / vec3(max(_e2972.w, 0.001f)));
                                    let _e2988 = mix(_e2980, (_e2975.xyz / vec3(max(_e2975.w, 0.001f))), vec3(clamp(_e2975.w, 0f, 1f)));
                                    local_86 = (_e2877 + _e2980);
                                    local_87 = (_e2879 + (_e2980 * _e2901));
                                    local_88 = (_e2881 + _e2988);
                                    local_89 = (_e2883 + (_e2988 * _e2901));
                                    local_90 = (_e2885 + _e2901);
                                    continue;
                                } else {
                                    break;
                                }
                                continuing {
                                    let _e6811 = local_86;
                                    phi_24371_ = _e6811;
                                    let _e6814 = local_87;
                                    phi_24370_ = _e6814;
                                    let _e6817 = local_88;
                                    phi_24369_ = _e6817;
                                    let _e6820 = local_89;
                                    phi_24368_ = _e6820;
                                    let _e6823 = local_90;
                                    phi_24367_ = _e6823;
                                    phi_24366_ = (_e2887 + 1i);
                                }
                            }
                            let _e2998 = local_41;
                            let _e3001 = local_42;
                            let _e3003 = local_43;
                            let _e3005 = local_44;
                            let _e3006 = vec3<f32>(_e3001, _e3003, _e3005);
                            let _e3008 = local_45;
                            let _e3011 = local_46;
                            let _e3013 = vec3((_e2998 > 0.5f));
                            let _e3016 = local_47;
                            let _e3019 = local_48;
                            let _e3021 = select((_e3019 * 0.125f), (_e3016 / _e3006), _e3013);
                            phi_24377_ = _e3021;
                            if _e2731 {
                                let _e3022 = textureSampleLevel(global_5, global_6, _e2693, 0f);
                                phi_24377_ = mix(_e3021, (_e3022.xyz / vec3(max(_e3022.w, 0.001f))), vec3(clamp(_e2728, 0f, 1f)));
                            }
                            let _e3032 = phi_24377_;
                            phi_24375_ = _e3032;
                            phi_24372_ = select((_e3011 * 0.125f), (_e3008 / _e3006), _e3013);
                        }
                        let _e3034 = phi_24375_;
                        let _e3036 = phi_24372_;
                        let _e3038 = mix(_e3036, _e3034, vec3((_e2661.x * mix(_e1490, 1f, smoothstep(0.1f, 1f, _e2585)))));
                        phi_24438_ = _e3038;
                        if (_e1876 && ((_e2225 != 0f) || (_e2748 && (_e1522 > 0f)))) {
                            let _e3049 = ((3.6842f * _e1911) * ((-5f + (8.68f * _e1882)) * 0.27173913f));
                            let _e3051 = normalize((_e1482 + vec2<f32>(0.00001f, 0f)));
                            let _e3062 = vec2<f32>((((_e3051.x * -0.25882f) + (_e3051.y * 0.96593f)) * 1.2f), (((_e3051.x * 0.96593f) - (_e3051.y * -0.25882f)) * 0.8333333f));
                            phi_25062_ = false;
                            if _e2748 {
                                phi_25063_ = false;
                                phi_24432_ = 0i;
                                loop {
                                    let _e3064 = phi_25063_;
                                    let _e3066 = phi_24432_;
                                    local_91 = _e3064;
                                    if (_e3066 < 7i) {
                                        continue;
                                    } else {
                                        break;
                                    }
                                    continuing {
                                        let _e3074 = (_e474 + ((_e3062 * (_e3049 * ((f32(_e3066) * 0.33333334f) - 1f))) * _e449));
                                        let _e3076 = max(abs(_e1494), 0.001f);
                                        let _e3077 = (_e3076 * 1.528665f);
                                        let _e3078 = vec2(_e3077);
                                        let _e3083 = clamp(((_e3078 - _e1480) / vec2((0.528665f * _e3076))), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                                        let _e3087 = (abs(_e3074) - _e1480);
                                        let _e3092 = vec2(mix(_e3077, _e3076, max(_e3083.x, _e3083.y)));
                                        let _e3093 = (_e3087 + _e3092);
                                        let _e3096 = max(vec2<f32>(0f, 0f), ((_e3087 + _e3078) / _e3078));
                                        let _e3097 = length(_e3096);
                                        let _e3100 = max(_e3096.x, _e3096.y);
                                        let _e3105 = select(clamp((min(_e3096.x, _e3096.y) / _e3100), 0f, 1f), 0f, (_e3100 == 0f));
                                        let _e3121 = ((_e3097 + 1f) - (1f / (1f - (((_e3105 * _e3105) * clamp(_e3097, 0f, 1f)) * ((((((((-0.926054f * _e3105) + 3.15601f) * _e3105) - 3.64122f) * _e3105) + 1.26803f) * _e3105) + 0.268531f)))));
                                        let _e3127 = ((length(max(vec2<f32>(0f, 0f), ((_e3096 * 1.528665f) - vec2<f32>(0.528665f, 0.528665f)))) * 0.654166f) + 0.345834f);
                                        let _e3129 = select(-1f, 1f, (_e3096.y > _e3096.x));
                                        let _e3143 = (min(max(_e3093.x, _e3093.y), 0f) + (_e3077 * (mix(mix(_e3121, _e3127, _e3083.x), mix(_e3121, _e3127, _e3083.y), clamp(((0.5f - _e3129) + (_e3129 * _e3105)), 0f, 1f)) - 1f)));
                                        let _e3144 = max(_e3093, vec2<f32>(0f, 0f));
                                        let _e3154 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e3093.x > _e3093.y))), normalize(_e3144), vec2(((_e3144.x + _e3144.y) > 0f)));
                                        let _e3157 = select((_e3154 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e3074 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e3154 <= vec2<f32>(0f, 0f)));
                                        local_8[_e3066] = (-(_e3143) / _e449);
                                        local_9[_e3066] = vec3<f32>(_e3143, _e3157.x, _e3157.y).yz;
                                        let _e3166 = abs(_e3157.y);
                                        let _e3167 = abs(_e3157.x);
                                        local_10[_e3066] = (atan2(_e3166, _e3167) * 57.29578f);
                                        local_11[_e3066] = vec2<f32>((select(-1f, 1f, (_e3074.x >= 0f)) * _e3166), (select(1f, -1f, (_e3074.y >= 0f)) * _e3167));
                                        let _e3181 = local_11[_e3066];
                                        let _e3184 = (_e3074 + (_e3181 * (0.5f * _e449)));
                                        let _e3189 = ((abs(_e3184) - _e1480) + _e3092);
                                        let _e3190 = max(_e3189, vec2<f32>(0f, 0f));
                                        let _e3202 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e3189.x > _e3189.y))), normalize(_e3190), vec2(((_e3190.x + _e3190.y) > 0f)));
                                        let _e3205 = select((_e3202 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e3184 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e3202 <= vec2<f32>(0f, 0f)));
                                        let _e3212 = local_10[_e3066];
                                        local_12[_e3066] = (((atan2(abs(_e3205.y), abs(_e3205.x)) * 57.29578f) - _e3212) * 2f);
                                        let _e3216 = local_8[_e3066];
                                        let _e3217 = max(_e3216, 0f);
                                        let _e3219 = local_10[_e3066];
                                        let _e3220 = (_e3217 - _e2744);
                                        let _e3222 = (_e3220 / _e2753);
                                        let _e3224 = clamp((_e3219 * 0.33333334f), 0f, 29.999f);
                                        let _e3226 = clamp((_e3222 * 3f), 0f, 71.999f);
                                        let _e3227 = i32(_e3224);
                                        let _e3228 = i32(_e3226);
                                        let _e3233 = (_e3227 * 73i);
                                        let _e3234 = (_e3233 + _e3228);
                                        let _e3238 = global_7.member[_e3234];
                                        let _e3242 = global_7.member[(_e3234 + 1i)];
                                        let _e3243 = vec4((_e3226 - f32(_e3228)));
                                        let _e3247 = global_7.member[(_e3234 + 73i)];
                                        let _e3251 = global_7.member[(_e3234 + 74i)];
                                        let _e3253 = vec4((_e3224 - f32(_e3227)));
                                        let _e3254 = mix(mix(_e3238, _e3242, _e3243), mix(_e3247, _e3251, _e3243), _e3253);
                                        let _e3255 = clamp(_e3219, 0f, 89.999f);
                                        let _e3256 = i32(_e3255);
                                        let _e3260 = global_7.member[(2263i + _e3256)];
                                        let _e3265 = global_7.member[(_e3256 + 2264i)];
                                        let _e3270 = mix(_e3260.xy, _e3265.xy, vec2((_e3255 - f32(_e3256))));
                                        let _e3287 = select(((select(_e3254.xy, _e3254.zw, vec2(((_e3222 >= _e3270.x) && (_e3222 < _e3270.y)))) * clamp((1f - ((_e3222 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e3220 < 0f)));
                                        let _e3288 = (_e3217 + _e2744);
                                        let _e3290 = (_e3288 / _e2753);
                                        let _e3292 = clamp((_e3290 * 3f), 0f, 71.999f);
                                        let _e3293 = i32(_e3292);
                                        let _e3296 = (_e3233 + _e3293);
                                        let _e3300 = global_7.member[_e3296];
                                        let _e3304 = global_7.member[(_e3296 + 1i)];
                                        let _e3305 = vec4((_e3292 - f32(_e3293)));
                                        let _e3309 = global_7.member[(_e3296 + 73i)];
                                        let _e3313 = global_7.member[(_e3296 + 74i)];
                                        let _e3315 = mix(mix(_e3300, _e3304, _e3305), mix(_e3309, _e3313, _e3305), _e3253);
                                        let _e3330 = select(((select(_e3315.xy, _e3315.zw, vec2(((_e3290 >= _e3270.x) && (_e3290 < _e3270.y)))) * clamp((1f - ((_e3290 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e3288 < 0f)));
                                        phi_25063_ = (_e3064 || (length(vec2<f32>(((_e3330.x - _e3287.x) + (2f * _e2744)), (_e3330.y - _e3287.y))) > (_e2744 * 4f)));
                                        phi_24432_ = (_e3066 + 1i);
                                    }
                                }
                                let _e6842 = local_91;
                                phi_25062_ = _e6842;
                            }
                            let _e3345 = phi_25062_;
                            phi_24437_ = vec3<f32>(0f, 0f, 0f);
                            phi_24433_ = 0i;
                            loop {
                                let _e3347 = phi_24437_;
                                let _e3349 = phi_24433_;
                                local_55 = _e3347;
                                if (_e3349 < 7i) {
                                    let _e3352 = (f32(_e3349) * 0.33333334f);
                                    let _e3353 = (_e3352 - 1f);
                                    let _e3355 = (_e3062 * (_e3049 * _e3353));
                                    let _e3364 = vec3<f32>((max(_e3353, 0f) * 0.5f), ((1f - abs(_e3353)) * 0.33333334f), (max((1f - _e3352), 0f) * 0.5f));
                                    if _e3345 {
                                        phi_25082_ = vec3<f32>(0f, 0f, 0f);
                                        phi_25081_ = vec3<f32>(0f, 0f, 0f);
                                        phi_25080_ = 0f;
                                        phi_25079_ = 0i;
                                        loop {
                                            let _e3366 = phi_25082_;
                                            let _e3368 = phi_25081_;
                                            let _e3370 = phi_25080_;
                                            let _e3372 = phi_25079_;
                                            local_49 = _e3370;
                                            local_50 = _e3370;
                                            local_51 = _e3370;
                                            local_52 = _e3370;
                                            local_53 = _e3368;
                                            local_54 = _e3366;
                                            if (_e3372 < 8i) {
                                                continue;
                                            } else {
                                                break;
                                            }
                                            continuing {
                                                local_13 = array<f32, 8>(-0.6464f, -0.3876f, -0.2094f, -0.0646f, 0.0646f, 0.2094f, 0.3876f, 0.6464f);
                                                let _e3375 = local_13[_e3372];
                                                local_14 = array<f32, 8>(-0.6464f, -0.3876f, -0.2094f, -0.0646f, 0.0646f, 0.2094f, 0.3876f, 0.6464f);
                                                let _e3380 = local_14[(((_e3372 * 3i) + 5i) & 7i)];
                                                let _e3382 = (vec2<f32>(_e3375, _e3380) * _e2744);
                                                let _e3386 = select(0f, 1f, ((_e2747 - dot(_e3382, _e1482)) >= 0f));
                                                local_15 = array<f32, 8>(-0.4375f, -0.3125f, -0.1875f, -0.0625f, 0.0625f, 0.1875f, 0.3125f, 0.4375f);
                                                let _e3391 = local_15[(((_e3372 * 5i) + 2i) & 7i)];
                                                let _e3397 = local_8[_e3349];
                                                let _e3398 = (_e3382 + (_e3062 * (_e3049 * (_e3353 + (_e3391 * 0.33333334f)))));
                                                let _e3399 = (_e3398 - _e3355);
                                                let _e3401 = local_9[_e3349];
                                                let _e3403 = (_e3397 - dot(_e3399, _e3401));
                                                let _e3405 = local_10[_e3349];
                                                let _e3407 = local_12[_e3349];
                                                let _e3409 = local_11[_e3349];
                                                let _e3412 = (_e3405 + (_e3407 * dot(_e3399, _e3409)));
                                                let _e3414 = (_e3403 / _e2753);
                                                let _e3416 = clamp((_e3412 * 0.33333334f), 0f, 29.999f);
                                                let _e3418 = clamp((_e3414 * 3f), 0f, 71.999f);
                                                let _e3419 = i32(_e3416);
                                                let _e3420 = i32(_e3418);
                                                let _e3426 = ((_e3419 * 73i) + _e3420);
                                                let _e3430 = global_7.member[_e3426];
                                                let _e3434 = global_7.member[(_e3426 + 1i)];
                                                let _e3435 = vec4((_e3418 - f32(_e3420)));
                                                let _e3439 = global_7.member[(_e3426 + 73i)];
                                                let _e3443 = global_7.member[(_e3426 + 74i)];
                                                let _e3446 = mix(mix(_e3430, _e3434, _e3435), mix(_e3439, _e3443, _e3435), vec4((_e3416 - f32(_e3419))));
                                                let _e3447 = clamp(_e3412, 0f, 89.999f);
                                                let _e3448 = i32(_e3447);
                                                let _e3452 = global_7.member[(2263i + _e3448)];
                                                let _e3457 = global_7.member[(_e3448 + 2264i)];
                                                let _e3462 = mix(_e3452.xy, _e3457.xy, vec2((_e3447 - f32(_e3448))));
                                                let _e3479 = select(((select(_e3446.xy, _e3446.zw, vec2(((_e3414 >= _e3462.x) && (_e3414 < _e3462.y)))) * clamp((1f - ((_e3414 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e3403 < 0f)));
                                                let _e3480 = local_11[_e3349];
                                                let _e3484 = local_9[_e3349];
                                                let _e3495 = textureSampleLevel(global_2, global_6, clamp((_e468 + ((((_e474 + (((_e3398 + (_e3480 * _e3479.y)) - (_e3484 * _e3479.x)) * _e449)) / _e454) + vec2<f32>(0.5f, 0.5f)) * _e470)), _e2240, _e2243), 0f);
                                                let _e3500 = (_e3495.xyz / vec3(max(_e3495.w, 0.001f)));
                                                phi_25082_ = (_e3366 + _e3500);
                                                phi_25081_ = (_e3368 + (_e3500 * _e3386));
                                                phi_25080_ = (_e3370 + _e3386);
                                                phi_25079_ = (_e3372 + 1i);
                                            }
                                        }
                                        let _e3507 = local_49;
                                        let _e3510 = local_50;
                                        let _e3512 = local_51;
                                        let _e3514 = local_52;
                                        let _e3517 = local_53;
                                        let _e3520 = local_54;
                                        phi_25157_ = (_e3347 + (_e3364 * select((_e3520 * 0.125f), (_e3517 / vec3<f32>(_e3510, _e3512, _e3514)), vec3((_e3507 > 0.5f)))));
                                        continue;
                                    }
                                    if _e1913 {
                                        let _e3526 = vec2(_e449);
                                        let _e3528 = ((_e474 / _e3526) + _e3355);
                                        let _e3529 = (_e1480 / _e3526);
                                        switch bitcast<i32>(0u) {
                                            default: {
                                                let _e3535 = max(abs((_e1494 / _e449)), 0.001f);
                                                let _e3536 = (_e3535 * 1.528665f);
                                                let _e3537 = vec2(_e3536);
                                                let _e3542 = clamp(((_e3537 - _e3529) / vec2((0.528665f * _e3535))), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                                                let _e3546 = (abs(_e3528) - _e3529);
                                                let _e3551 = vec2(mix(_e3536, _e3535, max(_e3542.x, _e3542.y)));
                                                let _e3552 = (_e3546 + _e3551);
                                                let _e3555 = max(vec2<f32>(0f, 0f), ((_e3546 + _e3537) / _e3537));
                                                let _e3556 = length(_e3555);
                                                let _e3559 = max(_e3555.x, _e3555.y);
                                                let _e3564 = select(clamp((min(_e3555.x, _e3555.y) / _e3559), 0f, 1f), 0f, (_e3559 == 0f));
                                                let _e3580 = ((_e3556 + 1f) - (1f / (1f - (((_e3564 * _e3564) * clamp(_e3556, 0f, 1f)) * ((((((((-0.926054f * _e3564) + 3.15601f) * _e3564) - 3.64122f) * _e3564) + 1.26803f) * _e3564) + 0.268531f)))));
                                                let _e3586 = ((length(max(vec2<f32>(0f, 0f), ((_e3555 * 1.528665f) - vec2<f32>(0.528665f, 0.528665f)))) * 0.654166f) + 0.345834f);
                                                let _e3588 = select(-1f, 1f, (_e3555.y > _e3555.x));
                                                let _e3602 = (min(max(_e3552.x, _e3552.y), 0f) + (_e3536 * (mix(mix(_e3580, _e3586, _e3542.x), mix(_e3580, _e3586, _e3542.y), clamp(((0.5f - _e3588) + (_e3588 * _e3564)), 0f, 1f)) - 1f)));
                                                let _e3603 = max(_e3552, vec2<f32>(0f, 0f));
                                                let _e3613 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e3552.x > _e3552.y))), normalize(_e3603), vec2(((_e3603.x + _e3603.y) > 0f)));
                                                let _e3616 = select((_e3613 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e3528 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e3613 <= vec2<f32>(0f, 0f)));
                                                let _e3620 = -(_e3602);
                                                let _e3625 = clamp((_e3620 / max((_e1917.w * _e1882), 0.001f)), 0f, 1f);
                                                let _e3639 = (_e3528 - (vec3<f32>(_e3602, _e3616.x, _e3616.y).yz * select(0f, ((_e1917.z * _e1882) * (1f - clamp(sqrt(clamp(((2f - _e3625) * _e3625), 0f, 1f)), 0f, 1f))), (_e3620 > 0f))));
                                                if (_e1917.x <= 0f) {
                                                    phi_25075_ = _e3639;
                                                    break;
                                                }
                                                let _e3645 = (abs(_e3639) - _e3529);
                                                let _e3646 = (_e3645 + _e3551);
                                                let _e3649 = max(vec2<f32>(0f, 0f), ((_e3645 + _e3537) / _e3537));
                                                let _e3650 = length(_e3649);
                                                let _e3653 = max(_e3649.x, _e3649.y);
                                                let _e3658 = select(clamp((min(_e3649.x, _e3649.y) / _e3653), 0f, 1f), 0f, (_e3653 == 0f));
                                                let _e3674 = ((_e3650 + 1f) - (1f / (1f - (((_e3658 * _e3658) * clamp(_e3650, 0f, 1f)) * ((((((((-0.926054f * _e3658) + 3.15601f) * _e3658) - 3.64122f) * _e3658) + 1.26803f) * _e3658) + 0.268531f)))));
                                                let _e3680 = ((length(max(vec2<f32>(0f, 0f), ((_e3649 * 1.528665f) - vec2<f32>(0.528665f, 0.528665f)))) * 0.654166f) + 0.345834f);
                                                let _e3682 = select(-1f, 1f, (_e3649.y > _e3649.x));
                                                let _e3696 = (min(max(_e3646.x, _e3646.y), 0f) + (_e3536 * (mix(mix(_e3674, _e3680, _e3542.x), mix(_e3674, _e3680, _e3542.y), clamp(((0.5f - _e3682) + (_e3682 * _e3658)), 0f, 1f)) - 1f)));
                                                let _e3697 = max(_e3646, vec2<f32>(0f, 0f));
                                                let _e3707 = select(select(vec2<f32>(0f, 1f), vec2<f32>(1f, 0f), vec2((_e3646.x > _e3646.y))), normalize(_e3697), vec2(((_e3697.x + _e3697.y) > 0f)));
                                                let _e3710 = select((_e3707 * select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e3639 >= vec2<f32>(0f, 0f)))), vec2<f32>(0f, 0f), (_e3707 <= vec2<f32>(0f, 0f)));
                                                let _e3714 = -(_e3696);
                                                if (_e3714 <= 0f) {
                                                    phi_25075_ = _e3639;
                                                    break;
                                                }
                                                let _e3735 = (1f - clamp((_e3714 / max(_e1917.y, 0.001f)), 0f, 1f));
                                                phi_25075_ = (_e3639 + (normalize((mix(vec3<f32>(_e3696, _e3710.x, _e3710.y).yz, normalize((vec2<f32>(_e3639.x, ((_e3639.y * _e3529.x) / max(_e3529.y, 0.001f))) + vec2<f32>(0.00001f, 0f))), vec2(select(0.5f, 0f, (_e1905 > 2.5f)))) + vec2<f32>(0.00001f, 0f))) * ((_e1917.x * _e1882) * (1f - sqrt(clamp((1f - (_e3735 * _e3735)), 0f, 1f))))));
                                                break;
                                            }
                                        }
                                        let _e3746 = phi_25075_;
                                        phi_25076_ = (_e3746 * _e449);
                                    } else {
                                        let _e3749 = local_8[_e3349];
                                        let _e3751 = local_10[_e3349];
                                        let _e3753 = (_e3749 / _e2753);
                                        let _e3755 = clamp((_e3751 * 0.33333334f), 0f, 29.999f);
                                        let _e3757 = clamp((_e3753 * 3f), 0f, 71.999f);
                                        let _e3758 = i32(_e3755);
                                        let _e3759 = i32(_e3757);
                                        let _e3765 = ((_e3758 * 73i) + _e3759);
                                        let _e3769 = global_7.member[_e3765];
                                        let _e3773 = global_7.member[(_e3765 + 1i)];
                                        let _e3774 = vec4((_e3757 - f32(_e3759)));
                                        let _e3778 = global_7.member[(_e3765 + 73i)];
                                        let _e3782 = global_7.member[(_e3765 + 74i)];
                                        let _e3785 = mix(mix(_e3769, _e3773, _e3774), mix(_e3778, _e3782, _e3774), vec4((_e3755 - f32(_e3758))));
                                        let _e3786 = clamp(_e3751, 0f, 89.999f);
                                        let _e3787 = i32(_e3786);
                                        let _e3791 = global_7.member[(2263i + _e3787)];
                                        let _e3796 = global_7.member[(_e3787 + 2264i)];
                                        let _e3801 = mix(_e3791.xy, _e3796.xy, vec2((_e3786 - f32(_e3787))));
                                        let _e3818 = select(((select(_e3785.xy, _e3785.zw, vec2(((_e3753 >= _e3801.x) && (_e3753 < _e3801.y)))) * clamp((1f - ((_e3753 - 24f) * 0.083333336f)), 0f, 1f)) * _e1882), vec2<f32>(0f, 0f), vec2((_e3749 < 0f)));
                                        let _e3820 = local_11[_e3349];
                                        let _e3825 = local_9[_e3349];
                                        phi_25076_ = (_e474 + (((_e3355 + (_e3820 * _e3818.y)) - (_e3825 * _e3818.x)) * _e449));
                                    }
                                    let _e3832 = phi_25076_;
                                    let _e3838 = textureSampleLevel(global_2, global_6, clamp((_e468 + (((_e3832 / _e454) + vec2<f32>(0.5f, 0.5f)) * _e470)), _e2240, _e2243), 0f);
                                    phi_25157_ = (_e3347 + (_e3364 * (_e3838.xyz / vec3(max(_e3838.w, 0.001f)))));
                                    continue;
                                } else {
                                    break;
                                }
                                continuing {
                                    let _e3847 = phi_25157_;
                                    phi_24437_ = _e3847;
                                    phi_24433_ = (_e3349 + 1i);
                                }
                            }
                            let _e3856 = local_55;
                            phi_24438_ = mix(_e3038, _e3856, vec3(clamp((1f - ((_e1809 / _e449) / max((14f * _e1911), 0.001f))), 0f, 1f)));
                        }
                        let _e3859 = phi_24438_;
                        let _e3861 = (_e1913 && (_e1905 < 2.5f));
                        phi_24439_ = _e3859;
                        if _e3861 {
                            phi_24439_ = clamp((vec3<f32>(dot(vec3<f32>(0.9785f, -0.07159f, -0.007145f), _e3859), dot(vec3<f32>(-0.02126f, 0.9287f, -0.00724f), _e3859), dot(vec3<f32>(-0.02132f, -0.07147f, 0.9927f), _e3859)) + vec3<f32>(0.09998f, 0.09998f, 0.09998f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                        }
                        let _e3869 = phi_24439_;
                        phi_24440_ = _e3869;
                        if _e3861 {
                            phi_24440_ = (_e3869 * mix(1f, 0.9702f, clamp((((_e1809 / _e449) - 0.3333f) * 3.0003002f), 0f, 1f)));
                        }
                        let _e3877 = phi_24440_;
                        let _e3881 = global.member.member_18[1u];
                        let _e3886 = global.member.member_21[2u];
                        phi_24532_ = _e3877;
                        phi_24530_ = _e3877;
                        if (((_e3881 > 0f) && (_e3886 > 0.5f)) && _e2711) {
                            let _e3890 = textureSampleLevel(global_4, global_6, _e2677, 0f);
                            let _e3895 = (_e3890.xyz / vec3(max(_e3890.w, 0.001f)));
                            let _e3899 = global.member.member_18[2u];
                            let _e3903 = global.member.member_20[0u];
                            let _e3904 = (_e2585 - 1f);
                            let _e3910 = global.member.member_20[1u];
                            let _e3912 = ((_e2585 * _e2585) - 1f);
                            let _e3918 = global.member.member_18[3u];
                            let _e3922 = global.member.member_20[2u];
                            let _e3928 = global.member.member_20[3u];
                            let _e3930 = ((_e3918 + (_e3922 * _e3904)) + (_e3928 * _e3912));
                            let _e3936 = local_56;
                            let _e3937 = select(1f, ((1f - _e2661.x) / max((1f - _e1825), 0.000001f)), _e3936);
                            let _e3938 = (((_e3899 + (_e3903 * _e3904)) + (_e3910 * _e3912)) * _e3937);
                            let _e3945 = (((_e3036 * _e3938) + (_e3034 * ((1f - _e3938) - _e3930))) + (_e3895 * _e3930));
                            let _e3949 = global.member.member_23[2u];
                            phi_24531_ = _e3945;
                            if (_e3949 > 0.5f) {
                                let _e3954 = global.member.member_23[0u];
                                let _e3958 = global.member.member_24[0u];
                                let _e3964 = global.member.member_24[1u];
                                let _e3970 = global.member.member_23[1u];
                                let _e3974 = global.member.member_24[2u];
                                let _e3980 = global.member.member_24[3u];
                                let _e3982 = ((_e3970 + (_e3974 * _e3904)) + (_e3980 * _e3912));
                                let _e3983 = (((_e3954 + (_e3958 * _e3904)) + (_e3964 * _e3912)) * _e3937);
                                phi_24531_ = (((vec3(dot(_e3945, vec3<f32>(0.2126f, 0.7152f, 0.0722f))) + ((_e3036 - vec3(dot(_e3036, vec3<f32>(0.2126f, 0.7152f, 0.0722f)))) * _e3983)) + ((_e3034 - vec3(dot(_e3034, vec3<f32>(0.2126f, 0.7152f, 0.0722f)))) * ((1f - _e3983) - _e3982))) + ((_e3895 - vec3(dot(_e3895, vec3<f32>(0.2126f, 0.7152f, 0.0722f)))) * _e3982));
                            }
                            let _e4004 = phi_24531_;
                            phi_24532_ = _e3945;
                            phi_24530_ = _e4004;
                        }
                        let _e4006 = phi_24532_;
                        let _e4008 = phi_24530_;
                        phi_24545_ = _e4006;
                        phi_24534_ = _e4008;
                        if (_e553 && (_e1488 < 0.999f)) {
                            let _e4011 = vec3(_e1488);
                            phi_24545_ = mix(_e3036, _e4006, _e4011);
                            phi_24534_ = mix(_e3036, _e4008, _e4011);
                        }
                        let _e4015 = phi_24545_;
                        let _e4017 = phi_24534_;
                        let _e4021 = global.member.member_10[2u];
                        let _e4025 = global.member.member_10[3u];
                        let _e4026 = dot(_e4017, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                        let _e4027 = vec3(_e4026);
                        let _e4028 = (_e4017 - _e4027);
                        let _e4033 = ((_e4027 + (_e4028 * mix(1f, _e4021, _e1814))) * mix(1f, _e4025, _e1814));
                        let _e4035 = smoothstep(0f, 0.05f, _e1813);
                        let _e4038 = clamp(_e1484.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                        let _e4043 = (_e1827 * clamp((1f - (_e1809 / (1.25f * _e449))), 0f, 1f));
                        let _e4047 = global.member.member_40[3u];
                        let _e4052 = global.member.member_40;
                        let _e4054 = select(_e1484, _e4052, vec4((_e534 && (_e4047 >= 0f))));
                        let _e4058 = clamp(_e4054.w, 0f, 1f);
                        let _e4062 = clamp(mix(_e4033, clamp(_e4054.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3((_e4058 * _e4035))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                        let _e4067 = global.member.member_41[4i][1u];
                        let _e4069 = (true && (_e4067 > 0.5f));
                        phi_24792_ = _e4062;
                        phi_24535_ = _e4062;
                        if _e4069 {
                            let _e4070 = dot(_e4033, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                            let _e4071 = (_e4070 * 15.9375f);
                            let _e4074 = clamp(i32(floor(_e4071)), 0i, 15i);
                            let _e4077 = (_e4074 / 4i);
                            let _e4081 = global.member.member_41[_e4077];
                            let _e4083 = (_e4074 - (_e4077 * 4i));
                            let _e4094 = (_e4074 + 1i);
                            let _e4095 = (_e4094 / 4i);
                            let _e4099 = global.member.member_41[_e4095];
                            let _e4101 = (_e4094 - (_e4095 * 4i));
                            let _e4121 = clamp(mix(_e4033, (vec3(mix(select(select(select(_e4081.w, _e4081.z, (_e4083 == 2i)), _e4081.y, (_e4083 == 1i)), _e4081.x, (_e4083 == 0i)), select(select(select(_e4099.w, _e4099.z, (_e4101 == 2i)), _e4099.y, (_e4101 == 1i)), _e4099.x, (_e4101 == 0i)), (_e4071 - f32(_e4074)))) + ((_e4033 - vec3(_e4070)) * (1f - _e4058))), vec3(_e4035)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                            phi_24792_ = _e4121;
                            phi_24535_ = select(_e4062, _e4121, vec3(_e534));
                        }
                        let _e4125 = phi_24792_;
                        let _e4127 = phi_24535_;
                        if _e1876 {
                            let _e4128 = (_e1809 / _e449);
                            let _e4132 = global.member.member_36[2u];
                            let _e4134 = max((_e4128 - 2f), 0f);
                            let _e4144 = global.member.member_36[3u];
                            let _e4158 = global.member.member_35[0u];
                            let _e4162 = global.member.member_35[1u];
                            let _e4172 = clamp((clamp((_e4127 + vec3(((((_e4132 * exp(-(_e4134))) * clamp(-(_e1482.y), 0f, 1f)) + ((_e4144 * exp((_e4134 * -0.625f))) * clamp(_e1482.y, 0f, 1f))) * _e4035))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)) - vec3((_e4158 * clamp((1f - (abs((_e1809 - (_e4162 * _e449))) / _e449)), 0f, 1f)))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                            if _e1912 {
                                let _e4175 = max((_e1480 / vec2(_e449)), vec2<f32>(1f, 1f));
                                let _e4190 = normalize((mix(_e1482, normalize((vec2<f32>((_e474.x / _e449), (((_e474.y / _e449) * _e4175.x) / _e4175.y)) + vec2<f32>(0.00001f, 0f))), vec2(select(0.5f, 0f, (_e1905 > 2.5f)))) + vec2<f32>(0.00001f, 0f)));
                                let _e4192 = clamp((1f - _e4128), 0f, 1f);
                                let _e4197 = (_e4192 * clamp(((dot(_e4190, vec2<f32>(0.70710677f, 0.70710677f)) + 0.9395f) * 0.5155968f), 0f, 1f));
                                let _e4214 = clamp(mix(_e4172, clamp((vec3<f32>(dot(vec3<f32>(1.2741f, -0.76f, -0.0766f), _e4172), dot(vec3<f32>(-0.2259f, 0.7401f, -0.0767f), _e4172), dot(vec3<f32>(-0.226f, -0.7598f, 1.4233f), _e4172)) + vec3<f32>(1.125f, 1.125f, 1.125f)), vec3<f32>(-0.75f, -0.75f, -0.75f), vec3<f32>(1f, 1f, 1f)), vec3(((_e4197 / (1f + (2f * (1f - _e4197)))) * _e1880))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                let _e4218 = global.member.member_42[3i];
                                let _e4225 = global.member.member_42[3i][3u];
                                let _e4230 = global.member.member_42[4i];
                                let _e4237 = global.member.member_42[4i][3u];
                                let _e4242 = global.member.member_42[5i];
                                let _e4249 = global.member.member_42[5i][3u];
                                phi_24554_ = clamp(mix(_e4214, clamp(vec3<f32>((dot(_e4218.xyz, _e4214) + _e4225), (dot(_e4230.xyz, _e4214) + _e4237), (dot(_e4242.xyz, _e4214) + _e4249)), vec3<f32>(-0.75f, -0.75f, -0.75f), vec3<f32>(1f, 1f, 1f)), vec3(((_e4192 * clamp(dot(_e4190, vec2<f32>(-0.70710677f, -0.70710677f)), 0f, 1f)) * _e1880))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                            } else {
                                let _e4259 = max((_e1480 / vec2(_e449)), vec2<f32>(1f, 1f));
                                let _e4271 = normalize((mix(_e1482, normalize((vec2<f32>((_e474.x / _e449), (((_e474.y / _e449) * _e4259.x) / _e4259.y)) + vec2<f32>(0.00001f, 0f))), vec2<f32>(0.5f, 0.5f)) + vec2<f32>(0.00001f, 0f)));
                                let _e4272 = (1f - _e4128);
                                phi_24554_ = clamp(mix(_e4172, clamp((vec3<f32>(dot(vec3<f32>(1.2741f, -0.76f, -0.0766f), _e4172), dot(vec3<f32>(-0.2259f, 0.7401f, -0.0767f), _e4172), dot(vec3<f32>(-0.226f, -0.7598f, 1.4233f), _e4172)) + vec3<f32>(1.125f, 1.125f, 1.125f)), vec3<f32>(-0.75f, -0.75f, -0.75f), vec3<f32>(1f, 1f, 1f)), vec3((clamp((mix(clamp((((_e4272 * _e449) / max((_e1889 + _e1887), 1f)) + 0.5f), 0f, 1f), clamp(_e4272, 0f, 1f), 0.8f) * (clamp(dot(_e4271, vec2<f32>(-0.70710677f, -0.70710677f)), 0f, 1f) + clamp(dot(_e4271, vec2<f32>(0.70710677f, 0.70710677f)), 0f, 1f))), 0f, 1f) * _e1880))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                            }
                            let _e4299 = phi_24554_;
                            phi_24553_ = _e4299;
                        } else {
                            phi_24555_ = _e4127;
                            if (_e1478.y <= 0f) {
                                phi_24555_ = mix(_e4127, vec3<f32>(1f, 1f, 1f), vec3(_e4043));
                            }
                            let _e4305 = phi_24555_;
                            phi_24553_ = _e4305;
                        }
                        let _e4307 = phi_24553_;
                        let _e4312 = max(_e4038.x, max(_e4038.y, _e4038.z));
                        let _e4315 = (_e4312 - min(_e4038.x, min(_e4038.y, _e4038.z)));
                        let _e4327 = select(_e4017, _e4015, vec3(_e534));
                        phi_24549_ = (clamp(mix(mix(_e4033, vec3(dot(_e4033, vec3<f32>(0.2126f, 0.7152f, 0.0722f))), vec3((_e4315 / max(_e4312, 0.0001f)))), vec3<f32>(1f, 1f, 1f), vec3((clamp(_e1484.w, 0f, 1f) * _e4035))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)) * _e4038);
                        if (_e1476.x > 0.5f) {
                            switch bitcast<i32>(0u) {
                                default: {
                                    let _e4332 = clamp((_e1476.x - 1f), 0f, 1f);
                                    let _e4334 = clamp(_e1476.y, 0f, 1f);
                                    let _e4337 = (_e4038 / vec3(max(_e4312, 0.000001f)));
                                    let _e4342 = min(_e4337.x, min(_e4337.y, _e4337.z));
                                    let _e4345 = (1f - _e4342);
                                    let _e4354 = dot(_e4327, mix(vec3<f32>(0.299f, 0.587f, 0.114f), vec3<f32>(0.2126f, 0.7152f, 0.0722f), vec3((_e4334 * (1f - _e4332)))));
                                    let _e4355 = vec4(_e4334);
                                    let _e4357 = vec4(_e4332);
                                    let _e4358 = mix(mix(vec4<f32>(237f, 15.9375f, 252.66667f, 1.9921875f), vec4<f32>(256.33276f, -2.655454f, 243.66667f, 2.65625f), _e4355), vec4<f32>(161f, 105.58594f, 243f, 13.9453125f), _e4357);
                                    let _e4360 = mix(mix(vec4<f32>(21f, 3.984375f, 0f, 0f), vec4<f32>(2.333333f, 5.3125f, -3.333333f, 10.625f), _e4355), vec4<f32>(2.371954f, 23.669596f, -17.700787f, 21.584646f), _e4357);
                                    let _e4361 = vec2(_e4334);
                                    let _e4363 = vec2(_e4332);
                                    let _e4364 = mix(mix(vec2<f32>(1.011808f, -0.000386914f), vec2<f32>(1.003768f, 0.000004516f), _e4361), vec2<f32>(1f, 0f), _e4363);
                                    let _e4366 = mix(mix(vec2<f32>(0.33801013f, -0.2908425f), vec2<f32>(0.07515285f, 0.007720448f), _e4361), vec2<f32>(2.7699318f, -3.2780938f), _e4363);
                                    if (_e4315 < 0.000001f) {
                                        let _e4368 = dot(_e4327, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                                        let _e4369 = vec3(_e4368);
                                        let _e4373 = clamp((_e4369 + ((_e4327 - _e4369) * 1.1190652f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                        let _e4374 = dot(_e4373, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                                        phi_24548_ = clamp((vec3(mix(((_e4360.x + (_e4360.y * _e4368)) * 0.003921569f), ((_e4358.z + (_e4358.w * _e4368)) * 0.003921569f), _e4312)) + ((_e4373 - vec3(_e4374)) * (_e1476.z + (_e1476.w * _e4374)))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                        break;
                                    }
                                    let _e4399 = (_e4358.x + (_e4358.y * _e4354));
                                    let _e4403 = (_e4360.z + (_e4360.w * _e4354));
                                    let _e4405 = mix(mix(vec4<f32>(202.12471f, 46.71446f, 36.00662f, -31.592268f), vec4<f32>(241.91786f, 31.09647f, -0.46667364f, 0.9134774f), _e4355), vec4<f32>(-21.960306f, 311.13388f, 180.62482f, -201.08601f), _e4357);
                                    let _e4409 = (_e4405.x + (_e4405.y * _e4354));
                                    let _e4433 = ((((_e4342 * _e4409) + (_e4345 * max(_e4403, 0f))) + (min(_e4403, 0f) * exp((_e4342 * -13.849127f)))) + ((mix(mix(0.1767505f, 1.0387119f, _e4334), 0.17997544f, _e4332) * (_e4399 - _e4409)) * clamp(((_e4342 - 0.8302825f) * 5.8921447f), 0f, 1f)));
                                    phi_24548_ = clamp((((vec3(_e4433) + (pow(clamp(((_e4337 - vec3(_e4342)) / vec3(max(_e4345, 0.000001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3(max(0.01f, ((_e4364.x + (_e4364.y * _e4354)) + (_e4342 * (_e4366.x + (_e4366.y * _e4354))))))) * ((_e4399 + (_e4342 * (_e4405.z + (_e4405.w * _e4354)))) - _e4433))) * _e4312) * vec3<f32>(0.003921569f, 0.003921569f, 0.003921569f)), vec3<f32>(0f, 0f, 0f), mix(vec3<f32>(1f, 1f, 1f), _e4038, vec3(_e4332)));
                                    break;
                                }
                            }
                            let _e4457 = phi_24548_;
                            phi_24549_ = mix(_e4327, _e4457, vec3(_e4035));
                        }
                        let _e4461 = phi_24549_;
                        let _e4462 = mix(_e4038, vec3<f32>(1f, 1f, 1f), vec3<f32>(0.6f, 0.6f, 0.6f));
                        let _e4464 = vec3(dot(_e4462, vec3<f32>(0.2126f, 0.7152f, 0.0722f)));
                        let _e4470 = (_e1478.y <= 0f);
                        phi_24550_ = _e4461;
                        if _e4470 {
                            phi_24550_ = mix(_e4461, clamp((_e4464 + ((_e4462 - _e4464) * 3.3f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3(_e4043));
                        }
                        let _e4474 = phi_24550_;
                        phi_24892_ = mix(_e4474, _e4307, vec3(clamp(_e1504, 0f, 1f)));
                        if _e553 {
                            let _e4481 = global.member.member_34[_e1510];
                            let _e4486 = global.member.member_34[_e1508];
                            let _e4489 = mix(_e4481.yz, _e4486.yz, vec2(_e1506));
                            let _e4497 = select(clamp(mix(_e4033, vec3(_e4489.x), vec3(_e4489.y)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), _e4125, vec3(_e4069));
                            phi_24803_ = _e4497;
                            if _e4470 {
                                phi_24803_ = mix(_e4497, vec3<f32>(1f, 1f, 1f), vec3(_e4043));
                            }
                            let _e4501 = phi_24803_;
                            phi_24796_ = 0i;
                            loop {
                                let _e4503 = phi_24796_;
                                if (_e4503 < _e521) {
                                    continue;
                                } else {
                                    break;
                                }
                                continuing {
                                    let _e4508 = global.member.member_27[_e4503];
                                    let _e4515 = global.member.member_28[_e4503][0u];
                                    let _e4521 = clamp((_e4515 * _e449), 0f, max(min(_e4508.z, _e4508.w), 0f));
                                    let _e4526 = ((abs((_e474 - _e4508.xy)) - _e4508.zw) + vec2(_e4521));
                                    local_16[_e4503] = ((min(max(_e4526.x, _e4526.y), 0f) + length(max(_e4526, vec2<f32>(0f, 0f)))) - _e4521);
                                    phi_24796_ = (_e4503 + 1i);
                                }
                            }
                            phi_25049_ = vec3<f32>(0f, 0f, 0f);
                            phi_24806_ = 0f;
                            phi_24799_ = vec3<f32>(1f, 1f, 1f);
                            phi_24798_ = _e4017;
                            phi_24797_ = 0i;
                            loop {
                                let _e4538 = phi_25049_;
                                let _e4540 = phi_24806_;
                                let _e4542 = phi_24799_;
                                let _e4544 = phi_24798_;
                                let _e4546 = phi_24797_;
                                local_58 = _e4544;
                                local_59 = _e4542;
                                local_92 = _e4544;
                                local_60 = _e4540;
                                local_61 = _e4540;
                                local_62 = _e4540;
                                if (_e4546 < _e521) {
                                    let _e4551 = global.member.member_29[_e4546];
                                    let _e4556 = global.member.member_32[_e4546][3u];
                                    let _e4558 = (1f - clamp(_e4556, 0f, 1f));
                                    if ((_e4551.w <= 0.001f) || (_e4558 <= 0.001f)) {
                                        phi_25289_ = _e4538;
                                        phi_25215_ = _e4540;
                                        phi_25206_ = _e4542;
                                        phi_25205_ = _e4544;
                                        continue;
                                    }
                                    let _e4564 = local_16[_e4546];
                                    phi_25039_ = 0f;
                                    phi_25038_ = 0i;
                                    loop {
                                        let _e4566 = phi_25039_;
                                        let _e4568 = phi_25038_;
                                        local_57 = _e4566;
                                        if (_e4568 < _e521) {
                                            let _e4575 = global.member.member_34[_e4568][0u];
                                            if ((_e4568 == _e4546) || (_e4575 < 0.01f)) {
                                                phi_25286_ = _e4566;
                                                continue;
                                            }
                                            let _e4581 = local_16[_e4568];
                                            phi_25286_ = max(_e4566, (1f - smoothstep((5f * _e449), (9f * _e449), (_e4564 + _e4581))));
                                            continue;
                                        } else {
                                            break;
                                        }
                                        continuing {
                                            let _e4587 = phi_25286_;
                                            phi_25039_ = _e4587;
                                            phi_25038_ = (_e4568 + 1i);
                                        }
                                    }
                                    let _e4598 = local_57;
                                    let _e4605 = global.member.member_34[_e4546][0u];
                                    let _e4608 = ((((1f - smoothstep((1.5f * _e449), (8.5f * _e449), _e4564)) * max((1f - smoothstep((-0.5f * _e449), (0.5f * _e449), _e4564)), _e4598)) * clamp(_e4605, 0f, 1f)) * _e4558);
                                    if (_e4608 <= 0f) {
                                        phi_25289_ = _e4538;
                                        phi_25215_ = _e4540;
                                        phi_25206_ = _e4542;
                                        phi_25205_ = _e4544;
                                        continue;
                                    }
                                    let _e4611 = clamp(_e4551.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                    let _e4618 = global.member.member_31[_e4546][0u];
                                    if (_e4618 > 0.5f) {
                                        let _e4623 = global.member.member_31[_e4546];
                                        switch bitcast<i32>(0u) {
                                            default: {
                                                let _e4627 = clamp((_e4623.x - 1f), 0f, 1f);
                                                let _e4629 = clamp(_e4623.y, 0f, 1f);
                                                let _e4634 = max(_e4611.x, max(_e4611.y, _e4611.z));
                                                let _e4637 = (_e4611 / vec3(max(_e4634, 0.000001f)));
                                                let _e4642 = min(_e4637.x, min(_e4637.y, _e4637.z));
                                                let _e4645 = (1f - _e4642);
                                                let _e4654 = dot(_e4017, mix(vec3<f32>(0.299f, 0.587f, 0.114f), vec3<f32>(0.2126f, 0.7152f, 0.0722f), vec3((_e4629 * (1f - _e4627)))));
                                                let _e4655 = vec4(_e4629);
                                                let _e4657 = vec4(_e4627);
                                                let _e4658 = mix(mix(vec4<f32>(237f, 15.9375f, 252.66667f, 1.9921875f), vec4<f32>(256.33276f, -2.655454f, 243.66667f, 2.65625f), _e4655), vec4<f32>(161f, 105.58594f, 243f, 13.9453125f), _e4657);
                                                let _e4660 = mix(mix(vec4<f32>(21f, 3.984375f, 0f, 0f), vec4<f32>(2.333333f, 5.3125f, -3.333333f, 10.625f), _e4655), vec4<f32>(2.371954f, 23.669596f, -17.700787f, 21.584646f), _e4657);
                                                let _e4661 = vec2(_e4629);
                                                let _e4663 = vec2(_e4627);
                                                let _e4664 = mix(mix(vec2<f32>(1.011808f, -0.000386914f), vec2<f32>(1.003768f, 0.000004516f), _e4661), vec2<f32>(1f, 0f), _e4663);
                                                let _e4666 = mix(mix(vec2<f32>(0.33801013f, -0.2908425f), vec2<f32>(0.07515285f, 0.007720448f), _e4661), vec2<f32>(2.7699318f, -3.2780938f), _e4663);
                                                if ((_e4634 - min(_e4611.x, min(_e4611.y, _e4611.z))) < 0.000001f) {
                                                    let _e4673 = clamp((_e4027 + (_e4028 * 1.1190652f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                                    let _e4674 = dot(_e4673, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                                                    phi_25041_ = clamp((vec3(mix(((_e4660.x + (_e4660.y * _e4026)) * 0.003921569f), ((_e4658.z + (_e4658.w * _e4026)) * 0.003921569f), _e4634)) + ((_e4673 - vec3(_e4674)) * (_e4623.z + (_e4623.w * _e4674)))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                                    break;
                                                }
                                                let _e4699 = (_e4658.x + (_e4658.y * _e4654));
                                                let _e4703 = (_e4660.z + (_e4660.w * _e4654));
                                                let _e4705 = mix(mix(vec4<f32>(202.12471f, 46.71446f, 36.00662f, -31.592268f), vec4<f32>(241.91786f, 31.09647f, -0.46667364f, 0.9134774f), _e4655), vec4<f32>(-21.960306f, 311.13388f, 180.62482f, -201.08601f), _e4657);
                                                let _e4709 = (_e4705.x + (_e4705.y * _e4654));
                                                let _e4733 = ((((_e4642 * _e4709) + (_e4645 * max(_e4703, 0f))) + (min(_e4703, 0f) * exp((_e4642 * -13.849127f)))) + ((mix(mix(0.1767505f, 1.0387119f, _e4629), 0.17997544f, _e4627) * (_e4699 - _e4709)) * clamp(((_e4642 - 0.8302825f) * 5.8921447f), 0f, 1f)));
                                                phi_25041_ = clamp((((vec3(_e4733) + (pow(clamp(((_e4637 - vec3(_e4642)) / vec3(max(_e4645, 0.000001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3(max(0.01f, ((_e4664.x + (_e4664.y * _e4654)) + (_e4642 * (_e4666.x + (_e4666.y * _e4654))))))) * ((_e4699 + (_e4642 * (_e4705.z + (_e4705.w * _e4654)))) - _e4733))) * _e4634) * vec3<f32>(0.003921569f, 0.003921569f, 0.003921569f)), vec3<f32>(0f, 0f, 0f), mix(vec3<f32>(1f, 1f, 1f), _e4611, vec3(_e4627)));
                                                break;
                                            }
                                        }
                                        let _e4757 = phi_25041_;
                                        phi_25045_ = mix(_e4017, _e4757, vec3(_e4035));
                                    } else {
                                        let _e4764 = max(_e4611.x, max(_e4611.y, _e4611.z));
                                        phi_25045_ = (clamp(mix(mix(_e4017, _e4027, vec3(((_e4764 - min(_e4611.x, min(_e4611.y, _e4611.z))) / max(_e4764, 0.0001f)))), vec3<f32>(1f, 1f, 1f), vec3((clamp(_e4551.w, 0f, 1f) * _e4035))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)) * _e4611);
                                    }
                                    let _e4777 = phi_25045_;
                                    phi_25055_ = _e4777;
                                    if (_e4540 > 0f) {
                                        let _e4791 = dot(select((_e4538 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e4538 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e4538 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                                        let _e4801 = max((pow(max(select((_e4777 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e4777 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e4777 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3<f32>(0.000001f, 0.000001f, 0.000001f)), vec3((1f + (0.277f * (1f - _e4791))))) * (0.473f + (0.741f * _e4791))), vec3<f32>(0f, 0f, 0f));
                                        let _e4809 = abs((_e4777 - _e4538));
                                        phi_25055_ = mix(_e4777, clamp(select((_e4801 * 12.92f), ((pow(_e4801, vec3<f32>(0.41666666f, 0.41666666f, 0.41666666f)) * 1.055f) - vec3<f32>(0.055f, 0.055f, 0.055f)), (_e4801 > vec3<f32>(0.0031308f, 0.0031308f, 0.0031308f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3((_e4540 * clamp((max(_e4809.x, max(_e4809.y, _e4809.z)) * 5f), 0f, 1f))));
                                    }
                                    let _e4822 = phi_25055_;
                                    let _e4823 = max(_e4540, _e4608);
                                    let _e4826 = mix(_e4544, _e4822, vec3((_e4608 / _e4823)));
                                    let _e4827 = mix(_e4611, vec3<f32>(1f, 1f, 1f), vec3<f32>(0.6f, 0.6f, 0.6f));
                                    let _e4829 = vec3(dot(_e4827, vec3<f32>(0.2126f, 0.7152f, 0.0722f)));
                                    phi_25289_ = _e4826;
                                    phi_25215_ = _e4823;
                                    phi_25206_ = clamp((_e4829 + ((_e4827 - _e4829) * 3.3f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                                    phi_25205_ = _e4826;
                                    continue;
                                } else {
                                    break;
                                }
                                continuing {
                                    let _e4835 = phi_25289_;
                                    let _e4837 = phi_25215_;
                                    let _e4839 = phi_25206_;
                                    let _e4841 = phi_25205_;
                                    phi_25049_ = _e4835;
                                    phi_24806_ = _e4837;
                                    phi_24799_ = _e4839;
                                    phi_24798_ = _e4841;
                                    phi_24797_ = (_e4546 + 1i);
                                }
                            }
                            let _e6898 = local_92;
                            phi_24804_ = _e6898;
                            if _e4470 {
                                let _e4845 = local_58;
                                let _e4847 = local_59;
                                phi_24804_ = mix(_e4845, _e4847, vec3(_e4043));
                            }
                            let _e4850 = phi_24804_;
                            let _e4852 = local_60;
                            let _e4854 = local_61;
                            let _e4856 = local_62;
                            phi_24892_ = mix(_e4501, _e4850, vec3<f32>(_e4852, _e4854, _e4856));
                        }
                        let _e4860 = phi_24892_;
                        phi_24898_ = _e1522;
                        phi_24891_ = _e4860;
                        if (true && (_e1770 > 0.5f)) {
                            let _e4863 = clamp(_e3034, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                            let _e4864 = dot(_e4863, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                            let _e4870 = global.member.member_37[1u];
                            let _e4874 = global.member.member_37[2u];
                            let _e4882 = global.member.member_37[3u];
                            let _e4884 = vec3((_e4870 + (_e4874 * _e4864)));
                            let _e4887 = vec3(_e1776);
                            let _e4888 = select(clamp((_e4884 + ((_e4863 - vec3(_e4864)) * _e4882)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), (_e4038 * select(0.985f, 1f, _e1772)), _e4887);
                            phi_24899_ = _e1522;
                            phi_24893_ = _e4888;
                            if _e1772 {
                                let _e4889 = (_e449 * 0.5f);
                                let _e4890 = (_e4889 - _e1519);
                                let _e4891 = (_e4889 + _e1519);
                                let _e4897 = select(_e4884, _e4038, _e4887);
                                phi_24899_ = max(_e1522, (1f - smoothstep(_e4890, _e4891, _e1512)));
                                phi_24893_ = mix(_e4888, clamp((vec3<f32>(0.050980393f, 0.050980393f, 0.050980393f) + ((_e4897 - vec3(dot(_e4897, vec3<f32>(0.2126f, 0.7152f, 0.0722f)))) * 1.6f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3((1f - smoothstep(_e4890, _e4891, _e1809))));
                            }
                            let _e4907 = phi_24899_;
                            let _e4909 = phi_24893_;
                            phi_24898_ = _e4907;
                            phi_24891_ = _e4909;
                        }
                        let _e4911 = phi_24898_;
                        let _e4913 = phi_24891_;
                        let _e4918 = global.member.member_34[_e1510][3u];
                        let _e4923 = global.member.member_34[_e1508][3u];
                        let _e4928 = global.member.member_13[1u];
                        let _e4929 = select(_e4928, mix(_e4918, _e4923, _e1506), _e553);
                        phi_24894_ = _e4913;
                        if (_e4929 != 0f) {
                            phi_24894_ = clamp((_e4913 + vec3(_e4929)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                        }
                        let _e4935 = phi_24894_;
                        let _e4939 = global.member.member_36[3u];
                        phi_24895_ = _e4935;
                        if (_e535 && (_e4939 > 0f)) {
                            let _e4942 = (_e1809 / _e449);
                            let _e4945 = global.member.member_36;
                            let _e4946 = _e4945.yz;
                            let _e4951 = select(dot(_e1482, normalize(_e4946)), 1f, (length(_e4946) < 0.001f));
                            let _e4967 = global.member.member_35;
                            let _e4976 = global.member.member_36[0u];
                            phi_24895_ = clamp((mix(_e4935, clamp(_e4967.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3((_e1881 * (smoothstep(-0.2f, 0.45f, _e4951) * (1f - smoothstep(0f, _e4939, _e4942)))))) + vec3((_e4976 * (smoothstep(0.05f, 0.55f, -(_e4951)) * exp(-(pow(((_e4942 - 0.5f) / (0.45f * _e4939)), 2f))))))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                        }
                        let _e4982 = phi_24895_;
                        if (_e1478.y > 0f) {
                            let _e4984 = dot(_e4982, vec3<f32>(0.2126f, 0.7152f, 0.0722f));
                            let _e4995 = (_e1809 / _e449);
                            let _e4998 = clamp(((_e1486 - 64f) * 0.007352941f), 0f, 1f);
                            let _e4999 = vec2(_e4998);
                            let _e5000 = mix(vec2<f32>(1.2104949f, -0.8419794f), vec2<f32>(1.212851f, -0.8514043f), _e4999);
                            let _e5001 = mix(vec2<f32>(0.5092996f, -1.0119694f), vec2<f32>(0.56829494f, -1.0572829f), _e4999);
                            let _e5033 = textureSampleLevel(global_2, global_6, clamp(_e430, _e2240, _e2243), 0f);
                            let _e5044 = mix((clamp((_e5033.xyz / vec3(max(_e5033.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)) * (1f - _e1766)), clamp((_e4982 + (((clamp((vec3((_e1478.x + (_e1478.y * _e4984))) + ((_e4982 - vec3(_e4984)) * _e1478.z)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)) - _e4982) * _e1827) * select(0f, (mix(1f, (sqrt((max(0f, (1f + ((2f * _e1482.x) * _e1482.y))) + 0.000001f)) * 0.9999995f), mix(0.93964124f, 0.021349596f, _e4998)) * max(0f, ((_e5000.x + (_e5000.y * _e4995)) + (((_e1889 + _e1887) - 1f) * (_e5001.x + (_e5001.y * _e4995)))))), (_e4995 < 1f)))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3((_e4911 * _e1885)));
                            phi_25098_ = vec4<f32>(_e5044.x, _e5044.y, _e5044.z, 1f);
                            break;
                        }
                        let _e5050 = ((_e4982 * _e4911) * _e1885);
                        phi_25098_ = vec4<f32>(_e5050.x, _e5050.y, _e5050.z, (_e4911 * _e1885));
                        break;
                    }
                }
                let _e5057 = phi_25098_;
                phi_25099_ = _e5057;
                break;
            }
            let _e5060 = global.member.member_2;
            let _e5061 = clamp(_e5060, 0f, 2f);
            let _e5062 = clamp(_e5061, 0f, 1f);
            let _e5066 = global.member.member_7[0u];
            let _e5067 = clamp(_e5066, 0f, 1f);
            let _e5071 = global.member.member_7[1u];
            let _e5076 = global.member.member_7[2u];
            let _e5077 = clamp(_e5076, 0f, 1f);
            let _e5081 = global.member.member_7[3u];
            let _e5082 = clamp(_e5081, 0f, 1f);
            let _e5086 = global.member.member_8[0u];
            let _e5091 = global.member.member_8[1u];
            let _e5096 = global.member.member_8[2u];
            let _e5097 = clamp(_e5096, 0f, 40f);
            let _e5099 = u32(clamp(_e436, 0f, 5f));
            let _e5100 = (_e5099 == 5u);
            phi_23711_ = clamp(_e5091, 0f, 20f);
            if _e5100 {
                phi_23711_ = clamp(_e5091, 0f, 40f);
            }
            let _e5103 = phi_23711_;
            let _e5107 = global.member.member_9[1u];
            let _e5113 = global.member.member_9[2u];
            let _e5117 = global.member.member_9[3u];
            let _e5122 = global.member.member_10[0u];
            let _e5125 = u32(clamp(round(_e5122), 0f, 5f));
            let _e5129 = global.member.member_10[1u];
            let _e5130 = (_e5125 == 5u);
            let _e5136 = global.member.member_11[0u];
            let _e5141 = global.member.member_11[1u];
            let _e5146 = global.member.member_11[2u];
            let _e5151 = global.member.member_11[3u];
            let _e5152 = clamp(_e5151, 0.35f, 1.6f);
            let _e5155 = global.member.member_4;
            let _e5156 = max(_e5155, 0.1f);
            let _e5157 = (_e5103 * _e5156);
            let _e5161 = global.member.member_3;
            let _e5163 = max((_e5161 * _e5156), vec2<f32>(2f, 2f));
            let _e5164 = (_e5163 * 0.5f);
            let _e5168 = max(min(_e5164.x, _e5164.y), 1f);
            let _e5171 = global.member.member_1;
            let _e5173 = clamp((_e5171 * _e5156), 0f, _e5168);
            let _e5176 = global.member.member_12;
            let _e5177 = _e5176.xy;
            let _e5179 = max(_e5176.zw, vec2<f32>(0.0001f, 0.0001f));
            let _e5181 = ((_e430 - _e5177) / _e5179);
            let _e5183 = ((_e5181 - vec2<f32>(0.5f, 0.5f)) * _e5163);
            let _e5186 = global.member.member_38;
            let _e5189 = clamp((_e5186 * _e5156), vec4<f32>(0f, 0f, 0f, 0f), vec4(_e5168));
            let _e5193 = global.member.member_39[0u];
            let _e5212 = (_e5183.y > 0f);
            let _e5216 = select(_e5173, select(select(_e5189.x, _e5189.w, _e5212), select(_e5189.y, _e5189.z, _e5212), (_e5183.x > 0f)), ((_e5193 < 0.5f) && (((abs((_e5189.x - _e5189.y)) + abs((_e5189.y - _e5189.z))) + abs((_e5189.z - _e5189.w))) > 0.01f)));
            let _e5220 = ((abs(_e5183) - _e5164) + vec2(_e5216));
            let _e5225 = max(_e5220, vec2<f32>(0f, 0f));
            let _e5228 = ((min(max(_e5220.x, _e5220.y), 0f) + length(_e5225)) - _e5216);
            let _e5229 = dpdxFine(_e5228);
            let _e5231 = dpdyFine(_e5228);
            let _e5235 = max(((abs(_e5229) + abs(_e5231)) * 0.5f), 0.5f);
            let _e5238 = (1f - smoothstep(-(_e5235), _e5235, _e5228));
            if (_e5238 < 0.001f) {
                discard;
            }
            let _e5241 = max(-(_e5228), 0f);
            switch bitcast<i32>(0u) {
                default: {
                    let _e5244 = select(vec2<f32>(-1f, -1f), vec2<f32>(1f, 1f), (_e5183 >= vec2<f32>(0f, 0f)));
                    if (dot(_e5225, _e5225) > 0.00000001f) {
                        phi_23712_ = (normalize(_e5225) * _e5244);
                        break;
                    }
                    phi_23712_ = select(vec2<f32>(0f, _e5244.y), vec2<f32>(_e5244.x, 0f), vec2((_e5220.x > _e5220.y)));
                    break;
                }
            }
            let _e5257 = phi_23712_;
            let _e5259 = (2f * _e5156);
            let _e5260 = min(_e5259, _e5168);
            let _e5261 = clamp((_e5168 * clamp(_e5107, 0.04f, select(0.45f, 1f, _e5100))), _e5260, _e5168);
            let _e5263 = (4f * _e5156);
            let _e5278 = min(_e5163.x, _e5163.y);
            let _e5279 = smoothstep((96f * _e5156), (160f * _e5156), _e5278);
            let _e5280 = ((2f * abs((_e5257.x * _e5257.y))) * _e5279);
            phi_23713_ = _e5261;
            if _e5100 {
                phi_23713_ = min(_e5168, (_e5261 * (1f + (0.08f * _e5280))));
            }
            let _e5286 = phi_23713_;
            let _e5288 = clamp((_e5168 * clamp(_e5129, 0.04f, select(0.45f, 1f, _e5130))), _e5260, _e5168);
            let _e5290 = clamp((_e5241 / _e5286), 0f, 1f);
            let _e5292 = clamp((_e5241 / _e5288), 0f, 1f);
            switch bitcast<i32>(0u) {
                default: {
                    let _e5294 = clamp(_e5290, 0f, 1f);
                    let _e5295 = (_e5099 == 0u);
                    local_63 = _e5295;
                    local_65 = _e5295;
                    if _e5295 {
                        phi_23716_ = 0f;
                        phi_23715_ = 0f;
                        break;
                    }
                    if ((_e5099 == 1u) || _e5100) {
                        let _e5299 = (1f - clamp(_e5294, 0f, 1f));
                        let _e5303 = sqrt(max((1f - (_e5299 * _e5299)), 0f));
                        phi_23716_ = _e5303;
                        phi_23715_ = ((_e5299 / max(_e5303, 0.00001f)) * 1.08f);
                        break;
                    }
                    if (_e5099 == 3u) {
                        let _e5309 = (1f - clamp(_e5294, 0f, 1f));
                        let _e5311 = ((_e5309 * _e5309) * _e5309);
                        let _e5314 = max((1f - (_e5311 * _e5309)), 0.000001f);
                        phi_23716_ = (1f - pow(_e5314, 0.25f));
                        phi_23715_ = -((_e5311 / pow(_e5314, 0.75f)));
                        break;
                    }
                    if (_e5099 == 4u) {
                        let _e5322 = (1f - clamp(_e5294, 0f, 1f));
                        let _e5323 = (_e5322 * _e5322);
                        let _e5326 = sqrt(max((1f - _e5323), 0f));
                        let _e5327 = (_e5326 * 1.06f);
                        let _e5328 = (_e5323 * _e5322);
                        let _e5331 = max((1f - (_e5328 * _e5322)), 0.000001f);
                        let _e5334 = ((1f - pow(_e5331, 0.25f)) * 1.18f);
                        let _e5335 = smoothstep(0.18f, 0.68f, _e5294);
                        let _e5338 = clamp(((_e5294 - 0.18f) * 2f), 0f, 1f);
                        phi_23716_ = mix(_e5327, _e5334, _e5335);
                        phi_23715_ = (mix(((_e5322 / max(_e5326, 0.00001f)) * 1.06f), ((_e5328 / pow(_e5331, 0.75f)) * -1.18f), _e5335) + ((_e5334 - _e5327) * (((6f * _e5338) * (1f - _e5338)) * 2f)));
                        break;
                    }
                    let _e5355 = (1f - clamp(_e5294, 0f, 1f));
                    let _e5357 = ((_e5355 * _e5355) * _e5355);
                    let _e5360 = max((1f - (_e5357 * _e5355)), 0.000001f);
                    phi_23716_ = pow(_e5360, 0.25f);
                    phi_23715_ = (_e5357 / pow(_e5360, 0.75f));
                    break;
                }
            }
            let _e5365 = phi_23716_;
            let _e5367 = phi_23715_;
            switch bitcast<i32>(0u) {
                default: {
                    let _e5369 = clamp(_e5292, 0f, 1f);
                    let _e5370 = (_e5125 == 0u);
                    local_64 = _e5370;
                    local_66 = _e5370;
                    if _e5370 {
                        phi_23719_ = 0f;
                        phi_23718_ = 0f;
                        phi_23717_ = 0f;
                        break;
                    }
                    if ((_e5125 == 1u) || _e5130) {
                        let _e5374 = (1f - clamp(_e5369, 0f, 1f));
                        let _e5378 = sqrt(max((1f - (_e5374 * _e5374)), 0f));
                        phi_23719_ = _e5378;
                        phi_23718_ = ((_e5374 / max(_e5378, 0.00001f)) * 1.08f);
                        phi_23717_ = 0.18f;
                        break;
                    }
                    if (_e5125 == 3u) {
                        let _e5384 = (1f - clamp(_e5369, 0f, 1f));
                        let _e5386 = ((_e5384 * _e5384) * _e5384);
                        let _e5389 = max((1f - (_e5386 * _e5384)), 0.000001f);
                        phi_23719_ = (1f - pow(_e5389, 0.25f));
                        phi_23718_ = -((_e5386 / pow(_e5389, 0.75f)));
                        phi_23717_ = -0.42f;
                        break;
                    }
                    if (_e5125 == 4u) {
                        let _e5397 = (1f - clamp(_e5369, 0f, 1f));
                        let _e5398 = (_e5397 * _e5397);
                        let _e5401 = sqrt(max((1f - _e5398), 0f));
                        let _e5402 = (_e5401 * 1.06f);
                        let _e5403 = (_e5398 * _e5397);
                        let _e5406 = max((1f - (_e5403 * _e5397)), 0.000001f);
                        let _e5409 = ((1f - pow(_e5406, 0.25f)) * 1.18f);
                        let _e5410 = smoothstep(0.18f, 0.68f, _e5369);
                        let _e5413 = clamp(((_e5369 - 0.18f) * 2f), 0f, 1f);
                        phi_23719_ = mix(_e5402, _e5409, _e5410);
                        phi_23718_ = (mix(((_e5397 / max(_e5401, 0.00001f)) * 1.06f), ((_e5403 / pow(_e5406, 0.75f)) * -1.18f), _e5410) + ((_e5409 - _e5402) * (((6f * _e5413) * (1f - _e5413)) * 2f)));
                        phi_23717_ = -0.42f;
                        break;
                    }
                    let _e5430 = (1f - clamp(_e5369, 0f, 1f));
                    let _e5432 = ((_e5430 * _e5430) * _e5430);
                    let _e5435 = max((1f - (_e5432 * _e5430)), 0.000001f);
                    phi_23719_ = pow(_e5435, 0.25f);
                    phi_23718_ = (_e5432 / pow(_e5435, 0.75f));
                    phi_23717_ = 0.05f;
                    break;
                }
            }
            let _e5440 = phi_23719_;
            let _e5442 = phi_23718_;
            let _e5444 = phi_23717_;
            let _e5445 = (1f - _e5290);
            let _e5446 = pow(_e5445, 2.3f);
            let _e5447 = (1f - _e5292);
            let _e5448 = pow(_e5447, 2.1f);
            let _e5452 = (20f * _e5156);
            let _e5455 = local_63;
            let _e5462 = local_64;
            let _e5477 = (0.5f * _e5156);
            let _e5478 = max((((_e5157 + (select(min((_e5286 * (0.52f + (0.48f * _e5365))), _e5452), 0f, _e5455) * (0.38f + (_e5446 * 0.62f)))) + (select(min((_e5288 * (0.38f + (0.58f * _e5440))), _e5452), 0f, _e5462) * (0.24f + (_e5448 * 0.76f)))) + ((_e5097 * _e5156) * 0.78f)), _e5477);
            let _e5480 = (0.52f + (_e5097 * 0.01f));
            let _e5502 = max(_e5168, 0.001f);
            let _e5504 = clamp((_e5241 / _e5502), 0f, 1f);
            let _e5505 = mix(1.15f, 3.75f, clamp(((_e5152 - 0.35f) * 0.8f), 0f, 1f));
            let _e5507 = clamp((1f - _e5504), 0f, 1f);
            let _e5508 = pow(_e5507, _e5505);
            let _e5509 = (1f - _e5508);
            switch bitcast<i32>(0u) {
                default: {
                    let _e5511 = clamp(_e5509, 0f, 1f);
                    let _e5513 = local_65;
                    local_67 = _e5511;
                    local_68 = _e5511;
                    local_69 = _e5511;
                    local_70 = _e5511;
                    local_71 = _e5511;
                    local_72 = _e5511;
                    if _e5513 {
                        phi_23724_ = 0f;
                        phi_23723_ = 0f;
                        break;
                    }
                    if ((_e5099 == 1u) || _e5100) {
                        let _e5517 = (1f - clamp(_e5511, 0f, 1f));
                        let _e5521 = sqrt(max((1f - (_e5517 * _e5517)), 0f));
                        phi_23724_ = _e5521;
                        phi_23723_ = ((_e5517 / max(_e5521, 0.00001f)) * 1.08f);
                        break;
                    }
                    if (_e5099 == 3u) {
                        let _e5527 = (1f - clamp(_e5511, 0f, 1f));
                        let _e5529 = ((_e5527 * _e5527) * _e5527);
                        let _e5532 = max((1f - (_e5529 * _e5527)), 0.000001f);
                        phi_23724_ = (1f - pow(_e5532, 0.25f));
                        phi_23723_ = -((_e5529 / pow(_e5532, 0.75f)));
                        break;
                    }
                    if (_e5099 == 4u) {
                        let _e5540 = (1f - clamp(_e5511, 0f, 1f));
                        let _e5541 = (_e5540 * _e5540);
                        let _e5544 = sqrt(max((1f - _e5541), 0f));
                        let _e5545 = (_e5544 * 1.06f);
                        let _e5546 = (_e5541 * _e5540);
                        let _e5549 = max((1f - (_e5546 * _e5540)), 0.000001f);
                        let _e5552 = ((1f - pow(_e5549, 0.25f)) * 1.18f);
                        let _e5553 = smoothstep(0.18f, 0.68f, _e5511);
                        let _e5556 = clamp(((_e5511 - 0.18f) * 2f), 0f, 1f);
                        phi_23724_ = mix(_e5545, _e5552, _e5553);
                        phi_23723_ = (mix(((_e5540 / max(_e5544, 0.00001f)) * 1.06f), ((_e5546 / pow(_e5549, 0.75f)) * -1.18f), _e5553) + ((_e5552 - _e5545) * (((6f * _e5556) * (1f - _e5556)) * 2f)));
                        break;
                    }
                    let _e5573 = (1f - clamp(_e5511, 0f, 1f));
                    let _e5575 = ((_e5573 * _e5573) * _e5573);
                    let _e5578 = max((1f - (_e5575 * _e5573)), 0.000001f);
                    phi_23724_ = pow(_e5578, 0.25f);
                    phi_23723_ = (_e5575 / pow(_e5578, 0.75f));
                    break;
                }
            }
            let _e5583 = phi_23724_;
            let _e5585 = phi_23723_;
            switch bitcast<i32>(0u) {
                default: {
                    let _e5588 = local_66;
                    if _e5588 {
                        phi_23727_ = 0f;
                        phi_23726_ = 0f;
                        break;
                    }
                    if ((_e5125 == 1u) || _e5130) {
                        let _e5592 = local_67;
                        let _e5594 = (1f - clamp(_e5592, 0f, 1f));
                        let _e5598 = sqrt(max((1f - (_e5594 * _e5594)), 0f));
                        phi_23727_ = _e5598;
                        phi_23726_ = ((_e5594 / max(_e5598, 0.00001f)) * 1.08f);
                        break;
                    }
                    if (_e5125 == 3u) {
                        let _e5604 = local_68;
                        let _e5606 = (1f - clamp(_e5604, 0f, 1f));
                        let _e5608 = ((_e5606 * _e5606) * _e5606);
                        let _e5611 = max((1f - (_e5608 * _e5606)), 0.000001f);
                        phi_23727_ = (1f - pow(_e5611, 0.25f));
                        phi_23726_ = -((_e5608 / pow(_e5611, 0.75f)));
                        break;
                    }
                    if (_e5125 == 4u) {
                        let _e5619 = local_69;
                        let _e5621 = (1f - clamp(_e5619, 0f, 1f));
                        let _e5622 = (_e5621 * _e5621);
                        let _e5625 = sqrt(max((1f - _e5622), 0f));
                        let _e5626 = (_e5625 * 1.06f);
                        let _e5627 = (_e5622 * _e5621);
                        let _e5630 = max((1f - (_e5627 * _e5621)), 0.000001f);
                        let _e5633 = ((1f - pow(_e5630, 0.25f)) * 1.18f);
                        let _e5635 = local_70;
                        let _e5636 = smoothstep(0.18f, 0.68f, _e5635);
                        let _e5638 = local_71;
                        let _e5641 = clamp(((_e5638 - 0.18f) * 2f), 0f, 1f);
                        phi_23727_ = mix(_e5626, _e5633, _e5636);
                        phi_23726_ = (mix(((_e5621 / max(_e5625, 0.00001f)) * 1.06f), ((_e5627 / pow(_e5630, 0.75f)) * -1.18f), _e5636) + ((_e5633 - _e5626) * (((6f * _e5641) * (1f - _e5641)) * 2f)));
                        break;
                    }
                    let _e5658 = local_72;
                    let _e5660 = (1f - clamp(_e5658, 0f, 1f));
                    let _e5662 = ((_e5660 * _e5660) * _e5660);
                    let _e5665 = max((1f - (_e5662 * _e5660)), 0.000001f);
                    phi_23727_ = pow(_e5665, 0.25f);
                    phi_23726_ = (_e5662 / pow(_e5665, 0.75f));
                    break;
                }
            }
            let _e5670 = phi_23727_;
            let _e5672 = phi_23726_;
            let _e5683 = (select(_e5585, 0f, _e5100) + (_e5672 * 0.55f));
            let _e5702 = pow(clamp((1f - exp(((_e5508 - 1f) * (0.8f + (max(clamp(((clamp(_e5136, 0.1f, 1.5f) - 0.1f) * 0.71428573f), 0f, 1f), 0.02f) * 4.2f))))), 0f, 1f), mix(0.78f, 2.4f, clamp(((clamp(_e5141, 0.4f, 6f) - 0.4f) * 0.17857143f), 0f, 1f)));
            let _e5714 = (_e5183 / max((_e5164 - vec2((_e5173 * 0.35f))), vec2<f32>(1f, 1f)));
            let _e5723 = normalize(mix(_e5257, normalize(select(vec2<f32>(0f, -1f), _e5714, vec2((dot(_e5714, _e5714) > 0.000001f)))), vec2(smoothstep(0.1f, 0.92f, _e5509))));
            let _e5734 = (((-(_e5723) * (((_e5683 * _e5480) * ((_e5505 * pow(_e5507, max((_e5505 - 1f), 0f))) / _e5502)) * _e5156)) * (0.18f + ((0.82f * pow(clamp(_e5504, 0f, 1f), 0.55f)) * (0.28f + (0.72f * _e5702))))) + ((_e5257 * (((_e5367 * _e5480) * (0.3f + (0.7f * _e5445))) + (((_e5442 * _e5480) * ((0.18f + (0.38f * _e5077)) + (clamp((abs(_e5444) + (abs(_e5440) * 0.26f)), 0f, 1.4f) * 0.22f))) * (0.25f + (0.75f * _e5447))))) * ((0.16f + (0.34f * _e5446)) + (0.1f * _e5448))));
            let _e5738 = normalize(vec3<f32>(_e5734.x, _e5734.y, 1f));
            let _e5740 = (_e5367 + (_e5442 * 0.55f));
            let _e5742 = (_e5365 + (_e5440 * 0.55f));
            let _e5745 = pow((_e5278 / max(_e5163.x, _e5163.y)), 6f);
            let _e5754 = global.member.member_5;
            let _e5755 = (_e5754 > 0.5f);
            let _e5759 = global.member.member_6[3u];
            let _e5761 = (_e5755 && (_e5759 > 0.5f));
            let _e5770 = (pow(clamp((_e5173 / _e5168), 0f, 1f), 8f) * exp((max(((_e5278 / _e5156) - 64f), 0f) * -0.05f)));
            let _e5784 = (select(mix(_e5286, _e5168, _e5509), _e5286, _e5100) * _e5152);
            let _e5788 = clamp(((select(mix(_e5740, _e5683, _e5509), (_e5740 * pow(max(_e5445, 0.00001f), (0.4f * _e5745))), _e5100) * _e5478) / max(_e5784, 0.0001f)), -10000f, 10000f);
            let _e5791 = inverseSqrt((1f + (_e5788 * _e5788)));
            let _e5792 = (_e5788 * _e5791);
            let _e5793 = (_e5792 * 0.691085f);
            let _e5797 = sqrt(max((1f - (_e5793 * _e5793)), 0.000001f));
            let _e5806 = (select(mix(_e5742, (select(_e5583, 1f, _e5100) + (_e5670 * 0.55f)), _e5509), mix(mix(((0.25f + (0.1f * _e5279)) * clamp((_e5103 / max((_e5286 / _e5156), 0.0001f)), 0f, 1f)), 0.75f, _e5745), 1f, _e5742), _e5100) * _e5478);
            let _e5807 = (_e5806 * (((_e5792 * _e5797) - (_e5791 * _e5793)) / max(((_e5791 * _e5797) + (_e5792 * _e5793)), 0.0001f)));
            let _e5808 = (_e5792 * 0.6896551f);
            let _e5812 = sqrt(max((1f - (_e5808 * _e5808)), 0.000001f));
            let _e5821 = (_e5806 * (((_e5792 * _e5812) - (_e5791 * _e5808)) / max(((_e5791 * _e5812) + (_e5792 * _e5808)), 0.0001f)));
            let _e5822 = (_e5792 * 0.6877579f);
            let _e5826 = sqrt(max((1f - (_e5822 * _e5822)), 0.000001f));
            let _e5835 = (_e5806 * (((_e5792 * _e5826) - (_e5791 * _e5822)) / max(((_e5791 * _e5826) + (_e5792 * _e5822)), 0.0001f)));
            phi_23744_ = _e5835;
            phi_23743_ = _e5821;
            phi_23742_ = _e5807;
            if (_e5100 && _e5761) {
                let _e5837 = max(_e5784, _e5156);
                let _e5839 = clamp((_e5241 / _e5837), 0f, 1f);
                let _e5847 = ((_e5157 * pow((1f - _e5839), 2f)) * inverseSqrt(max(_e5839, min(1f, (_e5477 / _e5837)))));
                phi_23744_ = mix(_e5835, (_e5847 * 1.008889f), _e5770);
                phi_23743_ = mix(_e5821, _e5847, _e5770);
                phi_23742_ = mix(_e5807, (_e5847 * 0.9933334f), _e5770);
            }
            let _e5854 = phi_23744_;
            let _e5856 = phi_23743_;
            let _e5858 = phi_23742_;
            let _e5859 = mix(clamp(_e5146, 0.2f, 4f), 1f, _e5509);
            let _e5866 = mix(1f, select((0.15f + (0.85f * _e5702)), 1f, _e5100), _e5509);
            let _e5872 = ((select(_e5077, 1f, _e5100) * clamp(_e5086, 0f, 3f)) * _e5062);
            let _e5873 = (6f * _e5156);
            let _e5875 = (1f - smoothstep(_e5259, _e5873, _e5241));
            let _e5882 = clamp(((_e5077 - 0.8f) * 5f), 0f, 1f);
            let _e5883 = (clamp(((_e5759 - 0.08f) * 8.333334f), 0f, 1f) * _e5882);
            let _e5884 = (_e5100 && _e5755);
            phi_23745_ = _e5872;
            if _e5884 {
                phi_23745_ = (_e5872 * (1f + ((0.3f * (_e5279 * _e5875)) * _e5883)));
            }
            let _e5890 = phi_23745_;
            let _e5891 = (_e5890 * (1f + min((_e5097 * 0.085f), 2.6f)));
            let _e5892 = (((_e5858 * _e5859) * _e5866) * _e5891);
            let _e5893 = (((_e5856 * _e5859) * _e5866) * _e5891);
            let _e5894 = (((_e5854 * _e5859) * _e5866) * _e5891);
            phi_23763_ = _e5894;
            phi_23761_ = _e5893;
            phi_23759_ = _e5892;
            if _e5100 {
                let _e5898 = smoothstep(vec2<f32>(0f, 0f), vec2(max((_e5216 * 0.25f), _e5156)), _e5220);
                phi_26030_ = _e5898;
                if ((_e5164.x - _e5216) < _e5156) {
                    phi_26030_ = vec2<f32>(1f, _e5898.y);
                }
                let _e5905 = phi_26030_;
                phi_26031_ = _e5905;
                if ((_e5164.y - _e5216) < _e5156) {
                    phi_26031_ = vec2<f32>(_e5905.x, 1f);
                }
                let _e5912 = phi_26031_;
                let _e5918 = (1f - smoothstep(_e5873, (12f * _e5156), _e5241));
                let _e5926 = (1f + ((min((_e5286 / max(_e5216, _e5263)), 1f) * (_e5912.x * _e5912.y)) * select(_e5918, mix(_e5918, _e5290, _e5770), _e5761)));
                let _e5927 = (_e5892 * _e5926);
                let _e5928 = (_e5893 * _e5926);
                let _e5929 = (_e5894 * _e5926);
                phi_23764_ = _e5929;
                phi_23762_ = _e5928;
                phi_23760_ = _e5927;
                if _e5761 {
                    let _e5930 = (2f * _e5168);
                    phi_23764_ = min(_e5929, _e5930);
                    phi_23762_ = min(_e5928, _e5930);
                    phi_23760_ = min(_e5927, _e5930);
                }
                let _e5935 = phi_23764_;
                let _e5937 = phi_23762_;
                let _e5939 = phi_23760_;
                phi_23763_ = _e5935;
                phi_23761_ = _e5937;
                phi_23759_ = _e5939;
            }
            let _e5941 = phi_23763_;
            let _e5943 = phi_23761_;
            let _e5945 = phi_23759_;
            let _e5948 = select(_e5723, -(_e5257), vec2(_e5100));
            let _e5952 = global.member.member;
            let _e5968 = (_e5177 + (_e5179 * 0.5f));
            let _e5972 = (_e5968 + ((_e430 - _e5968) * (1f - clamp((((clamp(_e5117, -1f, 2f) * _e5062) * _e5077) * (0.1f + (0.26f * _e5702))), -0.55f, 0.75f))));
            let _e5975 = global.member.member_16;
            let _e5976 = _e5975.xy;
            let _e5977 = (_e5952 * 0.5f);
            let _e5978 = (_e5976 + _e5977);
            let _e5979 = _e5975.zw;
            let _e5981 = max((_e5979 - _e5977), _e5978);
            let _e5983 = clamp((_e5972 + clamp(((_e5948 * _e5945) * _e5952), vec2<f32>(-0.45f, -0.45f), vec2<f32>(0.45f, 0.45f))), _e5978, _e5981);
            let _e5985 = clamp((_e5972 + clamp(((_e5948 * _e5943) * _e5952), vec2<f32>(-0.45f, -0.45f), vec2<f32>(0.45f, 0.45f))), _e5978, _e5981);
            let _e5987 = clamp((_e5972 + clamp(((_e5948 * _e5941) * _e5952), vec2<f32>(-0.45f, -0.45f), vec2<f32>(0.45f, 0.45f))), _e5978, _e5981);
            let _e5988 = (8f * _e5156);
            phi_23770_ = _e5082;
            if _e5884 {
                phi_23770_ = clamp((clamp((_e5082 + (0.2f * (((_e5280 * _e5883) * _e5062) * (1f - smoothstep(_e5988, _e5452, _e5241))))), 0f, 1f) + (0.3f * (((clamp(((_e5261 - max((_e5173 * 0.5075f), _e5263)) / (3.5f * _e5156)), 0f, 1f) * _e5882) * _e5062) * _e5875))), 0f, 1f);
            }
            let _e6015 = phi_23770_;
            let _e6019 = global.member.member_13[0u];
            let _e6024 = global.member.member_13[2u];
            phi_23771_ = 1f;
            phi_23769_ = _e6015;
            if ((_e6019 > 0.5f) && (_e6024 > 0.001f)) {
                let _e6028 = i32((_e6019 + 0.5f));
                let _e6039 = clamp(select(select(select((1f - _e5181.x), _e5181.x, (_e6028 == 3i)), (1f - _e5181.y), (_e6028 == 2i)), _e5181.y, (_e6028 == 1i)), 0f, 1f);
                let _e6043 = global.member.member_13[3u];
                let _e6050 = global.member.member_15[0u];
                phi_23768_ = _e6050;
                phi_23767_ = 0i;
                loop {
                    let _e6052 = phi_23768_;
                    let _e6054 = phi_23767_;
                    local_73 = _e6052;
                    if (_e6054 < (clamp(i32((_e6043 + 0.5f)), 2i, 4i) - 1i)) {
                        let _e6060 = global.member.member_14[_e6054];
                        let _e6061 = (_e6054 + 1i);
                        let _e6065 = global.member.member_14[_e6061];
                        local_94 = _e6061;
                        phi_25104_ = _e6052;
                        if (_e6039 >= _e6060) {
                            let _e6072 = global.member.member_15[_e6054];
                            let _e6076 = global.member.member_15[_e6061];
                            phi_25104_ = mix(_e6072, _e6076, smoothstep(_e6060, max(_e6065, (_e6060 + 0.0001f)), _e6039));
                        }
                        let _e6080 = phi_25104_;
                        local_93 = _e6080;
                        continue;
                    } else {
                        break;
                    }
                    continuing {
                        let _e6947 = local_93;
                        phi_23768_ = _e6947;
                        let _e6950 = local_94;
                        phi_23767_ = _e6950;
                    }
                }
                let _e6081 = clamp(_e6024, 0f, 1f);
                let _e6083 = local_73;
                let _e6084 = clamp(_e6083, 0f, 1f);
                phi_23771_ = mix(1f, _e6084, _e6081);
                phi_23769_ = mix(_e5082, _e6084, _e6081);
            }
            let _e6088 = phi_23771_;
            let _e6090 = phi_23769_;
            let _e6098 = (clamp((_e6090 + ((_e5097 * 0.045f) * _e6088)), 0f, 1f) * (1f - select((((((1f - smoothstep(0f, 0.85f, clamp((_e5241 / min(_e5286, _e5988)), 0f, 1f))) * step(0.5f, select(0f, 1f, (_e5099 != 0u)))) * _e5062) * _e5077) * 0.85f), 0f, _e5100)));
            switch bitcast<i32>(0u) {
                default: {
                    let _e6103 = global.member.member_8[3u];
                    let _e6104 = (_e6103 < 0.5f);
                    local_74 = _e6104;
                    local_75 = _e6104;
                    local_79 = _e6104;
                    if _e6104 {
                        phi_23772_ = _e5983;
                        break;
                    }
                    phi_23772_ = clamp(((_e5983 - _e5976) / max((max(_e5979, _e5976) - _e5976), _e5952)), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                    break;
                }
            }
            let _e6112 = phi_23772_;
            let _e6113 = textureSampleLevel(global_1, global_6, _e6112, 0f);
            switch bitcast<i32>(0u) {
                default: {
                    let _e6116 = local_74;
                    if _e6116 {
                        phi_23773_ = _e5985;
                        break;
                    }
                    phi_23773_ = clamp(((_e5985 - _e5976) / max((max(_e5979, _e5976) - _e5976), _e5952)), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                    break;
                }
            }
            let _e6124 = phi_23773_;
            let _e6125 = textureSampleLevel(global_1, global_6, _e6124, 0f);
            switch bitcast<i32>(0u) {
                default: {
                    let _e6128 = local_75;
                    if _e6128 {
                        phi_23774_ = _e5987;
                        break;
                    }
                    phi_23774_ = clamp(((_e5987 - _e5976) / max((max(_e5979, _e5976) - _e5976), _e5952)), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                    break;
                }
            }
            let _e6136 = phi_23774_;
            let _e6137 = textureSampleLevel(global_1, global_6, _e6136, 0f);
            let _e6151 = clamp(vec3<f32>((_e6113.x / max(_e6113.w, 0.001f)), (_e6125.y / max(_e6125.w, 0.001f)), (_e6137.z / max(_e6137.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
            let _e6157 = select((_e6151 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6151 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6151 > vec3<f32>(0.04045f, 0.04045f, 0.04045f)));
            let _e6158 = textureSampleLevel(global_2, global_6, _e5983, 0f);
            let _e6159 = textureSampleLevel(global_2, global_6, _e5985, 0f);
            let _e6160 = textureSampleLevel(global_2, global_6, _e5987, 0f);
            let _e6174 = clamp(vec3<f32>((_e6158.x / max(_e6158.w, 0.001f)), (_e6159.y / max(_e6159.w, 0.001f)), (_e6160.z / max(_e6160.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
            let _e6183 = mix(_e6157, select((_e6174 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6174 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6174 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), clamp(vec3<f32>(_e6158.w, _e6159.w, _e6160.w), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)));
            let _e6189 = (select((0.8f + (1.2f * _e5280)), (0.5f + (0.75f * _e5280)), _e5761) * _e5156);
            let _e6193 = global.member.member[0u];
            let _e6195 = dpdxFine(_e5985);
            let _e6196 = vec2(_e5761);
            let _e6202 = global.member.member[1u];
            let _e6204 = dpdyFine(_e5985);
            let _e6207 = (_e5062 > 0f);
            let _e6209 = (_e6098 > 0f);
            let _e6211 = (_e6098 < 1f);
            phi_23778_ = _e6183;
            if (((_e5100 && _e6207) && _e6209) && _e6211) {
                let _e6213 = select(1i, 2i, _e5761);
                let _e6214 = -(_e6213);
                phi_23776_ = vec4<f32>(0f, 0f, 0f, 0f);
                phi_23775_ = _e6214;
                loop {
                    let _e6216 = phi_23776_;
                    let _e6218 = phi_23775_;
                    local_76 = _e6216;
                    local_77 = _e6216;
                    local_78 = _e6216;
                    if (_e6218 <= _e6213) {
                        phi_23823_ = _e6216;
                        phi_23821_ = _e6214;
                        loop {
                            let _e6221 = phi_23823_;
                            let _e6223 = phi_23821_;
                            local_95 = _e6221;
                            if (_e6223 <= _e6213) {
                                continue;
                            } else {
                                break;
                            }
                            continuing {
                                let _e6226 = (abs(_e6223) == 2i);
                                let _e6227 = (_e6223 == 0i);
                                let _e6233 = (abs(_e6218) == 2i);
                                let _e6234 = (_e6218 == 0i);
                                let _e6240 = f32(_e6223);
                                let _e6245 = f32(_e6218);
                                let _e6255 = textureSampleLevel(global_2, global_6, clamp(((_e5985 + ((select(_e6195, vec2<f32>(_e6193, 0f), _e6196) * _e6189) * select(_e6240, (sign(_e6240) * select(1.407333f, 3.294215f, _e6226)), _e5761))) + ((select(_e6204, vec2<f32>(0f, _e6202), _e6196) * _e6189) * select(_e6245, (sign(_e6245) * select(1.407333f, 3.294215f, _e6233)), _e5761))), _e5978, _e5981), 0f);
                                phi_23823_ = (_e6221 + (_e6255 * (select(select(0.25f, 0.5f, _e6227), select(select(0.3040054f, 0.2041637f, _e6227), 0.0939128f, _e6226), _e5761) * select(select(0.25f, 0.5f, _e6234), select(select(0.3040054f, 0.2041637f, _e6234), 0.0939128f, _e6233), _e5761))));
                                phi_23821_ = (_e6223 + 1i);
                            }
                        }
                        continue;
                    } else {
                        break;
                    }
                    continuing {
                        let _e6962 = local_95;
                        phi_23776_ = _e6962;
                        phi_23775_ = (_e6218 + 1i);
                    }
                }
                let _e6261 = local_76;
                let _e6266 = local_78;
                let _e6271 = clamp((_e6261.xyz / vec3(max(_e6266.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                phi_23778_ = mix(_e6183, mix(_e6157, select((_e6271 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6271 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6271 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3(clamp(_e6266.w, 0f, 1f))), vec3((_e5062 * smoothstep(0f, 0.05f, _e6098))));
            }
            let _e6286 = phi_23778_;
            let _e6288 = vec3((1f - _e6098));
            let _e6289 = mix(_e6157, _e6286, _e6288);
            phi_23791_ = _e6289;
            if ((_e5100 && (_e5077 < 1f)) && _e6207) {
                let _e6293 = clamp(_e5972, _e5978, _e5981);
                switch bitcast<i32>(0u) {
                    default: {
                        let _e6296 = local_79;
                        if _e6296 {
                            phi_23779_ = _e6293;
                            break;
                        }
                        phi_23779_ = clamp(((_e6293 - _e5976) / max((max(_e5979, _e5976) - _e5976), _e5952)), vec2<f32>(0f, 0f), vec2<f32>(1f, 1f));
                        break;
                    }
                }
                let _e6304 = phi_23779_;
                let _e6305 = textureSampleLevel(global_1, global_6, _e6304, 0f);
                let _e6311 = clamp((_e6305.xyz / vec3(max(_e6305.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                let _e6317 = select((_e6311 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6311 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6311 > vec3<f32>(0.04045f, 0.04045f, 0.04045f)));
                phi_23786_ = _e6317;
                if _e6211 {
                    let _e6318 = textureSampleLevel(global_2, global_6, _e6293, 0f);
                    let _e6324 = clamp((_e6318.xyz / vec3(max(_e6318.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                    let _e6333 = mix(_e6317, select((_e6324 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6324 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6324 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3(clamp(_e6318.w, 0f, 1f)));
                    phi_23785_ = _e6333;
                    if _e6209 {
                        let _e6334 = dpdxFine(_e5972);
                        let _e6336 = dpdyFine(_e5972);
                        let _e6338 = select(1i, 2i, _e5761);
                        let _e6339 = -(_e6338);
                        phi_23781_ = vec4<f32>(0f, 0f, 0f, 0f);
                        phi_23780_ = _e6339;
                        loop {
                            let _e6341 = phi_23781_;
                            let _e6343 = phi_23780_;
                            local_80 = _e6341;
                            local_81 = _e6341;
                            local_82 = _e6341;
                            if (_e6343 <= _e6338) {
                                phi_23820_ = _e6341;
                                phi_23818_ = _e6339;
                                loop {
                                    let _e6346 = phi_23820_;
                                    let _e6348 = phi_23818_;
                                    local_96 = _e6346;
                                    if (_e6348 <= _e6338) {
                                        continue;
                                    } else {
                                        break;
                                    }
                                    continuing {
                                        let _e6351 = (abs(_e6348) == 2i);
                                        let _e6352 = (_e6348 == 0i);
                                        let _e6358 = (abs(_e6343) == 2i);
                                        let _e6359 = (_e6343 == 0i);
                                        let _e6365 = f32(_e6348);
                                        let _e6370 = f32(_e6343);
                                        let _e6380 = textureSampleLevel(global_2, global_6, clamp(((_e6293 + ((_e6334 * _e6189) * select(_e6365, (sign(_e6365) * select(1.407333f, 3.294215f, _e6351)), _e5761))) + ((_e6336 * _e6189) * select(_e6370, (sign(_e6370) * select(1.407333f, 3.294215f, _e6358)), _e5761))), _e5978, _e5981), 0f);
                                        phi_23820_ = (_e6346 + (_e6380 * (select(select(0.25f, 0.5f, _e6352), select(select(0.3040054f, 0.2041637f, _e6352), 0.0939128f, _e6351), _e5761) * select(select(0.25f, 0.5f, _e6359), select(select(0.3040054f, 0.2041637f, _e6359), 0.0939128f, _e6358), _e5761))));
                                        phi_23818_ = (_e6348 + 1i);
                                    }
                                }
                                continue;
                            } else {
                                break;
                            }
                            continuing {
                                let _e6974 = local_96;
                                phi_23781_ = _e6974;
                                phi_23780_ = (_e6343 + 1i);
                            }
                        }
                        let _e6386 = local_80;
                        let _e6391 = local_82;
                        let _e6396 = clamp((_e6386.xyz / vec3(max(_e6391.w, 0.001f))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                        phi_23785_ = mix(_e6333, mix(_e6317, select((_e6396 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6396 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6396 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3(clamp(_e6391.w, 0f, 1f))), vec3((_e5062 * smoothstep(0f, 0.05f, _e6098))));
                    }
                    let _e6411 = phi_23785_;
                    phi_23786_ = mix(_e6317, _e6411, _e6288);
                }
                let _e6414 = phi_23786_;
                phi_23791_ = mix(_e6414, _e6289, vec3((_e5077 * _e5062)));
            }
            let _e6419 = phi_23791_;
            let _e6423 = global.member.member_10[2u];
            let _e6427 = global.member.member_10[3u];
            phi_23792_ = _e6419;
            if (abs((_e6423 - 1f)) > 0.001f) {
                phi_23792_ = clamp(mix(vec3(dot(_e6419, vec3<f32>(0.2126f, 0.7152f, 0.0722f))), _e6419, vec3(_e6423)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
            }
            let _e6437 = phi_23792_;
            phi_23793_ = _e6437;
            if (abs((_e6427 - 1f)) > 0.001f) {
                phi_23793_ = clamp((_e6437 * _e6427), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
            }
            let _e6444 = phi_23793_;
            let _e6454 = clamp(mix(vec3(dot(_e6444, vec3<f32>(0.2126f, 0.7152f, 0.0722f))), _e6444, vec3(mix(1f, (1.01f + ((_e5446 + (_e5448 * 0.45f)) * 0.06f)), _e5062))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
            let _e6455 = clamp(_e5759, 0f, 1f);
            if _e5755 {
                let _e6458 = global.member.member_6;
                let _e6460 = clamp(_e6458.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                phi_23794_ = mix(_e6454, select((_e6460 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6460 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6460 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3((_e6455 * smoothstep(0f, 0.05f, _e5061))));
            } else {
                phi_23795_ = _e6454;
                if (_e6455 > 0.005f) {
                    let _e6474 = global.member.member_6;
                    let _e6476 = clamp(_e6474.xyz, vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
                    phi_23795_ = (_e6454 * clamp(exp(((log(max(mix(vec3<f32>(1f, 1f, 1f), select((_e6476 * vec3<f32>(0.07739938f, 0.07739938f, 0.07739938f)), pow(((_e6476 + vec3<f32>(0.055f, 0.055f, 0.055f)) * vec3<f32>(0.94786733f, 0.94786733f, 0.94786733f)), vec3<f32>(2.4f, 2.4f, 2.4f)), (_e6476 > vec3<f32>(0.04045f, 0.04045f, 0.04045f))), vec3((_e6455 * 0.6f))), vec3<f32>(0.05f, 0.05f, 0.05f))) * vec3<f32>(0.125f, 0.125f, 0.125f)) * clamp((_e5478 / _e5156), 0f, 50f))), vec3<f32>(0.02f, 0.02f, 0.02f), vec3<f32>(1f, 1f, 1f)));
                }
                let _e6496 = phi_23795_;
                phi_23794_ = _e6496;
            }
            let _e6498 = phi_23794_;
            if _e5100 {
                let _e6506 = global.member.member_6[0u];
                let _e6510 = global.member.member_6[1u];
                let _e6515 = global.member.member_6[2u];
                let _e6520 = (_e6455 * (max(max(_e6506, _e6510), _e6515) - min(min(_e6506, _e6510), _e6515)));
                let _e6537 = max(clamp(mix(_e6498, clamp((_e6498 * (1f + ((mix(4f, 12f, _e6520) * _e5067) * mix((1f - (0.7f * max(((-2f * _e5257.x) * _e5257.y), 0f))), 1f, _e6520)))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3(((1f - smoothstep((0.1f * _e5156), (1.2f * _e5156), _e5241)) * _e5062))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3<f32>(0f, 0f, 0f));
                let _e6544 = (select((_e6537 * 12.92f), ((pow(_e6537, vec3<f32>(0.41666666f, 0.41666666f, 0.41666666f)) * 1.055f) - vec3<f32>(0.055f, 0.055f, 0.055f)), (_e6537 > vec3<f32>(0.0031308f, 0.0031308f, 0.0031308f))) * _e5238);
                phi_25099_ = vec4<f32>(_e6544.x, _e6544.y, _e6544.z, _e5238);
                break;
            }
            let _e6552 = normalize(vec2<f32>(cos(_e5113), sin(_e5113)));
            let _e6558 = smoothstep(-0.3f, 1f, dot(_e5738, normalize(vec3<f32>(_e6552.x, _e6552.y, 0.55f))));
            let _e6570 = clamp(mix(vec3(dot(_e6498, vec3<f32>(0.2126f, 0.7152f, 0.0722f))), _e6498, vec3((1f + ((clamp(_e5071, 1f, 12f) - 1f) * 0.12f)))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f));
            let _e6582 = mix(_e6498, mix(_e6570, vec3<f32>(1f, 1f, 1f), vec3(clamp(((_e6558 * _e6558) + (_e5365 * 0.25f)), 0f, 1f))), vec3(clamp((((_e6558 * clamp(((_e5446 * _e5446) + select(0.08f, 0f, _e5100)), 0f, 1f)) * _e5067) * _e5061), 0f, 1f)));
            let _e6583 = (_e5125 != 0u);
            phi_23814_ = _e6582;
            if _e6583 {
                let _e6587 = (-(_e6552) * 0.6f);
                let _e6593 = smoothstep(-0.2f, 0.8f, dot(_e5738, normalize(vec3<f32>(_e6587.x, _e6587.y, 0.75f))));
                phi_23814_ = mix(_e6582, mix(_e6570, vec3<f32>(1f, 1f, 0.98f), vec3(((_e6593 * 0.5f) + (_e5440 * 0.2f)))), vec3(clamp(((((_e6593 * clamp((_e5448 * _e5448), 0f, 1f)) * _e5067) * _e5061) * 0.3f), 0f, 0.35f)));
            }
            let _e6607 = phi_23814_;
            let _e6617 = (1.5f * _e5156);
            let _e6618 = (5f * _e5156);
            let _e6621 = (1f - smoothstep(0f, clamp((_e5286 * 0.2f), _e6617, _e6618), _e5241));
            let _e6622 = ((0.03374f + (0.96626f * pow((1f - clamp(_e5738.z, 0f, 1f)), 5f))) * max(dot(_e5257, _e6552), 0f));
            let _e6630 = mix(_e6607, vec3<f32>(1f, 1f, 1f), vec3((clamp(((_e6622 * _e6621) * (0.78f + (_e5097 * 0.015f))), 0f, 0.9f) * _e5062)));
            phi_23817_ = _e6630;
            if _e6583 {
                phi_23817_ = mix(_e6630, vec3<f32>(1f, 1f, 1f), vec3((clamp(((_e6622 * (1f - smoothstep(0f, clamp((_e5288 * 0.2f), _e6617, _e6618), _e5241))) * 0.35f), 0f, 0.4f) * _e5062)));
            }
            let _e6642 = phi_23817_;
            phi_23815_ = _e6621;
            if _e6583 {
                phi_23815_ = max(_e6621, ((1f - smoothstep(0f, clamp((_e5288 * 0.2f), _e6617, _e6618), _e5241)) * 0.5f));
            }
            let _e6651 = phi_23815_;
            let _e6662 = max(clamp(clamp((_e6642 * (1f - (clamp(((_e6651 * max(dot(_e5257, -(_e6552)), 0f)) * 0.12f), 0f, 0.24f) * _e5062))), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3<f32>(0f, 0f, 0f), vec3<f32>(1f, 1f, 1f)), vec3<f32>(0f, 0f, 0f));
            let _e6669 = (select((_e6662 * 12.92f), ((pow(_e6662, vec3<f32>(0.41666666f, 0.41666666f, 0.41666666f)) * 1.055f) - vec3<f32>(0.055f, 0.055f, 0.055f)), (_e6662 > vec3<f32>(0.0031308f, 0.0031308f, 0.0031308f))) * _e5238);
            phi_25099_ = vec4<f32>(_e6669.x, _e6669.y, _e6669.z, _e5238);
            break;
        }
    }
    let _e6675 = phi_25099_;
    global_9 = _e6675;
    return;
}

@fragment 
fn glass_fragment_main(@location(0) param: vec2<f32>) -> @location(0) vec4<f32> {
    global_8 = param;
    function();
    let _e3 = global_9;
    return _e3;
}
