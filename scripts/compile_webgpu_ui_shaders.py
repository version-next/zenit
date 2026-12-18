#!/usr/bin/env python3
"""Translate the shared HLSL UI shaders to WGSL for the web glass executor.

HLSL -> SPIR-V (glslc, same source adaptation and reflection checks as the
Vulkan build) -> WGSL (naga, pinned version). WebGPU's clip space and
framebuffer orientation match Direct3D, so unlike Vulkan the vertex stage is
not Y-inverted. Each program becomes one WGSL module per entry (naga emits one
module per SPIR-V binary); the manifest records the bind group layout that the
JS executor builds its pipelines from.

See docs/WEB_GLASS_DESIGN.md §8 (P0).
"""
import argparse
import hashlib
import importlib.util
import json
import re
import subprocess
from pathlib import Path

NAGA_VERSION = '26.0.0'
HERE = Path(__file__).resolve().parent

spec = importlib.util.spec_from_file_location('vk', HERE / 'compile_vulkan_ui_shaders.py')
vk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vk)

# descriptor kind codes from compile_vulkan_ui_shaders.descriptor_bindings
KIND = {0: 'uniform', 1: 'texture', 2: 'storage', 3: 'storage_rw', 4: 'sampler'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--glslc', default='glslc')
    parser.add_argument('--spirv-val', default='spirv-val')
    parser.add_argument('--naga', default=str(Path.home() / '.cargo/bin/naga'))
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('sources', nargs='+', type=Path)
    opts = parser.parse_args()

    version = subprocess.run([opts.naga, '--version'], capture_output=True, text=True, check=True).stdout.split()[-1]
    if version != NAGA_VERSION:
        raise SystemExit('naga %s required (found %s): cargo install naga-cli --version %s --locked' % (NAGA_VERSION, version, NAGA_VERSION))

    opts.out.mkdir(parents=True, exist_ok=True)
    work = opts.out / '.spv'
    work.mkdir(exist_ok=True)
    records = []
    for path in opts.sources:
        original = path.read_text()
        entries = re.findall(r'^// zenit-entry:\s*(vertex|fragment|compute)\s+(\w+)\s*$', original, re.M)
        if not entries:
            raise ValueError('missing entry manifest: %s' % path)
        adapted = work / path.name
        adapted.write_text(vk.adapt_source(path, original))
        for stage, entry in entries:
            spv = work / (entry + '.spv')
            command = [opts.glslc, '-x', 'hlsl', '--target-env=vulkan1.1', '-Werror', '-O',
                       '-fhlsl-offsets', '-fhlsl-iomap', '-fauto-map-locations', '-DZENIT_LINUX_GPU=1',
                       '-DZENIT_WEBGPU=1', '-fshader-stage=' + stage, '-fentry-point=' + entry,
                       str(adapted), '-o', str(spv)]
            subprocess.run(command, check=True)
            subprocess.run([opts.spirv_val, '--target-env', 'vulkan1.1', str(spv)], check=True)
            binary = spv.read_bytes()
            bindings = vk.descriptor_bindings(binary)
            layouts = vk.storage_layouts(binary)
            wgsl = opts.out / (entry + '.wgsl')
            # The SPIR-V keeps Direct3D's clip space (no -finvert-y), which is
            # WebGPU's too: stop naga from flipping Y as if it were Vulkan's.
            subprocess.run([opts.naga, '--keep-coordinate-space', str(spv), str(wgsl)], check=True, capture_output=True)
            text = wgsl.read_text()
            if re.search(r'\b(dpdx|dpdy|fwidth)\w*\(|\btextureSample\(', text) and stage == 'fragment':
                # Metal/HLSL take derivatives and implicit-LOD samples inside
                # branches the compiler cannot prove uniform; WGSL rejects
                # that by default. Keep the native semantics explicitly.
                text = 'diagnostic(off, derivative_uniformity);\n' + text
                wgsl.write_text(text)
            records.append(dict(
                program=path.stem, name=entry, stage=stage, wgsl=wgsl.name, derivative_uniformity_off=text.startswith('diagnostic(off, derivative_uniformity)'),
                bindings=[dict(b, kind_name=KIND.get(b['kind'], str(b['kind']))) for b in bindings],
                storage_layouts=layouts,
                source_sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                wgsl_sha256=hashlib.sha256(text.encode()).hexdigest(),
                naga=NAGA_VERSION,
            ))
    (opts.out / 'manifest.json').write_text(json.dumps(records, indent=2) + '\n')
    print('WEBGPU_UI_SHADERS PASS: programs=%d entries=%d' % (len(opts.sources), len(records)))


if __name__ == '__main__':
    main()
