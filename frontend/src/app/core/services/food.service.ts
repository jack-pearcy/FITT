import { inject, Injectable } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { catchError, map, Observable, of, throwError } from 'rxjs';
import { apiProblem } from '../api-problem';
import {
  BarcodeAnswer,
  BarcodeType,
  Food,
  FoodSummary,
  OwnFood,
  OwnFoodRequest
} from '../../features/food/models/food.model';

// A delete sent again after a lost answer gets a 404. The row is gone, which is what
// was asked for, so that is no error.
export function goneIsDone(error: unknown): Observable<void> {
  return apiProblem(error).status === 404 ? of(undefined) : throwError(() => error);
}

// Foods to pick from: the shared ones, the user's own, and a barcode.
@Injectable({ providedIn: 'root' })
export class FoodService {

  private readonly http = inject(HttpClient);

  // The user's own foods first, then plain ones, then brands. 2 to 100 characters.
  search(userId: number, text: string, limit = 25): Observable<FoodSummary[]> {
    return this.http.get<{ foods: FoodSummary[] }>(
      `${this.base(userId)}/foods/search`,
      { params: { q: text, limit } }
    ).pipe(map(found => found.foods));
  }

  // Null when the food is no longer there.
  getFood(userId: number, ref: string): Observable<Food | null> {
    return this.http.get<Food>(`${this.base(userId)}/foods/${encodeURIComponent(ref)}`).pipe(
      catchError((error: unknown) =>
        apiProblem(error).status === 404 ? of(null) : throwError(() => error))
    );
  }

  // A 503 stays an error: nobody could be asked, which is not the same as unknown.
  findBarcode(userId: number, digits: string, symbology: BarcodeType): Observable<BarcodeAnswer> {
    return this.http.get<Food>(
      `${this.base(userId)}/foods/barcode/${encodeURIComponent(digits)}`,
      { params: { symbology } }
    ).pipe(
      map((food): BarcodeAnswer => ({ food })),
      catchError((error: unknown) => {
        const { code, gtin } = apiProblem(error);
        return code === 'BARCODE_UNKNOWN' ? of({ food: null, gtin }) : throwError(() => error);
      })
    );
  }

  // -- Own foods --

  listOwnFoods(userId: number): Observable<OwnFood[]> {
    return this.http.get<{ foods: OwnFood[] }>(`${this.base(userId)}/my-foods`)
      .pipe(map(own => own.foods));
  }

  // A known client id answers with the food as it was first stored, so a form that
  // was changed after a lost answer has to follow with updateOwnFood.
  createOwnFood(userId: number, food: OwnFoodRequest): Observable<OwnFood> {
    return this.http.post<OwnFood>(`${this.base(userId)}/my-foods`, food);
  }

  // Replaces every field.
  updateOwnFood(userId: number, foodId: number, food: OwnFoodRequest): Observable<OwnFood> {
    return this.http.put<OwnFood>(`${this.base(userId)}/my-foods/${foodId}`, food);
  }

  deleteOwnFood(userId: number, foodId: number): Observable<void> {
    return this.http.delete<void>(`${this.base(userId)}/my-foods/${foodId}`).pipe(catchError(goneIsDone));
  }

  // -- Favorites --

  // The refs of every starred food, newest first.
  listFavorites(userId: number): Observable<string[]> {
    return this.http.get<{ refs: string[] }>(`${this.base(userId)}/favorites`)
      .pipe(map(favorites => favorites.refs));
  }

  setFavorite(userId: number, ref: string, favorite: boolean): Observable<void> {
    const url = `${this.base(userId)}/favorites/${encodeURIComponent(ref)}`;
    return favorite ? this.http.put<void>(url, null) : this.http.delete<void>(url);
  }

  private base(userId: number): string {
    return `/api/users/${userId}/nutrition`;
  }
}
