// Decoder for the glass record stream (src/gpu/record/backend.zig `recorder`):
// records [op, word count, payload...], floats as f32 bits. Produces the trace
// shape web/runtime/zenit-glass.mjs replays — { textures, samplers, pipelines,
// buffers, events } — plus the host data src/ui/web/glass.zig appends:
// glass rows [node, host, item], luminance slots and the device scale.

const FORMATS = [null, 'bgra8unorm', 'rgba8unorm', 'rgba16float', 'r8unorm', 'r16float', 'rgba32float'];
// Executor names (TextureFormat tags) for pipeline targets.
const TARGETS = [null, 'bgra8_unorm', 'rgba8_unorm', 'rgba16_float', 'r8_unorm', 'r16_float', 'rgba32_float'];
const FILTER = ['nearest', 'linear'];
const ADDRESS = ['clamp_to_edge', 'repeat', 'mirror_repeat', 'clamp_to_border'];
const FACTOR = ['zero', 'one', 'src_color', 'one_minus_src_color', 'src_alpha', 'one_minus_src_alpha', 'dst_color', 'one_minus_dst_color', 'dst_alpha', 'one_minus_dst_alpha', 'src_alpha_saturated', 'blend_color', 'one_minus_blend_color', 'blend_alpha', 'one_minus_blend_alpha'];
const OPER = ['add', 'subtract', 'reverse_subtract', 'min', 'max'];
const LOAD = ['clear', 'load', 'dont_care'];

const dec = new TextDecoder();

export function decodeGlassStream(words, strs) {
  const F = new Float32Array(words.buffer, words.byteOffset, words.length);
  const s = (off, len) => dec.decode(strs.subarray(off, off + len));
  const stream = { textures: [], samplers: [], pipelines: [], buffers: [], snapshots: [], events: [] };
  const glass = [], lum = [];
  let scale = 1;
  const ev = stream.events;
  for (let i = 0; i + 1 < words.length;) {
    const op = words[i], n = words[i + 1], p = i + 2;
    const W = (k) => words[p + k], f = (k) => F[p + k];
    switch (op) {
      case 1: stream.textures[W(0)] = { id: W(0), w: W(1), h: W(2), format: FORMATS[W(3)], frame: W(4) === 1 }; break;
      case 2: stream.samplers[W(0)] = { id: W(0), min: FILTER[W(1)], mag: FILTER[W(2)], mip: FILTER[W(3)], u: ADDRESS[W(4)], v: ADDRESS[W(5)] }; break;
      case 3: stream.pipelines[W(0)] = { id: W(0), vertex: s(W(1), W(2)), fragment: s(W(3), W(4)), format: TARGETS[W(5)] || '',
        blend: W(6) ? { src_rgb: FACTOR[W(7)], dst_rgb: FACTOR[W(8)], op_rgb: OPER[W(9)], src_a: FACTOR[W(10)], dst_a: FACTOR[W(11)], op_a: OPER[W(12)] } : null }; break;
      case 4: stream.buffers[W(0)] = { id: W(0), off: W(1), len: W(2) }; break;
      case 10: ev.push({ op: 'pass', id: W(0), target: W(1), load: LOAD[W(2)], clear: [f(3), f(4), f(5), f(6)] }); break;
      case 11: ev.push({ op: 'pipeline', p: W(0) }); break;
      case 12: ev.push({ op: 'viewport', x: f(0), y: f(1), w: f(2), h: f(3) }); break;
      case 13: ev.push({ op: 'scissor', x: W(0), y: W(1), w: W(2), h: W(3) }); break;
      case 14: ev.push({ op: 'tex', slot: W(0), t: W(1) }); break;
      case 15: ev.push({ op: 'sampler', slot: W(0), s: W(1) }); break;
      case 16: ev.push({ op: 'bytes', slot: W(0), off: W(1), len: W(2) }); break;
      case 17: ev.push({ op: 'buffer', slot: W(0), b: W(1), offset: W(2) }); break;
      case 18: ev.push({ op: 'draw', vc: W(0), ic: W(1), fv: W(2), fi: W(3) }); break;
      case 19: ev.push({ op: 'end' }); break;
      case 20: ev.push({ op: 'copy', src: W(0), sx: W(1), sy: W(2), w: W(3), h: W(4), dst: W(5), dx: W(6), dy: W(7), clear: W(8) === 1, render: false, seed: false }); break;
      case 21: ev.push({ op: 'glass', owner: W(0), rect: [f(1), f(2), f(3), f(4)] }); break;
      case 22: ev.push({ op: 'composite', t: W(0), w: f(1), h: f(2), uv: [f(3), f(4), f(5), f(6)], tint: [f(7), f(8), f(9), f(10)], radii: [f(11), f(12), f(13), f(14)],
        transform: [f(15), f(16), f(17), f(18), f(19), f(20)], rotate: f(21), scale: f(22), offscreen: W(23), premultiplied: true, world: [f(24), f(25), f(26), f(27)] }); break;
      case 23: ev.push({ op: 'warn', code: W(0) }); break;
      case 30: glass.push([W(0), W(1), W(2)]); break;
      case 31: {
        const regions = [];
        for (let k = 0; k < W(3); k++) regions.push([W(4 + 5 * k), f(5 + 5 * k), f(6 + 5 * k), f(7 + 5 * k), f(8 + 5 * k)]);
        lum.push({ t: W(0), w: W(1), h: W(2), regions });
        break;
      }
      case 32: scale = f(0); break;
      default: throw new Error(`glass stream: bad record ${op} at ${i}`);
    }
    i = p + n;
  }
  return { stream, glass, lum, scale };
}
