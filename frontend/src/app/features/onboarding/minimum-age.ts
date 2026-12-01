import { AbstractControl, ValidationErrors, ValidatorFn } from '@angular/forms';

// The youngest age FITT accepts, matching the server's @MinimumAge(years = 16)
// on the biometrics request, so the form refuses what the server would.
export const MINIMUM_AGE_YEARS = 16;

// The latest date of birth that is old enough on `today`, as yyyy-MM-dd in the
// browser's own calendar day: the same day 16 years back. A 29 February with
// no match that year becomes 28 February, as Java's LocalDate.minusYears does.
export function latestBirthDate(today: Date = new Date()): string {
  const year = today.getFullYear() - MINIMUM_AGE_YEARS;
  const month = today.getMonth();
  const lastDayOfMonth = new Date(year, month + 1, 0).getDate();
  const day = Math.min(today.getDate(), lastDayOfMonth);
  return [year, month + 1, day].map((n, i) => String(n).padStart(i === 0 ? 4 : 2, '0')).join('-');
}

// Refuses a date of birth later than latestBirthDate. An empty value is left
// to Validators.required. yyyy-MM-dd strings sort the same way the days do.
export function minimumAge(today: () => Date = () => new Date()): ValidatorFn {
  return (control: AbstractControl): ValidationErrors | null => {
    const value = control.value as string;
    if (!value) return null;
    return value > latestBirthDate(today()) ? { minimumAge: { years: MINIMUM_AGE_YEARS } } : null;
  };
}
