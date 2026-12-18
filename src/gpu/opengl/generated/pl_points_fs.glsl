#version 430

layout(location = 0) flat in vec4 input_color;
layout(location = 0) out vec4 _entryPointOutput;

void main()
{
    _entryPointOutput = input_color;
}

