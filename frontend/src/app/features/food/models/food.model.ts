// The JSON of the food routes. A number the source of a food did not give is null,
// which is not the same as zero, so never fill it in.

// What the numbers of a food are for: 100 g, 100 ml, or one serving when nobody
// said what a serving weighs.
export type FoodBasis = 'G' | 'ML' | 'SERVING';

// MEASURE is one of the food's own measures, named by its label ("1 large").
// KCAL is for calories typed without a food, and never an amount of one.
export type FoodUnit =
  | 'G' | 'KG' | 'OZ' | 'LB' | 'ML' | 'L' | 'TSP' | 'TBSP' | 'FL_OZ' | 'CUP'
  | 'MEASURE' | 'SERVING' | 'KCAL';

// In the order they are shown.
export const NUTRIENTS = [
  'kcal', 'proteinG', 'carbsG', 'fatG', 'fiberG', 'sugarG', 'saturatedFatG', 'sodiumMg'
] as const;
export type Nutrient = (typeof NUTRIENTS)[number];
export type Nutrients = Record<Nutrient, number | null>;

// What a user types: only the calories are required.
export type TypedNutrients = Partial<Nutrients> & { kcal: number };

// A sum, and how many of its foods gave each number.
export interface NutrientTotals {
  count: number;
  nutrients: Nutrients;
  known: Record<Nutrient, number>;
}

// -- Foods --

export interface FoodAmount {
  quantity: number;
  unit: FoodUnit;
  // The label of the measure. Null for every unit but MEASURE.
  unitLabel: string | null;
}

// basisAmount is what the whole label comes to. unit and unitQuantity say the same
// in a unit FITT knows, and are MEASURE and null when the label is no such unit.
export interface FoodMeasure {
  label: string;
  unit: FoodUnit;
  unitQuantity: number | null;
  basisAmount: number;
}

export type FoodSource = 'USDA' | 'OPEN_FOOD_FACTS' | 'MINE' | 'RECIPE';

export interface Food {
  // Names the food on the server, such as "usda:s01123". Sent back as it came.
  ref: string;
  name: string;
  brand: string | null;
  source: FoodSource | null;
  basis: FoodBasis;
  nutrients: Nutrients;
  measures: FoodMeasure[];
  // The units the server takes for this food.
  units: FoodUnit[];
}

export interface FoodSummary {
  ref: string;
  name: string;
  brand: string | null;
  source: FoodSource;
  basis: FoodBasis;
  defaultAmount: FoodAmount;
  kcalForDefault: number;
}

export type BarcodeType = 'EAN8' | 'EAN13' | 'UPCA' | 'UPCE' | 'ITF14';

// A barcode nobody knows is an answer: gtin goes into the food the user then types in.
export type BarcodeAnswer = { food: Food } | { food: null; gtin: string | null };

// A food typed in as it stands on the label, with the numbers of one serving.
export interface OwnFoodRequest {
  clientId: string;
  name: string;
  brand: string | null;
  // 8 to 14 digits. For a UPC-E only the number the barcode route gave back.
  gtin: string | null;
  servingLabel: string | null;
  // Both or neither.
  servingAmount: number | null;
  servingUnit: 'G' | 'ML' | null;
  nutrients: TypedNutrients;
}

export interface OwnFood extends Omit<OwnFoodRequest, 'nutrients'> {
  id: number;
  ref: string;
  nutrients: Nutrients;
}

// -- Diary --

export const MEALS = ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACK'] as const;
export type Meal = (typeof MEALS)[number];

// The name and numbers are the entry's own copy, for its whole amount, so a past day
// does not change when the food does. A quick add has no foodRef and the unit KCAL.
export interface DiaryEntry extends FoodAmount {
  id: number;
  clientId: string;
  date: string;
  meal: Meal;
  foodRef: string | null;
  name: string;
  brand: string | null;
  basis: FoodBasis;
  basisAmount: number;
  nutrients: Nutrients;
  // True when the amount is a guess.
  estimated: boolean;
}

export type Macro = 'proteinG' | 'carbsG' | 'fatG';
export type DailyNumbers = Record<'kcal' | Macro, number | null>;

export interface DiaryMeal {
  meal: Meal;
  entries: DiaryEntry[];
  totals: NutrientTotals;
}

export interface DiaryDay {
  date: string;
  // Null where no goal is set, or there is nothing to work one out from.
  goal: DailyNumbers;
  totals: NutrientTotals;
  // Goal minus total, below zero when over. Null when either is not known.
  remaining: DailyNumbers;
  // Always all four, empty or not.
  meals: DiaryMeal[];
}

interface EntryPlace {
  date: string;
  meal: Meal;
}

// A food with an amount, or the numbers themselves for a quick add. The client id is
// made once, when the user acts, and every retry sends the same one: the server then
// answers with what it stored the first time.
export type NewDiaryEntry = EntryPlace & { clientId: string; estimated: boolean } &
  (({ foodRef: string } & FoodAmount) | { name: string | null; nutrients: TypedNutrients });

// The whole entry as it should be. Which food it is never changes.
export type DiaryEntryChange = EntryPlace & (FoodAmount | { name: string; nutrients: TypedNutrients });

// A whole day when there is no fromMeal.
export interface DiaryCopy {
  clientId: string;
  fromDate: string;
  fromMeal?: Meal;
  toDate: string;
  toMeal?: Meal;
}

// The last four are null together when the food was never logged or its measure is gone.
export interface FoodSuggestion {
  ref: string;
  name: string;
  brand: string | null;
  quantity: number | null;
  unit: FoodUnit | null;
  unitLabel: string | null;
  kcal: number | null;
}

export interface FoodSuggestions {
  usual: FoodSuggestion[];
  recent: FoodSuggestion[];
  favorites: FoodSuggestion[];
}

export interface DiarySummary {
  // Every date of the range. The numbers are null on a day with nothing logged.
  days: (DailyNumbers & { date: string; goalKcal: number | null })[];
  averages: DailyNumbers;
  daysLogged: number;
}

// Whole grams a day, 0 to 2000.
export type MacroTargets = Record<Macro, number>;

export interface FoodTargets extends Record<Macro, number | null> {
  // Null together when there is no body weight or calorie goal to work them out from.
  suggested: Record<Macro, number | null>;
  custom: boolean;
}

// -- Recipes --

// A recipe is logged as one food, a saved meal as the foods in it.
export type RecipeKind = 'MEAL' | 'RECIPE';

export interface RecipeSummary {
  id: number;
  kind: RecipeKind;
  name: string;
  // How many servings all the items together make.
  servings: number;
  // Here count is the number of items.
  perServing: NutrientTotals;
}

// nutrients are for the whole amount of the item.
export type RecipeItem = Omit<DiaryEntry, 'id' | 'clientId' | 'date' | 'meal'>;

export interface Recipe extends RecipeSummary {
  clientId: string;
  steps: string | null;
  items: RecipeItem[];
}

export interface RecipeRequest {
  clientId: string;
  kind: RecipeKind;
  name: string;
  servings: number;
  steps: string | null;
  items: ({ estimated: boolean } &
    (({ foodRef: string } & FoodAmount) | { name: string; nutrients: TypedNutrients }))[];
}

export interface RecipeLog extends EntryPlace {
  clientId: string;
  servings: number;
}
