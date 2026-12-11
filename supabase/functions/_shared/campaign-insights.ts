export const intents = [
  'interested',
  'question',
  'not_interested',
  'wrong_person',
  'timing',
  'unsubscribe',
  'auto_reply',
  'other',
] as const;
export function replyExcerpt(text: string): string {
  return text
    .split(
      /(?:^|\n)(?:On .{3,150}wrote:|Am .{3,150}schrieb|From:|Von:|Sent:|Gesendet:|_{5,}|-{3,}\s*Original)/i,
    )[0]
    .split('\n')
    .filter((line) => !/^\s*>/.test(line))
    .join('\n')
    .trim()
    .slice(0, 4000);
}
export function replyIntent(text: string): string {
  const s = replyExcerpt(text).toLowerCase();
  if (/\b(unsubscribe|remove me|stop emailing|do not contact|abmelden|keine weiteren)\b/.test(s))
    return 'unsubscribe';
  if (
    /\b(not interested|no thanks|no thank you|kein interesse|nicht interessiert|no budget|kein budget)\b/.test(
      s,
    )
  )
    return 'not_interested';
  if (/\b(wrong person|not responsible|nicht zuständig|falsche person|contact my colleague)\b/.test(s))
    return 'wrong_person';
  if (/\b(not now|later|next quarter|next year|später|naechstes jahr|nächstes jahr|bad timing)\b/.test(s))
    return 'timing';
  if (
    /\b(interested|sounds good|let.s talk|book a call|schedule a call|count me in|klingt gut|gerne|interesse)\b/.test(
      s,
    )
  )
    return 'interested';
  if (s.includes('?') || /\b(send more|more information|mehr information|how much|price|kosten)\b/.test(s))
    return 'question';
  return 'other';
}
export function copyFeatures(subject: string, body: string) {
  const words = body.trim().split(/\s+/).filter(Boolean).length;
  return {
    words,
    subjectLength: subject.length,
    questionSubject: subject.includes('?'),
    personalized: /{{\s*(first_name|name|company)\s*}}/.test(subject + ' ' + body),
    cta: /\b(book|schedule|calendar|meeting|call|termin|gespräch)\b/i.test(body)
      ? 'meeting'
      : /https?:\/\//i.test(body)
        ? 'link'
        : /\b(reply|let me know|interested|antwort|interesse)\b/i.test(body)
          ? 'reply'
          : 'unclear',
    lengthBand: words < 80 ? 'Under 80 words' : words <= 160 ? '80–160 words' : 'Over 160 words',
    urgency: /\b(deadline|last chance|limited|this week|today|nur noch|diese woche)\b/i.test(body),
  };
}
export function wilson(success: number, total: number): [number, number] | null {
  if (!total) return null;
  const p = success / total,
    z = 1.96,
    d = 1 + (z * z) / total,
    center = (p + (z * z) / (2 * total)) / d,
    half = (z * Math.sqrt((p * (1 - p) + (z * z) / (4 * total)) / total)) / d;
  return [Math.max(0, center - half), Math.min(1, center + half)];
}
export function redact(text: string) {
  return text
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '[email]')
    .replace(/https?:\/\/[^\s<>]+/gi, '[link]')
    .replace(/(?:\+\d[\d ()-]{7,}\d)/g, '[phone]');
}
