import { inject, Injectable } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { catchError, map, MonoTypeOperatorFunction, Observable, retry, throwError, timer } from 'rxjs';
import { apiProblem } from '../api-problem';
import { goneIsDone } from './food.service';
import {
  DiaryCopy,
  DiaryDay,
  DiaryEntry,
  DiaryEntryChange,
  DiarySummary,
  FoodSuggestions,
  FoodTargets,
  MacroTargets,
  Meal,
  NewDiaryEntry
} from '../../features/food/models/food.model';

export const CONFLICT_RETRY_MS = 300;

// A 409 on a diary write means another one was in the way and nothing was stored, so
// the same request goes out again, twice at most.
export function retryConflict<T>(): MonoTypeOperatorFunction<T> {
  return retry({
    count: 2,
    delay: error =>
      apiProblem(error).status === 409 ? timer(CONFLICT_RETRY_MS) : throwError(() => error)
  });
}

// What was eaten, day by day.
@Injectable({ providedIn: 'root' })
export class FoodDiaryService {

  private readonly http = inject(HttpClient);

  // A day with nothing logged is not an error.
  getDay(userId: number, date: string): Observable<DiaryDay> {
    return this.http.get<DiaryDay>(`${this.base(userId)}/diary/days/${date}`);
  }

  // 1 to 50 entries, all or none, answered in the order sent. A known client id
  // answers with what was stored first, so an entry that was changed after a lost
  // answer has to follow with updateEntry.
  addEntries(userId: number, entries: NewDiaryEntry[]): Observable<DiaryEntry[]> {
    return this.http.post<{ entries: DiaryEntry[] }>(`${this.base(userId)}/diary/entries`, { entries })
      .pipe(retryConflict(), map(added => added.entries));
  }

  updateEntry(userId: number, entryId: number, change: DiaryEntryChange): Observable<DiaryEntry> {
    return this.http.put<DiaryEntry>(`${this.base(userId)}/diary/entries/${entryId}`, change)
      .pipe(retryConflict());
  }

  deleteEntry(userId: number, entryId: number): Observable<void> {
    return this.http.delete<void>(`${this.base(userId)}/diary/entries/${entryId}`)
      .pipe(retryConflict(), catchError(goneIsDone));
  }

  // The numbers are copied as they are. Empty when there was nothing to copy.
  copy(userId: number, copy: DiaryCopy): Observable<DiaryEntry[]> {
    return this.http.post<{ entries: DiaryEntry[] }>(`${this.base(userId)}/diary/copy`, copy)
      .pipe(retryConflict(), map(copied => copied.entries));
  }

  getSuggestions(userId: number, meal: Meal, date: string): Observable<FoodSuggestions> {
    return this.http.get<FoodSuggestions>(
      `${this.base(userId)}/diary/suggestions`,
      { params: { meal, date } }
    );
  }

  // Both dates included, at most 92 days.
  getSummary(userId: number, from: string, to: string): Observable<DiarySummary> {
    return this.http.get<DiarySummary>(`${this.base(userId)}/diary/summary`, { params: { from, to } });
  }

  // -- Targets --

  getTargets(userId: number): Observable<FoodTargets> {
    return this.http.get<FoodTargets>(`${this.base(userId)}/targets`);
  }

  setTargets(userId: number, targets: MacroTargets): Observable<FoodTargets> {
    return this.http.put<FoodTargets>(`${this.base(userId)}/targets`, targets);
  }

  // Back to what the server suggests.
  clearTargets(userId: number): Observable<FoodTargets> {
    return this.http.delete<FoodTargets>(`${this.base(userId)}/targets`);
  }

  private base(userId: number): string {
    return `/api/users/${userId}/nutrition`;
  }
}
