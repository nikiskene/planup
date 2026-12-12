export type Quality = 'quality' | 'balanced' | 'smallest';
export const presets = {
  quality: { label: 'High quality', crf: 25, edge: 1920, audio: '128k', dpi: 150, jpeg: 0.8 },
  balanced: { label: 'Balanced', crf: 30, edge: 1280, audio: '96k', dpi: 120, jpeg: 0.65 },
  smallest: { label: 'Smallest file', crf: 35, edge: 854, audio: '64k', dpi: 90, jpeg: 0.45 },
} as const;
export const MAX_INPUT_BYTES = 250 * 1024 * 1024;
export function fileKind(file: Pick<File, 'name' | 'type' | 'size'>): 'pdf' | 'video' {
  if (!file.size) throw new Error('This file is empty. Choose another file.');
  if (file.size > MAX_INPUT_BYTES) throw new Error('Choose a file under 250 MB for browser processing.');
  if (/\.pdf$/i.test(file.name) || file.type === 'application/pdf') return 'pdf';
  if (/\.(mp4|mov|m4v|webm|mkv|avi)$/i.test(file.name) || file.type.startsWith('video/')) return 'video';
  throw new Error('Choose a PDF or video file.');
}
export function videoArgs(input: string, quality: Quality): string[] {
  const p = presets[quality];
  return ['-i', input, '-map', '0:v:0', '-map', '0:a:0?', '-sn', '-dn',
    '-vf', `scale=w='min(${p.edge},iw)':h='min(${p.edge},ih)':force_original_aspect_ratio=decrease:force_divisible_by=2,fps=30`,
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', String(p.crf), '-pix_fmt', 'yuv420p',
    '-c:a', 'aac', '-b:a', p.audio, '-map_metadata', '-1', '-movflags', '+faststart', '-y', 'compressed.mp4'];
}
export function formatSize(bytes: number): string {
  return bytes < 1024 * 1024 ? `${(bytes / 1024).toFixed(1)} KB` : `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}
export function downloadName(name: string, ext: string): string {
  return `${name.replace(/\.[^.]+$/, '') || 'file'}-compressed.${ext}`;
}
