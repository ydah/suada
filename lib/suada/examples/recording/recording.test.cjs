'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {tracks, projection} = require('./recording.js');

test('retaking a section shifts later chapters and captions without altering other clips', () => {
  const clips = [
    {title: 'Intro', duration: 1000, caption: 'Hi'},
    {title: 'Demo', duration: 2400, caption: '1 < 2'},
    {title: 'End', duration: 700, caption: 'Bye'}
  ];
  assert.match(tracks(clips).chapters, /00:00:03.400 --> 00:00:04.100\nEnd/);
  clips[1] = {title: 'Demo', duration: 1200, caption: '2 > 1'};
  const {chapters, captions} = tracks(clips);
  assert.match(chapters, /00:00:02.200 --> 00:00:02.900\nEnd/);
  assert.match(captions, /00:00:02.200 --> 00:00:02.900\nBye/);
  assert.match(captions, /2 &gt; 1/);
  assert.doesNotMatch(captions, /Demo|1 &lt; 2/);
  assert.throws(() => tracks([{duration: 0, title: 'Bad'}]));
});

test('the capture contains only projection video and deliberately selected audio', () => {
  const projectionVideo = {kind: 'video'}, microphone = {kind: 'audio'};
  const source = {getVideoTracks: () => [projectionVideo], getAudioTracks: () => [{kind: 'other'}]};
  const selected = {getAudioTracks: () => [microphone]};
  assert.deepEqual(projection(source), [projectionVideo]);
  assert.deepEqual(projection(source, selected), [projectionVideo, microphone]);
});
