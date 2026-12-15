'use strict';
function tracks(clips) {
  let offset = 0, chapters = 'WEBVTT\n\n', captions = chapters;
  const stamp = ms => new Date(ms).toISOString().slice(11, 23);
  const escape = text => text.trim().replace(/\s+/g, ' ').replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  for (const {title, caption, duration} of clips) {
    if (!title.trim() || !Number.isSafeInteger(duration) || duration <= 0 || offset + duration >= 86400000) {
      throw new Error('Name each section and keep the total duration below 24 hours.');
    }
    const timing = stamp(offset) + ' --> ' + stamp(offset + duration) + '\n';
    chapters += timing + escape(title) + '\n\n';
    if (caption?.trim()) captions += timing + escape(caption) + '\n\n';
    offset += duration;
  }
  return {chapters, captions};
}

function projection(canvasStream, sound) {
  return [...canvasStream.getVideoTracks(), ...(sound?.getAudioTracks() || [])];
}

if (typeof module !== 'undefined') module.exports = {tracks, projection};
else installRecorder();

function installRecorder() {
  const field = id => document.getElementById(id);
  const source = field('source'), output = field('output'), menu = field('section');
  const canvas = document.createElement('canvas'), paint = canvas.getContext('2d');
  canvas.width = 1280;
  canvas.height = 720;
  const clips = [];
  let cancel;
  field('file').onchange = () => {
    if (source.src) URL.revokeObjectURL(source.src);
    const file = field('file').files[0];
    if (file) source.src = URL.createObjectURL(file);
    else source.removeAttribute('src');
  };
  menu.onchange = () => {
    const clip = clips[menu.selectedIndex - 1];
    field('title').value = clip?.title || '';
    field('caption').value = clip?.caption || '';
    field('record').textContent = clip ? 'Record replacement' : 'Record section';
  };
  function link(id, blob) {
    const a = field(id);
    if (a.href) URL.revokeObjectURL(a.href);
    a.href = URL.createObjectURL(blob);
  }
  function update() {
    output.hidden = true;
    field('result').pause();
    field('result').removeAttribute('src');
    menu.length = 1;
    clips.forEach(({title, duration}, i) => menu.add(new Option((i + 1) + '. ' + title + ' · ' + duration + ' ms')));
    menu.selectedIndex = 0;
    menu.onchange();
    field('export').disabled = !clips.length;
    const result = tracks(clips);
    for (const kind of ['captions', 'chapters']) link(kind, new Blob([result[kind]], {type: 'text/vtt'}));
    field('timeline').textContent = result.chapters;
  }
  async function capture(player, sound, play) {
    const stream = canvas.captureStream(30);
    const chunks = [];
    const recording = new MediaRecorder(new MediaStream(projection(stream, sound)), {mimeType: 'video/webm'});
    const done = new Promise((resolve, reject) => {
      recording.ondataavailable = event => chunks.push(event.data);
      recording.onerror = e => reject(e.error);
      recording.onstop = () => resolve(new Blob(chunks, {type: 'video/webm'}));
    });
    let animation;
    function draw() {
      if (player.readyState >= 2) {
        const scale = Math.min(canvas.width / player.videoWidth, canvas.height / player.videoHeight);
        const width = player.videoWidth * scale, height = player.videoHeight * scale;
        paint.fillRect(0, 0, canvas.width, canvas.height);
        paint.drawImage(player, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height);
      }
      animation = requestAnimationFrame(draw);
    }
    try {
      paint.fillRect(0, 0, canvas.width, canvas.height);
      draw();
      const start = performance.now();
      recording.start();
      await Promise.race([play(), done]);
      const duration = Math.round(performance.now() - start);
      recording.stop();
      const blob = await done;
      if (!blob.size) throw new Error('No recorded frames. Try a longer take.');
      return {blob, duration};
    } finally {
      cancelAnimationFrame(animation);
      if (recording.state !== 'inactive') recording.stop();
      player.pause();
      stream.getTracks().forEach(track => track.stop());
    }
  }
  function play(player, stoppable) {
    return new Promise((resolve, reject) => {
      cancel = stoppable ? resolve : () => reject(new Error('Export cancelled.'));
      player.onended = resolve;
      player.onerror = () => reject(new Error('Unreadable video. Choose a local projection export.'));
      player.play().catch(reject);
    });
  }
  async function run(task) {
    field('controls').disabled = true;
    source.controls = false;
    field('status').textContent = 'Preparing…';
    try {
      await task();
      field('status').textContent = 'Ready';
    } catch (error) {
      field('status').textContent = error.message;
    } finally {
      field('controls').disabled = false;
      field('stop').disabled = true;
      source.controls = true;
      source.pause();
      cancel = null;
    }
  }
  field('stop').onclick = () => cancel?.();
  field('record').onclick = () => run(async () => {
    const title = field('title').value.trim(), caption = field('caption').value.trim();
    if (!title || !source.videoWidth || source.ended) throw new Error('Choose a projection video, seek to the start and name the section.');
    source.pause();
    source.muted = true;
    const mic = field('microphone').checked ? await navigator.mediaDevices.getUserMedia({audio: true, video: false}) : null;
    try {
      field('stop').disabled = false;
      field('status').textContent = mic ? 'Recording projection and microphone' : 'Recording projection only';
      const clip = {title, caption, ...await capture(source, mic, () => play(source, true))};
      const next = clips.slice();
      const index = menu.selectedIndex ? menu.selectedIndex - 1 : clips.length;
      next[index] = clip;
      tracks(next);
      clips[index] = clip;
      update();
    } finally { mic?.getTracks().forEach(track => track.stop()); }
  });
  field('export').onclick = () => run(async () => {
    const player = document.createElement('video');
    const audio = new AudioContext();
    try {
      const destination = audio.createMediaStreamDestination();
      audio.createMediaElementSource(player).connect(destination);
      await audio.resume();
      field('stop').disabled = false;
      field('status').textContent = 'Combining sections in real time…';
      const {blob} = await capture(player, destination.stream, async () => {
        for (const clip of clips) {
          player.src = URL.createObjectURL(clip.blob);
          try { await play(player, false); }
          finally { URL.revokeObjectURL(player.src); }
        }
      });
      link('video', blob);
      field('result').src = field('video').href;
      output.hidden = false;
    } finally { await audio.close(); }
  });
}
