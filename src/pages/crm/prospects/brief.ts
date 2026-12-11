import type { Catalog, Filters } from '../../../lib/prospects';
const has = (text: string, phrase: string) =>
  new RegExp(`(^|[^\\p{L}\\p{N}])${phrase.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}([^\\p{L}\\p{N}]|$)`, 'iu').test(text);
// Deliberately transparent extraction: no model or inference about buying intent.
// Only the resulting editable filters are sent to LeadOcean.
export function prepareBrief(brief: string, catalog: Catalog): { filters: Filters; notes: string[] } {
  const text = brief.toLowerCase();
  const filters: Filters = { emailStatus: ['verified'] };
  const notes = ['Review the criteria below. Details that are not shown as filters will not affect the search.'];
  const negation = /\b(not|excluding|exclude|except|without|nicht|keine?)\b/i.test(text);
  if (negation) {
    notes.push(
      'This briefing contains exclusions. Add excluded job titles below and check countries and keywords manually.',
    );
    return { filters, notes };
  }
  const aliases: Record<string, string[]> = {
    AT: ['austria', 'österreich'],
    DE: ['germany', 'deutschland'],
    CH: ['switzerland', 'schweiz'],
    GB: ['uk', 'united kingdom'],
    US: ['usa', 'united states', 'united states of america'],
    AE: ['uae', 'united arab emirates'],
    CN: ['china'],
    HK: ['hong kong'],
  };
  const countries = catalog.countries
    .filter((c) => has(text, c.label) || (aliases[c.value] || []).some((a) => has(text, a)))
    .map((c) => c.value);
  if (has(text, 'dach')) countries.push('AT', 'DE', 'CH');
  if (countries.length) filters.country = [...new Set(countries)];
  const roles = [
    'founder',
    'co-founder',
    'ceo',
    'cto',
    'cfo',
    'coo',
    'cmo',
    'chief executive officer',
    'managing director',
    'geschäftsführer',
    'owner',
    'president',
    'vice president',
    'head of marketing',
    'head of sales',
    'head of innovation',
    'innovation director',
    'hr director',
    'partner',
  ];
  const titles = roles.filter((role) => has(text, role) || has(text, role + 's'));
  if (titles.length) filters.title = titles.map((v) => (v === 'geschäftsführer' ? 'Geschäftsführer' : v));
  const range = text.match(/(?:with\s+|mit\s+)?([\d,]+)\s*[-–—]\s*([\d,]+)\s*(?:employees|staff|people|mitarbeiter)/i);
  if (range) {
    filters.minEmployees = Number(range[1].replace(/,/g, ''));
    filters.maxEmployees = Number(range[2].replace(/,/g, ''));
  }
  const sectors = [
    'manufacturing',
    'cybersecurity',
    'robotics',
    'artificial intelligence',
    'renewable energy',
    'fintech',
    'healthcare',
    'logistics',
    'hospitality',
    'real estate',
    'automotive',
    'biotechnology',
    'semiconductor',
    'construction',
    'software',
  ];
  const keywords = sectors.filter((v) => has(text, v));
  if (keywords.length) filters.companyKeywords = keywords;
  const exact = catalog.industries.filter((v) => has(text, v));
  if (exact.length) filters.industry = exact;
  if (!countries.length && !titles.length && !range && !keywords.length && !exact.length)
    notes.push('No supported criteria were recognised. Enter your audience filters manually before searching.');
  return { filters, notes };
}
