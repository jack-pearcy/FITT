import { FormControl } from '@angular/forms';
import { latestBirthDate, minimumAge } from './minimum-age';

describe('minimum age', () => {
  const today = () => new Date(Date.UTC(2026, 10, 15, 12)); // midday 15 November 2026 UTC

  it('gives the same day 16 years back as the latest birth date', () => {
    expect(latestBirthDate(today())).toBe('2010-11-15');
  });

  it('keeps 29 February when the year 16 back has one, and makes it 28 February when not', () => {
    expect(latestBirthDate(new Date(Date.UTC(2028, 1, 29, 12)))).toBe('2012-02-29');
    expect(latestBirthDate(new Date(Date.UTC(2116, 1, 29, 12)))).toBe('2100-02-28');
  });

  it('accepts someone 16 today and refuses someone a day younger', () => {
    const validate = minimumAge(today);
    expect(validate(new FormControl('2010-11-15'))).toBeNull();
    expect(validate(new FormControl('2010-11-16'))).toEqual({ minimumAge: { years: 16 } });
  });

  it('takes today as the UTC day, whatever the browser time zone', () => {
    // 03:30 UTC on 1 December is still 30 November in the Americas.
    expect(latestBirthDate(new Date(Date.UTC(2026, 11, 1, 3, 30)))).toBe('2010-12-01');
  });

  it('leaves an empty value to the required check', () => {
    expect(minimumAge(today)(new FormControl(''))).toBeNull();
  });
});
