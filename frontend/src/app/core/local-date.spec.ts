import { describe, it, expect } from 'vitest';
import { addDays, dateAtNoon, isCalendarDate, localDate } from './local-date';

describe('local date', () => {

  it('is the day on the local clock, also just before and after midnight', () => {
    expect(localDate(new Date(2027, 0, 5, 0, 0))).toBe('2027-01-05');
    expect(localDate(new Date(2027, 0, 5, 23, 59))).toBe('2027-01-05');
  });

  it('adds days over the end of a month, a year and a leap day', () => {
    expect(addDays('2027-01-31', 1)).toBe('2027-02-01');
    expect(addDays('2027-01-01', -1)).toBe('2026-12-31');
    expect(addDays('2028-02-28', 1)).toBe('2028-02-29');
  });

  it('moves one day at a time through a whole year of clock changes', () => {
    let date = '2027-01-01';
    for (let i = 0; i < 365; i++) date = addDays(date, 1);
    expect(date).toBe('2028-01-01');
  });

  it('reads a date as a day here, not in UTC', () => {
    expect(dateAtNoon('2027-03-05').getDate()).toBe(5);
  });

  it('takes only days that exist', () => {
    expect(isCalendarDate('2028-02-29')).toBe(true);
    for (const text of ['2027-02-29', '2027-13-01', '2027-00-10', '2027-1-5', 'week', '', '2027-01-05T00:00']) {
      expect(isCalendarDate(text), text).toBe(false);
    }
  });
});
