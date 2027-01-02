import { inject, Injectable } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { catchError, map, Observable } from 'rxjs';
import { retryConflict } from './food-diary.service';
import { goneIsDone } from './food.service';
import {
  DiaryEntry,
  Recipe,
  RecipeKind,
  RecipeLog,
  RecipeRequest,
  RecipeSummary
} from '../../features/food/models/food.model';

// Recipes and saved meals.
@Injectable({ providedIn: 'root' })
export class RecipeService {

  private readonly http = inject(HttpClient);

  // By name. Without a kind, both.
  listRecipes(userId: number, kind?: RecipeKind): Observable<RecipeSummary[]> {
    return this.http.get<{ recipes: RecipeSummary[] }>(
      this.base(userId),
      { params: kind ? { kind } : {} }
    ).pipe(map(list => list.recipes));
  }

  getRecipe(userId: number, recipeId: number): Observable<Recipe> {
    return this.http.get<Recipe>(`${this.base(userId)}/${recipeId}`);
  }

  // A known client id answers with the recipe as it was first stored, so a form that
  // was changed after a lost answer has to follow with updateRecipe.
  createRecipe(userId: number, recipe: RecipeRequest): Observable<Recipe> {
    return this.http.post<Recipe>(this.base(userId), recipe);
  }

  // Replaces the whole recipe. Days that already have it keep their numbers.
  updateRecipe(userId: number, recipeId: number, recipe: RecipeRequest): Observable<Recipe> {
    return this.http.put<Recipe>(`${this.base(userId)}/${recipeId}`, recipe);
  }

  deleteRecipe(userId: number, recipeId: number): Observable<void> {
    return this.http.delete<void>(`${this.base(userId)}/${recipeId}`).pipe(catchError(goneIsDone));
  }

  // Adds a recipe as one entry, or each food of a saved meal.
  logRecipe(userId: number, recipeId: number, log: RecipeLog): Observable<DiaryEntry[]> {
    return this.http.post<{ entries: DiaryEntry[] }>(`${this.base(userId)}/${recipeId}/log`, log)
      .pipe(retryConflict(), map(logged => logged.entries));
  }

  private base(userId: number): string {
    return `/api/users/${userId}/nutrition/recipes`;
  }
}
