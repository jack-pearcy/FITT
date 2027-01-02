import { describe, it, beforeEach, afterEach, expect } from 'vitest';
import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { RecipeRequest } from '../../features/food/models/food.model';
import { RecipeService } from './recipe.service';

describe('RecipeService', () => {

  const USER_ID = 42;
  const BASE = `/api/users/${USER_ID}/nutrition/recipes`;
  const chili: RecipeRequest = {
    clientId: 'c-1', kind: 'RECIPE', name: 'Chili', servings: 4, steps: null,
    items: [{ foodRef: 'usda:s1', quantity: 500, unit: 'G', unitLabel: null, estimated: false }]
  };

  let service: RecipeService;
  let http: HttpTestingController;
  let answer: unknown;

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    service = TestBed.inject(RecipeService);
    http = TestBed.inject(HttpTestingController);
  });

  afterEach(() => http.verify());

  it('lists both kinds, or the one asked for', () => {
    service.listRecipes(USER_ID).subscribe(value => { answer = value; });
    http.expectOne(BASE).flush({ recipes: [{ id: 1 }] });
    expect(answer).toEqual([{ id: 1 }]);

    service.listRecipes(USER_ID, 'MEAL').subscribe();
    http.expectOne(`${BASE}?kind=MEAL`).flush({ recipes: [] });
  });

  it('reads, creates, replaces and deletes one', () => {
    service.getRecipe(USER_ID, 1).subscribe();
    http.expectOne({ method: 'GET', url: `${BASE}/1` }).flush({});
    service.createRecipe(USER_ID, chili).subscribe();
    const created = http.expectOne({ method: 'POST', url: BASE });
    expect(created.request.body).toEqual(chili);
    created.flush({});
    service.updateRecipe(USER_ID, 1, chili).subscribe();
    const updated = http.expectOne({ method: 'PUT', url: `${BASE}/1` });
    expect(updated.request.body).toEqual(chili);
    updated.flush({});
    service.deleteRecipe(USER_ID, 1).subscribe();
    http.expectOne({ method: 'DELETE', url: `${BASE}/1` }).flush(null, { status: 404, statusText: 'Not Found' });
  });

  it('logs servings of one to a meal and answers with the new entries', () => {
    const log = { clientId: 'c-2', date: '2027-01-01', meal: 'DINNER', servings: 1.5 } as const;
    service.logRecipe(USER_ID, 1, log).subscribe(value => { answer = value; });
    const request = http.expectOne({ method: 'POST', url: `${BASE}/1/log` });
    expect(request.request.body).toEqual(log);
    request.flush({ entries: [{ id: 9 }] });
    expect(answer).toEqual([{ id: 9 }]);
  });
});
