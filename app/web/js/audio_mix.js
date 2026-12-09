// Mixes the narration, the character lines and the optional background sound into one mono track.
// It runs on the page, not in the render worker, because Web Audio does not exist in workers.
// UNPROVEN until gate G1 (a library track and a user file mixed under the narration, on the Redmi A5).
(function () {
  const SAMPLE_RATE = 48000;

  // decodeAudioData takes ownership of the buffer it is given, so it gets a copy.
  async function decode(ctx, assets, ref) {
    const source = assets[ref];
    if (!source) throw new Error('missing audio asset ' + ref);
    return ctx.decodeAudioData(source.slice(0));
  }

  // events: [{asset, offsetMs, durationMs}]; sound: {asset, volume 0..1, fadeMs} or null.
  // Returns {sampleRate, data: ArrayBuffer of Float32 samples} or null when there is nothing to mix.
  window.videoMillaMixAudio = async function (events, sound, totalMs, assets) {
    if ((!events || events.length === 0) && !sound) return null;
    const totalSec = totalMs / 1000;
    const ctx = new OfflineAudioContext(1, Math.max(1, Math.ceil(totalSec * SAMPLE_RATE)), SAMPLE_RATE);

    for (const ev of events || []) {
      const buffer = await decode(ctx, assets, ev.asset);
      const node = ctx.createBufferSource();
      node.buffer = buffer;
      node.connect(ctx.destination);
      const start = ev.offsetMs / 1000;
      node.start(start);
      // A voice never plays past its own slot, so voices cannot overlap the next shot.
      if (ev.durationMs > 0) node.stop(start + ev.durationMs / 1000);
    }

    if (sound) {
      const buffer = await decode(ctx, assets, sound.asset);
      const node = ctx.createBufferSource();
      node.buffer = buffer;
      node.loop = true; // a short track loops; a long one is cut at the end of the video
      const gain = ctx.createGain();
      const fade = Math.min(sound.fadeMs / 1000, totalSec);
      gain.gain.setValueAtTime(sound.volume, 0);
      gain.gain.setValueAtTime(sound.volume, Math.max(0, totalSec - fade));
      gain.gain.linearRampToValueAtTime(0, totalSec);
      node.connect(gain);
      gain.connect(ctx.destination);
      node.start(0);
      node.stop(totalSec);
    }

    const rendered = await ctx.startRendering();
    return { sampleRate: SAMPLE_RATE, data: rendered.getChannelData(0).slice().buffer };
  };
})();
