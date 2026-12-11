import { describe, it, expect } from 'vitest';
import { prepareBrief } from './brief';
const catalog = {
  countries: [
    { value: 'AT', label: 'Austria' },
    { value: 'DE', label: 'Germany' },
    { value: 'CH', label: 'Switzerland' },
    { value: 'US', label: 'United States' },
  ],
  industries: ['Manufacturing', 'Software Development'],
  seniority: [],
};
describe('reviewable briefing extraction', () => {
  it('extracts the example target without sending the prose as a literal query', () => {
    expect(
      prepareBrief(
        'Find founders and managing directors at manufacturing companies in Austria and Germany with 50–500 employees.',
        catalog,
      ).filters,
    ).toEqual({
      emailStatus: ['verified'],
      title: ['founder', 'managing director'],
      country: ['AT', 'DE'],
      minEmployees: 50,
      maxEmployees: 500,
      companyKeywords: ['manufacturing'],
      industry: ['Manufacturing'],
    });
  });
  it('supports DACH and refuses to guess negations or buying intent', () => {
    expect(prepareBrief('CEOs in DACH', catalog).filters.country).toEqual(['AT', 'DE', 'CH']);
    const negative = prepareBrief('Founders in Austria but not Germany', catalog);
    expect(negative.filters.country).toBeUndefined();
    expect(negative.notes.join(' ')).toContain('exclusions');
    expect(prepareBrief('People likely to buy my tour', catalog).notes.join(' ')).toContain('No supported criteria');
  });
});
