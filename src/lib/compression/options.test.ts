import { describe, expect, it } from 'vitest';
import { downloadName, fileKind, MAX_INPUT_BYTES, videoArgs } from './options';
describe('browser compression boundaries', () => {
  it('accepts a 60 MB video without requiring a MIME type', () => {
    expect(fileKind({ name: 'clip.MOV', type: '', size: 60 * 1024 * 1024 })).toBe('video');
  });
  it('rejects empty, unsupported and oversized inputs before loading an engine', () => {
    expect(() => fileKind({ name: 'clip.mp4', type: 'video/mp4', size: 0 })).toThrow(/empty/);
    expect(() => fileKind({ name: 'clip.mp4', type: 'video/mp4', size: MAX_INPUT_BYTES + 1 })).toThrow(/250 MB/);
    expect(() => fileKind({ name: 'data.zip', type: 'application/zip', size: 10 })).toThrow(/PDF or video/);
  });
  it('supports silent videos and never scales a small video up', () => {
    const args = videoArgs('input.mov', 'smallest');
    expect(args).toContain('0:a:0?');
    expect(args[args.indexOf('-vf') + 1]).toContain('min(854,iw)');
    expect(args[args.indexOf('-vf') + 1]).toContain('force_divisible_by=2');
    expect(args).toContain('yuv420p');
    expect(args[args.length - 1]).toBe('compressed.mp4');
  });
  it('uses the output format in the download name', () => {
    expect(downloadName('my.clip.MOV', 'mp4')).toBe('my.clip-compressed.mp4');
  });
});
