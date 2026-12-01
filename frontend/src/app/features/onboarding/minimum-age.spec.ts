import { FormControl } from '@angular/forms';
import { latestBirthDate, minimumAge } from './minimum-age';

describe('minimum age', () => {
  const today = () => new Date(2026, 10, 15); // 15 November 2026, local time

  it('gives the same day 16 years back as the latest birth date', () => {
    expect(latestBirthDate(today())).toBe('2010-11-15');
  });

  it('turns 29 February with no match 16 years back into 28 February', () => {
    expect(latestBirthDate(new Date(2028, 1, 29))).toBe('2012-02-29');
    expect(latestBirthDate(new Date(2116, 1, 29))).toBe('2100-02-28');
  });

  it('accepts someone 16 today and refuses someone a day younger', () => {
    const validate = minimumAge(today);
    expect(validate(new FormControl('2010-11-15'))).toBeNull();
    expect(validate(new FormControl('2010-11-16'))).toEqual({ minimumAge: { years: 16 } });
  });

  it('leaves an empty value to the required check', () => {
    expect(minimumAge(today)(new FormControl(''))).toBeNull();
  });
});
