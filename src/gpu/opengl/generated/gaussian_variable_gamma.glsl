#version 430

layout(binding = 0, std140) uniform VariableGaussianUniforms
{
    vec2 vgauss_texel_size;
    vec2 vgauss_direction;
    vec4 vgauss_valid_uv;
    vec4 vgauss_node_uv;
    vec4 vgauss_stop_pos;
    vec4 vgauss_stop_str;
    vec4 vgauss_params;
    vec4 vgauss_flags;
} _44;

layout(binding = 0) uniform sampler2D SPIRV_Cross_Combinedsource_texturesource_sampler;

layout(location = 0) in vec2 input_uv;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    vec4 _815 = vec4(0.0);
    do
    {
        vec2 _685 = (input_uv - _44.vgauss_node_uv.xy) / max(_44.vgauss_node_uv.zw - _44.vgauss_node_uv.xy, vec2(9.9999999747524270787835121154785e-07));
        int _689 = int(_44.vgauss_params.y + 0.5);
        float _693 = _685.y;
        float _702 = _685.x;
        float _709 = clamp((_689 == 1) ? _693 : ((_689 == 2) ? (1.0 - _693) : ((_689 == 3) ? _702 : (1.0 - _702))), 0.0, 1.0);
        int _714 = clamp(int(_44.vgauss_params.z + 0.5), 2, 4);
        float _808 = 0.0;
        _808 = _44.vgauss_stop_str.x;
        int _728 = 0;
        float _817 = 0.0;
        for (int _807 = 0; _807 < (_714 - 1); _808 = _817, _807 = _728)
        {
            _728 = _807 + 1;
            if (_709 >= _44.vgauss_stop_pos[_807])
            {
                _817 = mix(_44.vgauss_stop_str[_807], _44.vgauss_stop_str[_728], smoothstep(_44.vgauss_stop_pos[_807], max(_44.vgauss_stop_pos[_728], _44.vgauss_stop_pos[_807] + 9.9999997473787516355514526367188e-05), _709));
            }
            else
            {
                _817 = _808;
            }
        }
        float _763 = (_44.vgauss_params.x * clamp(_808, 0.0, 1.0)) * clamp(_44.vgauss_params.w, 0.0, 1.0);
        vec4 _770 = textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv, _44.vgauss_valid_uv.xy, _44.vgauss_valid_uv.zw), 0.0);
        if (_763 < 0.25)
        {
            _815 = _770;
            break;
        }
        vec2 _492 = _44.vgauss_direction * _44.vgauss_texel_size;
        float _496 = (-0.5) / (_763 * _763);
        int _501 = min(int(ceil(3.0 * _763)), 192);
        if (_44.vgauss_flags.x > 0.5)
        {
            vec2 _510 = _44.vgauss_texel_size * 0.25;
            vec2 _511 = _44.vgauss_valid_uv.xy - _510;
            vec2 _516 = _44.vgauss_valid_uv.zw + _510;
            vec4 _813 = vec4(0.0);
            float _814 = 0.0;
            _814 = 1.0;
            _813 = _770;
            for (int _812 = 1; _812 <= _501; )
            {
                float _529 = exp(float(_812 * _812) * _496);
                vec2 _535 = _492 * float(_812);
                vec2 _536 = input_uv + _535;
                vec2 _543 = input_uv - _535;
                bvec2 _546 = greaterThanEqual(_536, _511);
                bvec2 _549 = lessThanEqual(_536, _516);
                float _553 = all(bvec2(_546.x && _549.x, _546.y && _549.y)) ? _529 : 0.0;
                bvec2 _556 = greaterThanEqual(_543, _511);
                bvec2 _559 = lessThanEqual(_543, _516);
                float _563 = all(bvec2(_556.x && _559.x, _556.y && _559.y)) ? _529 : 0.0;
                _814 += (_553 + _563);
                _813 += ((textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, _536, 0.0) * _553) + (textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, _543, 0.0) * _563));
                _812++;
                continue;
            }
            _815 = _813 / vec4(_814);
            break;
        }
        vec4 _810 = vec4(0.0);
        float _811 = 0.0;
        _811 = 1.0;
        _810 = _770;
        for (int _809 = 1; _809 <= _501; )
        {
            int _606 = _809 + 1;
            float _614 = (_809 < _501) ? exp(float(_606 * _606) * _496) : 0.0;
            float _617 = exp(float(_809 * _809) * _496) + _614;
            vec2 _626 = _492 * (float(_809) + (_614 / max(_617, 9.9999996826552253889678874634872e-21)));
            _811 += (2.0 * _617);
            _810 += ((textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv + _626, _44.vgauss_valid_uv.xy, _44.vgauss_valid_uv.zw), 0.0) + textureLod(SPIRV_Cross_Combinedsource_texturesource_sampler, clamp(input_uv - _626, _44.vgauss_valid_uv.xy, _44.vgauss_valid_uv.zw), 0.0)) * _617);
            _809 += 2;
            continue;
        }
        _815 = _810 / vec4(_811);
        break;
    } while(false);
    _entryPointOutput = _815;
}

