// AES-GCM envelopes bound to purpose and owner, with random IVs.
const encoder = new TextEncoder();
function base64(bytes: Uint8Array): string { return btoa(String.fromCharCode(...bytes)); }
function bytes(value: string) { return Uint8Array.from(atob(value), c => c.charCodeAt(0)); }
export function randomSecret(): string {
 return base64(crypto.getRandomValues(new Uint8Array(32))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
export async function digest(value: string): Promise<string> {
 return base64(new Uint8Array(await crypto.subtle.digest('SHA-256', encoder.encode(value)))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
export async function encryptionKey(value: string): Promise<CryptoKey> {
 const raw = bytes(value);
 if (raw.length !== 32) throw new Error('Mailbox encryption key must be 32 bytes');
 return crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt']);
}
export async function seal(value: string, key: CryptoKey, binding: string): Promise<string> {
 const iv = crypto.getRandomValues(new Uint8Array(12));
 const encrypted = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: encoder.encode(binding) }, key, encoder.encode(value)));
 let encoded = '';
 for (let i = 0; i < encrypted.length; i += 8192) encoded += String.fromCharCode(...encrypted.subarray(i, i + 8192));
 return `v1.${base64(iv)}.${btoa(encoded)}`;
}
export async function unseal(value: string, key: CryptoKey, binding: string): Promise<string> {
 const [version, iv, encrypted, extra] = value.split('.');
 if (version !== 'v1' || !iv || !encrypted || extra) throw new Error('Invalid encrypted mailbox value');
 const decrypted = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes(iv), additionalData: encoder.encode(binding) }, key, bytes(encrypted));
 return new TextDecoder().decode(decrypted);
}
