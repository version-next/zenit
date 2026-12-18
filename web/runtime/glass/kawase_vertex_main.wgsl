struct VertexOutput {
    @builtin(position) member: vec4<f32>,
    @location(0) member_1: vec2<f32>,
}

var<private> global: u32;
var<private> global_1: vec4<f32> = vec4<f32>(0f, 0f, 0f, 1f);
var<private> global_2: vec2<f32>;

fn function() {
    let _e10 = global;
    let _e12 = select(-1f, 3f, (_e10 == 1u));
    let _e14 = select(-1f, 3f, (_e10 == 2u));
    global_1 = vec4<f32>(_e12, _e14, 0f, 1f);
    global_2 = vec2<f32>(((_e12 + 1f) * 0.5f), ((1f - _e14) * 0.5f));
    return;
}

@vertex 
fn kawase_vertex_main(@builtin(vertex_index) param: u32) -> VertexOutput {
    global = param;
    function();
    let _e4 = global_1;
    let _e5 = global_2;
    return VertexOutput(_e4, _e5);
}
