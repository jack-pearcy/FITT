import { describe, it, beforeEach, afterEach, expect, vi } from 'vitest';
import { TestBed } from '@angular/core/testing';
import { Observable } from 'rxjs';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { DiaryEntryChange, NewDiaryEntry } from '../../features/food/models/food.model';
import { CONFLICT_RETRY_MS, FoodDiaryService } from './food-diary.service';

describe('FoodDiaryService', () => {

  const USER_ID = 42;
  const BASE = `/api/users/${USER_ID}/nutrition`;
  const conflict = { status: 409, statusText: 'Conflict' };
  const banana: NewDiaryEntry = {
    clientId: 'c-1', date: '2027-01-01', meal: 'LUNCH', estimated: false,
    foodRef: 'usda:s09040', quantity: 1, unit: 'MEASURE', unitLabel: '1 medium'
  };
  const change: DiaryEntryChange = { date: '2027-01-01', meal: 'LUNCH', quantity: 2, unit: 'G', unitLabel: null };

  let service: FoodDiaryService;
  let http: HttpTestingController;
  let answer: unknown;
  let failure: unknown;

  const keep = {
    next: (value: unknown) => { answer = value; },
    error: (error: unknown) => { failure = error; }
  };

  beforeEach(() => {
    vi.useFakeTimers();
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    service = TestBed.inject(FoodDiaryService);
    http = TestBed.inject(HttpTestingController);
    answer = failure = undefined;
  });

  afterEach(() => {
    http.verify();
    vi.useRealTimers();
  });

  it('reads a day by its date', () => {
    service.getDay(USER_ID, '2027-01-01').subscribe(keep);
    http.expectOne({ method: 'GET', url: `${BASE}/diary/days/2027-01-01` }).flush({ date: '2027-01-01' });
    expect(answer).toEqual({ date: '2027-01-01' });
  });

  it('wraps new entries and unwraps the stored ones', () => {
    service.addEntries(USER_ID, [banana]).subscribe(keep);
    const request = http.expectOne({ method: 'POST', url: `${BASE}/diary/entries` });
    expect(request.request.body).toEqual({ entries: [banana] });
    request.flush({ entries: [{ id: 5 }] });
    expect(answer).toEqual([{ id: 5 }]);
  });

  it('sends the very same request again after a 409, since nothing was stored', () => {
    service.addEntries(USER_ID, [banana]).subscribe(keep);
    http.expectOne(() => true).flush(null, conflict);
    http.expectNone(() => true);
    vi.advanceTimersByTime(CONFLICT_RETRY_MS);

    const again = http.expectOne({ method: 'POST', url: `${BASE}/diary/entries` });
    expect(again.request.body).toEqual({ entries: [banana] });
    again.flush({ entries: [{ id: 5 }] });
    expect(answer).toEqual([{ id: 5 }]);
  });

  it.each<[string, () => Observable<unknown>]>([
    ['a delete', () => service.deleteEntry(USER_ID, 5)],
    ['a copy', () => service.copy(USER_ID, { clientId: 'c-2', fromDate: '2026-12-31', toDate: '2027-01-01' })]
  ])('sends %s again after a 409 too', (_, write) => {
    write().subscribe(keep);
    http.expectOne(() => true).flush(null, conflict);
    vi.advanceTimersByTime(CONFLICT_RETRY_MS);
    http.expectOne(() => true).flush({ entries: [] });
    expect(failure).toBeUndefined();
  });

  it('gives up after two more tries, and never repeats another error', () => {
    service.updateEntry(USER_ID, 5, change).subscribe(keep);
    for (let i = 0; i < 3; i++) {
      http.expectOne({ method: 'PUT', url: `${BASE}/diary/entries/5` }).flush(null, conflict);
      vi.advanceTimersByTime(CONFLICT_RETRY_MS);
    }
    expect(failure).toMatchObject({ status: 409 });

    service.updateEntry(USER_ID, 5, change).subscribe(keep);
    http.expectOne(() => true).flush(null, { status: 500, statusText: 'Error' });
    vi.advanceTimersByTime(CONFLICT_RETRY_MS);
    expect(failure).toMatchObject({ status: 500 });
  });

  it('a delete that was already done counts as done', () => {
    let done = false;
    service.deleteEntry(USER_ID, 5).subscribe({ ...keep, complete: () => { done = true; } });
    http.expectOne({ method: 'DELETE', url: `${BASE}/diary/entries/5` })
      .flush(null, { status: 404, statusText: 'Not Found' });
    expect(done).toBe(true);
    expect(failure).toBeUndefined();
  });

  it('copies a meal', () => {
    const copy = {
      clientId: 'c-2', fromDate: '2026-12-31', fromMeal: 'LUNCH', toDate: '2027-01-01', toMeal: 'DINNER'
    } as const;
    service.copy(USER_ID, copy).subscribe(keep);
    const request = http.expectOne({ method: 'POST', url: `${BASE}/diary/copy` });
    expect(request.request.body).toEqual(copy);
    request.flush({ entries: [] });
    expect(answer).toEqual([]);
  });

  it('reads suggestions and a summary with their query', () => {
    service.getSuggestions(USER_ID, 'DINNER', '2027-01-01').subscribe();
    http.expectOne(`${BASE}/diary/suggestions?meal=DINNER&date=2027-01-01`).flush({});
    service.getSummary(USER_ID, '2026-12-26', '2027-01-01').subscribe();
    http.expectOne(`${BASE}/diary/summary?from=2026-12-26&to=2027-01-01`).flush({});
  });

  it('reads, sets and clears the targets', () => {
    service.getTargets(USER_ID).subscribe();
    http.expectOne({ method: 'GET', url: `${BASE}/targets` }).flush({});
    service.setTargets(USER_ID, { proteinG: 170, carbsG: 270, fatG: 71 }).subscribe();
    const set = http.expectOne({ method: 'PUT', url: `${BASE}/targets` });
    expect(set.request.body).toEqual({ proteinG: 170, carbsG: 270, fatG: 71 });
    set.flush({});
    service.clearTargets(USER_ID).subscribe();
    http.expectOne({ method: 'DELETE', url: `${BASE}/targets` }).flush({});
  });
});
