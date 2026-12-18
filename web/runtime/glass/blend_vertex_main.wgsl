var<private> global: u32;
var<private> global_1: vec4<f32> = vec4<f32>(0f, 0f, 0f, 1f);

fn function() {
    let _e8 = global;
    global_1 = vec4<f32>(select(-1f, 3f, (_e8 == 1u)), select(-1f, 3f, (_e8 == 2u)), 0f, 1f);
    return;
}

@vertex 
fn blend_vertex_main(@builtin(vertex_index) param: u32) -> @builtin(position) vec4<f32> {
    global = param;
    function();
    let _e3 = global_1;
    return _e3;
}
