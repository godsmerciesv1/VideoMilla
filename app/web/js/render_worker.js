// The browser renderer (blueprint F128). A module worker: it draws every frame to an OffscreenCanvas,
// encodes with WebCodecs, saves finished groups of segments as checkpoints, and muxes one MP4 with Mediabunny.
//
// Differences from the blueprint, each logged in docs/decision.md:
//  * A checkpoint is a group of ENCODED PACKETS, not a finished MP4: separate MP4 files cannot be joined
//    into one file, packets can.
//  * Audio is mixed on the page (audio_mix.js) and arrives here as PCM, because Web Audio is not in workers.
//
// UNPROVEN until gate G1: the Mediabunny names below follow its documentation and are confirmed by running
// the sample on the Redmi A5 (speed, caption shaping per script, encoder availability).
import {
  Input, ALL_FORMATS, BlobSource, CanvasSink,
  Output, Mp4OutputFormat, BufferTarget,
  EncodedVideoPacketSource, EncodedPacket,
  AudioSampleSource, AudioSample, canEncodeAudio,
} from './mediabunny.js';

class RenderError extends Error {
  constructor(code, message) { super(message || code); this.code = code; }
}

const post = (message, transfer) => self.postMessage(message, transfer || []);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

self.onmessage = async (event) => {
  if (!event.data || event.data.type !== 'init') return;
  try {
    await run(event.data);
  } catch (e) {
    post({ type: 'error', code: (e && e.code) || 'render_failed', message: String((e && e.message) || e) });
  }
};

// ---------- group storage format: [4-byte header length][header JSON][packet bytes...] ----------

function b64(bytes) {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(s);
}
function unb64(text) {
  const s = atob(text);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

function packGroup(packets, config) {
  const header = new TextEncoder().encode(JSON.stringify({
    config,
    packets: packets.map((p) => ({ t: p.t, d: p.d, k: p.key, n: p.data.byteLength })),
  }));
  let total = 4 + header.length;
  for (const p of packets) total += p.data.byteLength;
  const out = new Uint8Array(total);
  new DataView(out.buffer).setUint32(0, header.length);
  out.set(header, 4);
  let offset = 4 + header.length;
  for (const p of packets) { out.set(p.data, offset); offset += p.data.byteLength; }
  return out;
}

function unpackGroup(bytes) {
  const length = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint32(0);
  const header = JSON.parse(new TextDecoder().decode(bytes.subarray(4, 4 + length)));
  let offset = 4 + length;
  const packets = header.packets.map((p) => {
    const data = bytes.subarray(offset, offset + p.n);
    offset += p.n;
    return { t: p.t, d: p.d, key: p.k, data };
  });
  return { config: header.config, packets };
}

// ---------- fonts and captions ----------

async function loadFonts(fonts) {
  for (const f of fonts || []) {
    try {
      const response = await fetch(f.url);
      if (!response.ok) throw new Error('font ' + response.status);
      const face = new FontFace(f.family, await response.arrayBuffer(), { weight: f.weight || '400' });
      await face.load();
      self.fonts.add(face);
    } catch (e) {
      // The captions fall back to the system font. Gate G1 looks at the pixels to catch wrong shaping.
      post({ type: 'warning', code: 'font_missing', family: f.family });
    }
  }
}

function makeCaptionPainter(plan) {
  const W = plan.width;
  const size = Math.round(W * 0.056);
  const weight = plan.captionStyle === 'clean' ? 500 : plan.captionStyle === 'outline' ? 600 : 800;
  const maxWidth = W * 0.86;
  const segmenter = typeof Intl !== 'undefined' && Intl.Segmenter ? new Intl.Segmenter(plan.language.replace('_', '-'), { granularity: 'word' }) : null;
  const cache = new Map();

  function wrap(ctx, text) {
    const lines = [];
    for (const paragraph of text.split('\n')) {
      const tokens = segmenter ? Array.from(segmenter.segment(paragraph), (s) => s.segment) : paragraph.split(/(\s+)/);
      let line = '';
      for (const token of tokens) {
        const candidate = line + token;
        if (line && ctx.measureText(candidate.trim()).width > maxWidth) { lines.push(line.trim()); line = token.trimStart(); } else line = candidate;
      }
      if (line.trim()) lines.push(line.trim());
    }
    return lines;
  }

  return function paint(ctx, tMs) {
    const caption = plan.captions.find((c) => tMs >= c.startMs && tMs < c.endMs);
    if (!caption) return;
    ctx.save();
    ctx.filter = 'none';
    ctx.globalCompositeOperation = 'source-over';
    ctx.globalAlpha = 1;
    ctx.font = `${weight} ${size}px "${plan.font}", sans-serif`;
    ctx.direction = plan.rtl ? 'rtl' : 'ltr';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    let lines = cache.get(caption);
    if (!lines) { lines = wrap(ctx, caption.text); cache.set(caption, lines); }
    const lineHeight = size * 1.25;
    const baseY = plan.height * 0.82 - (lines.length - 1) * lineHeight;
    const x = W / 2;
    if (plan.captionStyle === 'clean') {
      let widest = 0;
      for (const l of lines) widest = Math.max(widest, ctx.measureText(l).width);
      const padX = size * 0.5, padY = size * 0.3;
      const top = baseY - size - padY, height = lines.length * lineHeight + padY * 2 - (lineHeight - size);
      ctx.fillStyle = 'rgba(0,0,0,0.5)';
      ctx.beginPath();
      ctx.roundRect(x - widest / 2 - padX, top, widest + padX * 2, height, size * 0.45);
      ctx.fill();
    }
    ctx.lineJoin = 'round';
    lines.forEach((text, i) => {
      const y = baseY + i * lineHeight;
      if (plan.captionStyle !== 'clean') {
        ctx.lineWidth = size * (plan.captionStyle === 'bold' ? 0.16 : 0.2);
        ctx.strokeStyle = '#000';
        ctx.strokeText(text, x, y);
      }
      ctx.fillStyle = '#fff';
      ctx.fillText(text, x, y);
    });
    ctx.restore();
  };
}

// ---------- drawing ----------

function drawStill(ctx, bitmap, seg, t, W, H, grade) {
  const scale = seg.scale0 + (seg.scale1 - seg.scale0) * t;
  const shift = seg.x0 + (seg.x1 - seg.x0) * t;
  const cover = Math.max(W / bitmap.width, H / bitmap.height);
  const w = bitmap.width * cover * scale, h = bitmap.height * cover * scale;
  ctx.filter = grade.filter;
  ctx.drawImage(bitmap, (W - w) / 2 + shift * W, (H - h) / 2, w, h);
  ctx.filter = 'none';
}

function applyTint(ctx, grade, W, H) {
  if (!grade.tint) return;
  ctx.save();
  ctx.globalCompositeOperation = 'soft-light';
  ctx.globalAlpha = 0.18;
  ctx.fillStyle = grade.tint;
  ctx.fillRect(0, 0, W, H);
  ctx.restore();
}

const VIDEO_CODECS = ['avc1.640028', 'avc1.4d0028', 'avc1.42001f'];

async function pickVideoConfig(plan) {
  const base = { width: plan.width, height: plan.height, framerate: plan.fps, bitrate: plan.width * plan.height > 600000 ? 4_000_000 : 2_500_000, latencyMode: 'quality', avc: { format: 'avc' } };
  for (const hw of ['prefer-hardware', 'no-preference']) {
    for (const codec of VIDEO_CODECS) {
      const config = { ...base, codec, hardwareAcceleration: hw };
      const support = await VideoEncoder.isConfigSupported(config);
      if (support.supported) return { config: support.config || config, hardware: hw === 'prefer-hardware' };
    }
  }
  throw new RenderError('no_video_encoder', 'No H.264 encoder is available in this browser');
}

// ---------- the render ----------

async function run({ plan, assets, done, audio }) {
  if (typeof VideoEncoder === 'undefined' || typeof OffscreenCanvas === 'undefined') throw new RenderError('unsupported');
  await loadFonts(plan.fonts);

  const W = plan.width, H = plan.height, fps = plan.fps;
  const canvas = new OffscreenCanvas(W, H);
  const ctx = canvas.getContext('2d', { alpha: false });
  const paintCaption = makeCaptionPainter(plan);
  const encoderChoice = await pickVideoConfig(plan);

  const totalFrames = Math.max(1, Math.round((plan.totalMs * fps) / 1000));
  const groupFrames = (group) => group.segments.reduce((sum, s) => sum + (Math.round(((s.startMs + s.durationMs) * fps) / 1000) - Math.round((s.startMs * fps) / 1000)), 0);
  const stored = new Map();
  let framesDone = 0;
  for (const group of plan.groups) {
    const buffer = done && done[group.index];
    if (buffer) { stored.set(group.index, new Uint8Array(buffer)); framesDone += groupFrames(group); }
  }
  const progress = (phase) => post({ type: 'progress', phase, fraction: Math.min(0.97, framesDone / totalFrames * 0.97) });
  progress('encoding');

  async function encodeGroup(group) {
    const packets = [];
    let config = null;
    let failure = null;
    const encoder = new VideoEncoder({
      output: (chunk, meta) => {
        const data = new Uint8Array(chunk.byteLength);
        chunk.copyTo(data);
        packets.push({ t: chunk.timestamp, d: chunk.duration || Math.round(1e6 / fps), key: chunk.type === 'key', data });
        const dc = meta && meta.decoderConfig;
        if (dc && !config) config = { codec: dc.codec, w: dc.codedWidth, h: dc.codedHeight, desc: dc.description ? b64(new Uint8Array(dc.description.buffer ? dc.description.buffer : dc.description)) : null, hardware: encoderChoice.hardware };
      },
      error: (e) => { failure = e; },
    });
    encoder.configure(encoderChoice.config);

    let first = true;
    async function emit(frameIndex) {
      if (failure) throw new RenderError('encoder_failed', String(failure.message || failure));
      while (encoder.encodeQueueSize > 6) await sleep(4);
      const frame = new VideoFrame(canvas, { timestamp: Math.round((frameIndex * 1e6) / fps), duration: Math.round(1e6 / fps) });
      encoder.encode(frame, { keyFrame: first || frameIndex % (fps * 2) === 0 });
      frame.close();
      first = false;
      framesDone++;
      if (framesDone % 5 === 0) progress('encoding');
    }

    for (const seg of group.segments) {
      const startF = Math.round((seg.startMs * fps) / 1000);
      const endF = Math.round(((seg.startMs + seg.durationMs) * fps) / 1000);
      if (!assets[seg.asset]) throw new RenderError('missing_asset', seg.asset);
      const blob = new Blob([assets[seg.asset]]);
      if (seg.kind === 'still') {
        const bitmap = await createImageBitmap(blob);
        try {
          for (let f = startF; f < endF; f++) {
            ctx.fillStyle = '#000';
            ctx.fillRect(0, 0, W, H);
            drawStill(ctx, bitmap, seg, (f - startF) / Math.max(1, endF - startF - 1), W, H, plan.grade);
            applyTint(ctx, plan.grade, W, H);
            paintCaption(ctx, (f * 1000) / fps);
            await emit(f);
          }
        } finally { bitmap.close(); }
      } else {
        // A clip is decoded at the output size: resizing YUV frames after decoding is a slow path in Chrome.
        const input = new Input({ source: new BlobSource(blob), formats: ALL_FORMATS });
        const track = await input.getPrimaryVideoTrack();
        if (!track) throw new RenderError('clip_unreadable', seg.asset);
        const length = await track.computeDuration();
        const sink = new CanvasSink(track, { width: W, height: H, fit: 'cover' });
        const stamps = [];
        for (let f = startF; f < endF; f++) stamps.push(Math.min((f - startF) / fps, Math.max(0, length - 0.001)));
        let f = startF;
        for await (const wrapped of sink.canvasesAtTimestamps(stamps)) {
          if (wrapped) {
            ctx.filter = plan.grade.filter;
            ctx.drawImage(wrapped.canvas, 0, 0, W, H);
            ctx.filter = 'none';
            applyTint(ctx, plan.grade, W, H);
          }
          paintCaption(ctx, (f * 1000) / fps);
          await emit(f++);
        }
      }
    }
    await encoder.flush();
    encoder.close();
    if (failure) throw new RenderError('encoder_failed', String(failure.message || failure));
    if (!config) throw new RenderError('encoder_failed', 'no decoder config');
    return packGroup(packets, config);
  }

  for (const group of plan.groups) {
    if (stored.has(group.index)) continue;
    const packed = await encodeGroup(group);
    stored.set(group.index, packed);
    const copy = packed.slice();
    post({ type: 'group', index: group.index, data: copy.buffer }, [copy.buffer]);
  }

  // ---- join all groups into one MP4 ----
  post({ type: 'progress', phase: 'joining', fraction: 0.97 });
  const ordered = plan.groups.map((g) => unpackGroup(stored.get(g.index)));
  const first = ordered[0].config;
  for (const g of ordered) {
    // Groups from different runs must share the same encoder settings, or the player would misread them.
    if (g.config.codec !== first.codec || g.config.desc !== first.desc) throw new RenderError('config_mismatch');
  }

  const output = new Output({ format: new Mp4OutputFormat({ fastStart: 'in-memory' }), target: new BufferTarget() });
  const videoSource = new EncodedVideoPacketSource('avc');
  output.addVideoTrack(videoSource, { frameRate: fps });
  let audioSource = null;
  if (audio) {
    let codec = null;
    for (const candidate of ['aac', 'opus']) {
      try { if (await canEncodeAudio(candidate, { numberOfChannels: 1, sampleRate: audio.sampleRate, bitrate: 96000 })) { codec = candidate; break; } } catch (e) { /* try the next codec */ }
    }
    if (!codec) throw new RenderError('no_audio_encoder', 'No audio encoder is available in this browser');
    audioSource = new AudioSampleSource({ codec, bitrate: 96000 });
    output.addAudioTrack(audioSource);
  }
  await output.start();

  const meta = { decoderConfig: { codec: first.codec, codedWidth: first.w, codedHeight: first.h, ...(first.desc ? { description: unb64(first.desc) } : {}) } };
  let sentFirst = false;
  for (const g of ordered) {
    for (const p of g.packets) {
      const packet = new EncodedPacket(p.data, p.key ? 'key' : 'delta', p.t / 1e6, p.d / 1e6);
      await videoSource.add(packet, sentFirst ? undefined : meta);
      sentFirst = true;
    }
  }
  videoSource.close();

  if (audioSource) {
    const samples = new Float32Array(audio.data);
    const chunk = audio.sampleRate; // one second at a time keeps each encode small
    for (let offset = 0; offset < samples.length; offset += chunk) {
      const part = samples.subarray(offset, Math.min(offset + chunk, samples.length));
      const sample = new AudioSample({ data: part, format: 'f32-planar', numberOfChannels: 1, sampleRate: audio.sampleRate, timestamp: offset / audio.sampleRate });
      await audioSource.add(sample);
      sample.close();
    }
    audioSource.close();
  }

  await output.finalize();
  const buffer = output.target.buffer;
  post({ type: 'done', data: buffer }, [buffer]);
}
