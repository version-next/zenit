// Full feature tour of the point_cloud demo, driven by the zenit harness
// (file RPC: clicks / drags / wheel by test_id and window coordinates),
// while macOS `screencapture -v` records the screen; the result is cropped
// to the demo window with ffmpeg.
//
//   bun examples/point_cloud/tour/tour.ts <app-pid> <out-dir>
import { spawn, execFileSync } from "node:child_process";
import { existsSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";
import * as h from "../../../e2e/client.ts";

const pid = Number(process.argv[2]);
const out = process.argv[3];
const TOTAL_S = 150; // fixed recording length; the tour (~2 min) fits inside, then we trim

// TOUR_DRY=1: rehearsal without screen recording; screenshot after each step.
const DRY = process.env.TOUR_DRY === "1";
let shotIndex = 0;
async function caption(text: string) {
  if (DRY && text) {
    await h.screenshot(join(out, `dry_${String(shotIndex++).padStart(2, "0")}.png`));
  }
  await h.request("POST", "/demo/caption", { text });
}
const wait = (ms: number) => h.sleep(ms);

async function center(id: string) {
  const p = await h.screenPos(id);
  return { x: p.x + p.w / 2, y: p.y + p.h / 2, w: p.w, h: p.h, x0: p.x, y0: p.y };
}

/** Smooth drag in window coordinates (~60 Hz input). */
async function drag(x0: number, y0: number, x1: number, y1: number, ms: number) {
  const steps = Math.max(2, Math.round(ms / 16));
  await h.mouseDown(x0, y0);
  for (let i = 1; i <= steps; i++) {
    const t = i / steps;
    const e = t * t * (3 - 2 * t);
    await h.mouseMove(x0 + (x1 - x0) * e, y0 + (y1 - y0) * e);
    await wait(16);
  }
  await h.mouseUp(x1, y1);
}

/** Smooth wheel zoom: positive dy zooms out, negative zooms in. */
async function zoom(x: number, y: number, totalDy: number, ms: number) {
  const steps = Math.max(2, Math.round(ms / 16));
  for (let i = 0; i < steps; i++) {
    await h.scrollAt(x, y, 0, totalDy / steps);
    await wait(16);
  }
}

async function choose(selectId: string, optionValue: string) {
  await h.clickTestId(selectId);
  await wait(450);
  await h.clickTestId(`pc.opt.${optionValue}`);
  await wait(300);
}

async function runTour() {
  const vp = await center("pc.viewport");

  await caption("Eyjafjallajökull 2010：火山灰扩散 + 航班告警（150 万粒子/帧 · 20 Hz 设备流）");
  await wait(4500);

  await caption("拖动旋转地球（自定义 GPU 图层：独立管线 + 深度缓冲，UI 正常合成）");
  await drag(vp.x + 200, vp.y, vp.x - 320, vp.y + 50, 450);
  await wait(500);
  await drag(vp.x - 250, vp.y, vp.x + 300, vp.y - 80, 450);
  await wait(500);
  await drag(vp.x, vp.y + 150, vp.x + 60, vp.y - 200, 400);
  await wait(900);

  await caption("复位视角");
  await h.clickTestId("pc.reset");
  await wait(1200);

  await caption("滚轮缩放：靠近冰岛与欧洲空域");
  await zoom(vp.x, vp.y - vp.h * 0.12, -300, 700);
  await wait(2000);
  await caption("红色箭头 = 正在火山灰中的航班（侧栏实时列出浓度最高的航班）");
  await wait(4000);
  await caption("滚轮缩小回全景");
  await zoom(vp.x, vp.y - vp.h * 0.12, 300, 700);
  await wait(800);
  await h.clickTestId("pc.reset");
  await wait(1200);

  await caption("切换到默多克圆锥投影（Murdoch III）：GPU 上从球面平滑变形");
  await choose("pc.view", "map");
  await wait(3200);
  await caption("默多克投影下拖动平移");
  await drag(vp.x + 200, vp.y, vp.x - 220, vp.y + 60, 450);
  await wait(400);
  await drag(vp.x - 200, vp.y + 60, vp.x + 180, vp.y - 40, 450);
  await wait(1500);

  await h.clickTestId("pc.reset");
  await wait(1200);
  await caption("着色：按高度（turbo 色带，全部在 shader 中计算）");
  await choose("pc.color", "altitude");
  await wait(3200);
  await choose("pc.color", "ash");
  await wait(800);

  await caption("降采样 1/4：不改数据、不重传，只改 shader 步长");
  await choose("pc.stride", "4");
  await wait(2800);
  await choose("pc.stride", "1");
  await wait(800);

  await caption("点大小（逻辑像素 × HiDPI 缩放）");
  const sl = await center("pc.size");
  await drag(sl.x0 + sl.w * 0.2, sl.y, sl.x0 + sl.w * 0.85, sl.y, 400);
  await wait(1800);
  await drag(sl.x0 + sl.w * 0.85, sl.y, sl.x0 + sl.w * 0.2, sl.y, 350);
  await wait(800);

  await caption("回到 3D 地球，开启自转：视口 60 fps，设备流 20 Hz 互不阻塞");
  await h.clickTestId("pc.reset");
  await choose("pc.view", "globe");
  await wait(1500);
  await h.clickTestId("pc.spin");
  await wait(5000);
  await h.clickTestId("pc.spin"); // stop spinning and bring the plume back into view
  await h.clickTestId("pc.reset");
  await wait(1300);

  await caption("切换档位：50 万 → 150 万粒子/帧（流式重建，无卡顿）");
  await choose("pc.particles", "500000");
  await wait(3500);
  await choose("pc.particles", "1500000");
  await wait(4000);

  await caption("隐藏 / 显示航班图层");
  await h.clickTestId("pc.flights");
  await wait(2200);
  await h.clickTestId("pc.flights");
  await wait(1500);

  await caption("暂停：数据不变 → 不出帧、不上传，视口帧率归零，CPU 降到约 0%");
  await h.clickTestId("pc.pause");
  await wait(5000);
  await caption("暂停中仍可拖动查看（只重渲染图层，不重传数据）");
  await drag(vp.x, vp.y, vp.x + 300, vp.y - 40, 450);
  await wait(400);
  await drag(vp.x + 200, vp.y, vp.x - 250, vp.y + 30, 450);
  await wait(1500);
  await h.clickTestId("pc.reset");
  await wait(1200);
  await caption("继续");
  await h.clickTestId("pc.pause");
  await wait(3500);

  await caption("zenit 自定义 GPU 图层 · 设备线程 → GPU 映射内存零拷贝 · 空闲门控");
  await wait(4000);
  await caption("");
  await wait(500);

}

async function main() {
  await h.waitForServerReady(30000);
  await wait(7000); // simulation warm-up (plume fast-forwarded to day ~2.5)
  const bounds = execFileSync("swift", [join(import.meta.dir, "window_bounds.swift"), String(pid)]).toString().trim().split(/\s+/).map(Number);
  const [wx, wy, ww, wh] = bounds;
  console.log(`window px: ${wx},${wy} ${ww}x${wh} (scale ${bounds[4]})`);

  if (DRY) {
    await runTour();
    console.log("dry run done");
    return;
  }
  const raw = join(out, "screen.mov");
  // screencapture only finalizes a movie when its -V duration elapses, so it
  // records a fixed window and we trim to the tour's own start/end afterwards.
  // screencapture never overwrites an existing file: start from a clean path
  // and verify afterwards that the movie really is this run's recording.
  if (existsSync(raw)) rmSync(raw);
  const recT0 = Date.now();
  const rec = spawn("screencapture", ["-v", "-x", "-V", String(TOTAL_S), raw], { stdio: "ignore" });
  const recDone = new Promise((r) => rec.on("exit", r));
  await wait(2000);
  const tourStart = (Date.now() - recT0) / 1000;

  await runTour();
  const tourEnd = (Date.now() - recT0) / 1000;
  console.log(`tour ${tourStart.toFixed(1)}s -> ${tourEnd.toFixed(1)}s; waiting for the recording to finalize`);
  await caption("");
  await recDone;
  if (!existsSync(raw) || statSync(raw).mtimeMs < recT0) throw new Error(`screencapture produced no new movie at ${raw}`);
  console.log("recorded", raw);

  // screencapture may downscale the display (e.g. 5120 px -> 4096 px wide):
  // map the window frame from display pixels into the movie's pixels.
  const rawW = Number(execFileSync("ffprobe", ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width", "-of", "csv=p=0", raw]).toString().trim());
  const k = rawW / bounds[5];
  const even = (n: number) => Math.floor(n * k / 2) * 2;
  const cw = even(ww), ch = even(wh);
  const cx0 = Math.round(wx * k), cy0 = Math.round(wy * k);
  const mp4 = join(out, "point_cloud_tour.mp4");
  execFileSync("ffmpeg", ["-loglevel", "error", "-y", "-ss", String(Math.max(0, tourStart - 0.5)), "-to", String(tourEnd + 0.5), "-i", raw, "-vf", `crop=${cw}:${ch}:${cx0}:${cy0}`, "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart", mp4]);
  console.log("wrote", mp4);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
