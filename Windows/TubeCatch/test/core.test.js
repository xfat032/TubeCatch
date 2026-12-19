const test = require('node:test');
const assert = require('node:assert/strict');
const { classifyError, parseProgressLine, sanitizeFilename, taskFolderName } = require('../src/main/core');
const { isBilibiliBlockedText, normalizeVideo, parseJsonLines } = require('../src/main/search-service');

test('sanitizeFilename removes Windows-invalid characters and limits length', () => {
  assert.equal(sanitizeFilename(' a/b:c*?"<>|\n title. '), 'a b c title');
  assert.equal(Array.from(sanitizeFilename('长'.repeat(200))).length, 120);
});

test('taskFolderName includes a stable short video id', () => {
  assert.equal(taskFolderName({ title: '视频/标题', videoId: 'BV1234567890', url: '' }), '视频 标题_BV1234567890');
});

test('parseProgressLine parses yt-dlp progress payload', () => {
  const result = parseProgressLine('TUBECATCH_PROGRESS:{"percent":" 42.5%","downloaded":"1024","total":"2048","totalEstimate":"0","speed":"1.2MiB/s","eta":"00:12"}');
  assert.equal(result.percent, 0.425);
  assert.equal(result.downloaded, 1024);
  assert.equal(result.total, 2048);
  assert.equal(result.speed, '1.2MiB/s');
});

test('classifyError separates bot check, proxy and fragment failures', () => {
  assert.equal(classifyError('Sign in to confirm you are not a bot', 1).category, 'platform');
  assert.equal(classifyError('Unable to connect to proxy', 1).category, 'network');
  assert.equal(classifyError('Unable to rename file x.mp4.part: No such file', 1).category, 'fragment');
});

test('normalizeVideo tolerates missing optional metadata', () => {
  const item = normalizeVideo({ bvid: 'BV1TEST', title: '<em class="keyword">测试</em>' }, 'bilibili');
  assert.equal(item.title, '测试');
  assert.equal(item.channel, '未知作者');
  assert.equal(item.duration, 0);
  assert.equal(item.url, 'https://www.bilibili.com/video/BV1TEST');
});

test('parseJsonLines ignores malformed rows', () => {
  const output = '{bad}\n{"id":"abc","title":"Video","url":"https://youtu.be/abc"}\n';
  assert.equal(parseJsonLines(output, 'youtube').length, 1);
});

test('Bilibili block detector recognizes HTTP 412 and risk-control code 352', () => {
  assert.equal(isBilibiliBlockedText('HTTP Error 412: Precondition Failed'), true);
  assert.equal(isBilibiliBlockedText('Request is rejected by server (352)'), true);
  assert.equal(isBilibiliBlockedText('HTTP Error 500'), false);
});
