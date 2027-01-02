import { describe, it, beforeEach, afterEach, expect } from 'vitest';
import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { Food, OwnFoodRequest } from '../../features/food/models/food.model';
import { FoodService } from './food.service';

describe('FoodService', () => {

  const USER_ID = 42;
  const BASE = `/api/users/${USER_ID}/nutrition`;
  const banana = { ref: 'usda:s09040', name: 'Banana' } as Food;
  const notFound = { status: 404, statusText: 'Not Found' };

  let service: FoodService;
  let http: HttpTestingController;
  let answer: unknown;
  let failure: unknown;

  const keep = {
    next: (value: unknown) => { answer = value; },
    error: (error: unknown) => { failure = error; }
  };

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    service = TestBed.inject(FoodService);
    http = TestBed.inject(HttpTestingController);
    answer = failure = undefined;
  });

  afterEach(() => http.verify());

  it('search sends the text as typed and unwraps the foods', () => {
    service.search(USER_ID, 'mac & cheese').subscribe(keep);

    const request = http.expectOne(r => r.url === `${BASE}/foods/search`);
    expect(request.request.params.get('q')).toBe('mac & cheese');
    expect(request.request.params.get('limit')).toBe('25');
    request.flush({ foods: [banana] });
    expect(answer).toEqual([banana]);
  });

  it('getFood answers with the food, and with null when it is gone', () => {
    service.getFood(USER_ID, banana.ref).subscribe(keep);
    http.expectOne(`${BASE}/foods/usda%3As09040`).flush(banana);
    expect(answer).toEqual(banana);

    service.getFood(USER_ID, 'mine:3').subscribe(keep);
    http.expectOne(`${BASE}/foods/mine%3A3`).flush(null, notFound);
    expect(answer).toBeNull();
  });

  it('getFood keeps any other error an error', () => {
    service.getFood(USER_ID, banana.ref).subscribe(keep);
    http.expectOne(() => true).flush(null, { status: 500, statusText: 'Error' });
    expect(failure).toBeDefined();
  });

  it('findBarcode tells a found food, an unknown code and a lookup that could not be made apart', () => {
    service.findBarcode(USER_ID, '012345678905', 'UPCA').subscribe(keep);
    const request = http.expectOne(r => r.url === `${BASE}/foods/barcode/012345678905`);
    expect(request.request.params.get('symbology')).toBe('UPCA');
    request.flush(banana);
    expect(answer).toEqual({ food: banana });

    service.findBarcode(USER_ID, '012345678905', 'UPCA').subscribe(keep);
    http.expectOne(() => true).flush(
      { properties: { code: 'BARCODE_UNKNOWN', gtin: '00012345678905' } }, notFound);
    expect(answer).toEqual({ food: null, gtin: '00012345678905' });

    service.findBarcode(USER_ID, '012345678905', 'UPCA').subscribe(keep);
    http.expectOne(() => true).flush(
      { properties: { code: 'BARCODE_UNAVAILABLE' } }, { status: 503, statusText: 'Unavailable' });
    expect(failure).toBeDefined();
  });

  it('own foods are listed, created, replaced and deleted on their own routes', () => {
    const typed = { clientId: 'c', name: 'Bread', nutrients: { kcal: 110 } } as OwnFoodRequest;

    service.listOwnFoods(USER_ID).subscribe(keep);
    http.expectOne({ method: 'GET', url: `${BASE}/my-foods` }).flush({ foods: [{ id: 3 }] });
    expect(answer).toEqual([{ id: 3 }]);

    service.createOwnFood(USER_ID, typed).subscribe();
    const created = http.expectOne({ method: 'POST', url: `${BASE}/my-foods` });
    expect(created.request.body).toEqual(typed);
    created.flush({ id: 3 });

    service.updateOwnFood(USER_ID, 3, typed).subscribe();
    const updated = http.expectOne({ method: 'PUT', url: `${BASE}/my-foods/3` });
    expect(updated.request.body).toEqual(typed);
    updated.flush({ id: 3 });

    service.deleteOwnFood(USER_ID, 3).subscribe();
    http.expectOne({ method: 'DELETE', url: `${BASE}/my-foods/3` }).flush(null);
  });

  it('a delete that was already done counts as done', () => {
    let done = false;
    service.deleteOwnFood(USER_ID, 3).subscribe({ ...keep, complete: () => { done = true; } });
    http.expectOne(() => true).flush(null, notFound);
    expect(done).toBe(true);
    expect(failure).toBeUndefined();
  });

  it('favorites are listed by ref, starred with PUT and unstarred with DELETE', () => {
    service.listFavorites(USER_ID).subscribe(keep);
    http.expectOne(`${BASE}/favorites`).flush({ refs: [banana.ref] });
    expect(answer).toEqual([banana.ref]);

    service.setFavorite(USER_ID, banana.ref, true).subscribe();
    http.expectOne({ method: 'PUT', url: `${BASE}/favorites/usda%3As09040` }).flush(null);
    service.setFavorite(USER_ID, banana.ref, false).subscribe();
    http.expectOne({ method: 'DELETE', url: `${BASE}/favorites/usda%3As09040` }).flush(null);
  });
});
