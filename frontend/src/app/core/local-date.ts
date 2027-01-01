// A calendar day as the API writes it, such as "2027-01-05". Which day it is now
// depends on where the user is, so it comes from the local clock and never from
// toISOString, which is already tomorrow on a Californian evening.

export function localDate(moment: Date = new Date()): string {
  return [
    String(moment.getFullYear()).padStart(4, '0'),
    String(moment.getMonth() + 1).padStart(2, '0'),
    String(moment.getDate()).padStart(2, '0')
  ].join('-');
}

// Noon, so that a clock change in the night cannot move it to another day.
export function dateAtNoon(date: string): Date {
  const [year, month, day] = date.split('-').map(Number);
  return new Date(year, month - 1, day, 12);
}

export function addDays(date: string, days: number): string {
  const moment = dateAtNoon(date);
  moment.setDate(moment.getDate() + days);
  return localDate(moment);
}

// False for text that is no date, and for a day that does not exist (February 30).
export function isCalendarDate(text: string): boolean {
  return /^\d{4}-\d{2}-\d{2}$/.test(text) && localDate(dateAtNoon(text)) === text;
}
