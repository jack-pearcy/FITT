import { describe, it, expect } from 'vitest';
import { plainAmount, storedFood, unitChoices, workOut } from './food-amount';
import { DiaryEntry, Food, FoodAmount, FoodBasis, FoodMeasure, FoodUnit, Nutrients } from './models/food.model';

// The cases and expected numbers are those of the server's AmountConverterTest and
// NutrientsTest, so the preview and the stored entry agree.
describe('food amounts', () => {

  const nutrients = (known: Partial<Nutrients>): Nutrients => ({
    kcal: null, proteinG: null, carbsG: null, fatG: null, fiberG: null, sugarG: null,
    saturatedFatG: null, sodiumMg: null, ...known
  });
  const measure = (label: string, basisAmount: number, unit: FoodUnit = 'MEASURE', unitQuantity: number | null = null): FoodMeasure =>
    ({ label, unit, unitQuantity, basisAmount });
  const food = (basis: FoodBasis, measures: FoodMeasure[] = [], more: Partial<Food> = {}): Food => ({
    ref: 'usda:s1', name: 'Food', brand: null, source: 'USDA', basis,
    nutrients: nutrients({ kcal: 100 }), measures, units: [], ...more
  });
  const amount = (quantity: number, unit: FoodUnit, unitLabel: string | null = null): FoodAmount =>
    ({ quantity, unit, unitLabel });

  const flour = measure('1 cup', 125, 'CUP', 1);
  const egg = measure('1 large', 50);

  function basisAmount(of: Food, quantity: number, unit: FoodUnit, label: string | null = null): number | string {
    const result = workOut(of, amount(quantity, unit, label));
    return result.ok ? result.basisAmount : result.message;
  }

  function refusal(of: Food, quantity: number, unit: FoodUnit, label: string | null = null): string | null {
    const result = workOut(of, amount(quantity, unit, label));
    return result.ok ? null : `${result.field}: ${result.message}`;
  }

  it.each<[FoodBasis, number, FoodUnit, number]>([
    ['G', 250, 'G', 250], ['G', 1.5, 'KG', 1500], ['G', 1, 'OZ', 28.35], ['G', 4, 'OZ', 113.398],
    ['G', 1, 'LB', 453.592], ['ML', 330, 'ML', 330], ['ML', 1.5, 'L', 1500], ['ML', 1, 'TSP', 5],
    ['ML', 2, 'TBSP', 30], ['ML', 12, 'FL_OZ', 360], ['ML', 0.5, 'CUP', 120], ['SERVING', 1.5, 'SERVING', 1.5]
  ])('a unit of the same kind uses its size: %s, %s %s', (basis, quantity, unit, expected) => {
    expect(basisAmount(food(basis), quantity, unit)).toBe(expected);
  });

  it.each<[number, FoodUnit, number]>([
    [1, 'CUP', 125], [1, 'TBSP', 7.813], [1, 'TSP', 2.604], [2, 'FL_OZ', 31.25], [100, 'ML', 52.083]
  ])('the volume of a solid goes through its own cup: %s %s', (quantity, unit, expected) => {
    expect(basisAmount(food('G', [flour]), quantity, unit)).toBe(expected);
  });

  it('a measure of part of a unit, a weighed drink and a serving with a cup all convert', () => {
    expect(basisAmount(food('G', [measure('0.75 cup', 30, 'CUP', 0.75)]), 1, 'CUP')).toBe(40);
    expect(basisAmount(food('ML', [measure('100 g', 75, 'G', 100)]), 1, 'KG')).toBe(750);

    const soup = food('SERVING', [measure('1 cup', 1, 'CUP', 1)]);
    expect(basisAmount(soup, 4, 'TBSP')).toBe(0.25);
    expect(basisAmount(soup, 1, 'TSP')).toBe(0.021);
    expect(refusal(soup, 1, 'ML')).toBe('quantity: That amount is too small');
  });

  it('a measure in the same unit wins over an earlier one of the same kind', () => {
    const oats = food('G', [measure('1 tbsp', 6, 'TBSP', 1), measure('1 cup', 81, 'CUP', 1)]);

    expect(basisAmount(oats, 1, 'CUP')).toBe(81);
    expect(basisAmount(oats, 1, 'TBSP')).toBe(6);
    expect(basisAmount(oats, 3, 'TSP')).toBe(6);
  });

  it('a measure of the food is found by its label, or refused', () => {
    const eggs = food('G', [egg, measure('1 medium', 44)]);
    const unknown = 'unitLabel: This food does not have that measure';

    expect(basisAmount(eggs, 3, 'MEASURE', '1 medium')).toBe(132);
    expect(refusal(eggs, 1, 'MEASURE', '1 huge')).toBe(unknown);
    expect(refusal(eggs, 1, 'MEASURE')).toBe(unknown);
  });

  it.each<[FoodUnit, string]>([
    ['ML', 'ml'], ['L', 'L'], ['TSP', 'tsp'], ['TBSP', 'tbsp'], ['FL_OZ', 'fl oz'], ['CUP', 'cup'],
    ['SERVING', 'serving'], ['KCAL', 'kcal']
  ])('a solid with no measured volume is never treated as water: %s', (unit, name) => {
    expect(refusal(food('G', [egg]), 1, unit)).toBe(`unit: This food cannot be entered in ${name}`);
  });

  it('the limits of an amount are the server\'s', () => {
    const plain = food('G', [], { nutrients: nutrients({ kcal: 0 }) });
    const range = 'quantity: Quantity must be above 0 and at most 99999';

    for (const quantity of [0, -1, 99_999.001, NaN]) expect(refusal(plain, quantity, 'G')).toBe(range);
    for (const quantity of [0.0004, 1e-7]) {
      expect(refusal(plain, quantity, 'KG')).toBe('quantity: Quantity can have at most 3 decimal places');
    }
    expect(refusal(plain, 0.099, 'G')).toBe('quantity: That amount is too small');
    expect(refusal(plain, 100.001, 'KG')).toBe('quantity: That amount is too large');
    expect(basisAmount(plain, 0.1, 'G')).toBe(0.1);
    expect(basisAmount(plain, 100, 'KG')).toBe(100_000);
  });

  it('numbers are per 100 for weight and volume, per one for servings, and a missing one stays missing', () => {
    const oats = nutrients({
      kcal: 379, proteinG: 13.15, carbsG: 67.7, fatG: 6.52, fiberG: 10.1, sugarG: 0.99, saturatedFatG: 1.11
    });
    const expected = nutrients({
      kcal: 151.6, proteinG: 5.26, carbsG: 27.08, fatG: 2.608, fiberG: 4.04, sugarG: 0.396, saturatedFatG: 0.444
    });

    expect(workOut(food('G', [], { nutrients: oats }), amount(40, 'G'))).toMatchObject({ nutrients: expected });
    expect(workOut(food('ML', [], { nutrients: oats }), amount(40, 'ML'))).toMatchObject({ nutrients: expected });
    expect(workOut(food('SERVING', [], { nutrients: nutrients({ kcal: 250 }) }), amount(1.5, 'SERVING')))
      .toMatchObject({ nutrients: nutrients({ kcal: 375 }) });
  });

  // Each of these lands exactly on a half. Plain browser numbers sit just below it
  // and would show 0.083, 0.013 and 0.079.
  it.each([[0.05, 167, 0.084], [0.15, 9, 0.014], [0.15, 53, 0.08]])(
    'rounds a half up, as the server does: %s per 100 g, %s g', (kcal, grams, expected) => {
      const result = workOut(food('G', [], { nutrients: nutrients({ kcal }) }), amount(grams, 'G'));

      expect(result).toMatchObject({ nutrients: { kcal: expected } });
    });

  it('more than one entry can hold is refused, in calories and in any other number', () => {
    expect(refusal(food('G', [], { nutrients: nutrients({ kcal: 884 }) }), 2300, 'G'))
      .toBe('quantity: One entry can have at most 20000 kcal');
    expect(refusal(food('G', [], { nutrients: nutrients({ kcal: 0, sodiumMg: 38_758 }) }), 3000, 'G'))
      .toBe('quantity: That amount is too large for one entry');
    expect(refusal(food('SERVING', [], { nutrients: nutrients({ kcal: 20_000 }) }), 1, 'SERVING')).toBeNull();
  });

  describe('what to offer', () => {

    const ALL: FoodUnit[] = ['G', 'KG', 'OZ', 'LB', 'ML', 'L', 'TSP', 'TBSP', 'FL_OZ', 'CUP', 'MEASURE'];
    const names = (...args: Parameters<typeof unitChoices>) =>
      unitChoices(...args).map(choice => choice.unitLabel ?? choice.unit);

    it('the food\'s own measures come first, then the units the user is used to', () => {
      const apple = food('G', [egg, measure('1 cup, sliced', 110, 'CUP', 1), egg], { units: ALL });

      expect(names(apple, 'METRIC'))
        .toEqual(['1 large', '1 cup, sliced', 'G', 'ML', 'KG', 'L', 'TBSP', 'TSP', 'CUP', 'OZ', 'LB', 'FL_OZ']);
      expect(names(apple, 'IMPERIAL'))
        .toEqual(['1 large', '1 cup, sliced', 'CUP', 'OZ', 'TBSP', 'TSP', 'FL_OZ', 'LB', 'G', 'ML', 'KG', 'L']);
    });

    it('a measure that only says 1 cup is not offered next to the cup, unless the cup means another one', () => {
      const units: FoodUnit[] = ['G', 'CUP', 'MEASURE'];

      expect(names(food('G', [flour], { units }), 'METRIC')).toEqual(['G', 'CUP']);
      expect(names(food('G', [measure('1 cup, sifted', 115, 'CUP', 1), flour], { units }), 'METRIC'))
        .toEqual(['1 cup, sifted', '1 cup', 'G', 'CUP']);
    });

    it('the unit an entry was logged in is always offered', () => {
      const logged = { unit: 'MEASURE' as const, unitLabel: '1 cup' };

      expect(unitChoices(food('G', [flour], { units: ALL }), 'METRIC', logged)).toContainEqual(logged);
    });

    it('an amount in a plain measure becomes its unit and stays the same amount', () => {
      const own = food('G', [flour, egg, measure('1 oz', 28, 'OZ', 1)], { units: ALL });

      expect(plainAmount(own, amount(1, 'MEASURE', '1 cup'))).toEqual(amount(1, 'CUP'));
      // 28 g on the label, 28.35 g as the unit: not the same, so the label stays.
      for (const label of ['1 large', '1 oz']) {
        expect(plainAmount(own, amount(1, 'MEASURE', label))).toEqual(amount(1, 'MEASURE', label));
      }
    });
  });

  describe('an entry whose food is gone', () => {

    const entry = (logged: FoodAmount, basis: FoodBasis, size: number, kcal: number, foodRef: string | null = 'mine:1'): DiaryEntry => ({
      id: 1, clientId: 'c', date: '2027-01-01', meal: 'LUNCH', foodRef, name: 'Food', brand: null, ...logged,
      basis, basisAmount: size, nutrients: nutrients({ kcal }), estimated: false
    });
    const kcal = (gone: Food, quantity: number, unit: FoodUnit, label: string | null = null) => {
      const result = workOut(gone, amount(quantity, unit, label));
      return result.ok ? result.nutrients.kcal : result.message;
    };

    it('can change in the measure it was logged in, and in weight', () => {
      const bread = storedFood(entry(amount(2, 'MEASURE', '1 slice'), 'G', 60, 150))!;

      expect(kcal(bread, 3, 'MEASURE', '1 slice')).toBe(225);
      expect(kcal(bread, 90, 'G')).toBe(225);
      expect(kcal(bread, 1, 'CUP')).toBe('This food cannot be entered in cup');
      expect(unitChoices(bread, 'METRIC').map(choice => choice.unitLabel ?? choice.unit))
        .toEqual(['1 slice', 'G', 'KG', 'OZ', 'LB']);
    });

    it('keeps its spoons when it was logged in cups', () => {
      const rice = storedFood(entry(amount(1.5, 'CUP'), 'G', 237, 308))!;

      expect(kcal(rice, 1.5, 'CUP')).toBe(308);
      expect(kcal(rice, 3, 'CUP')).toBe(616);
      expect(basisAmount(rice, 16, 'TBSP')).toBe(158);
    });

    it('rounds like the server after the division', () => {
      const milk = storedFood(entry(amount(7, 'CUP'), 'ML', 1680, 638.44))!;
      const pieces = storedFood(entry(amount(6, 'MEASURE', '1 piece'), 'SERVING', 20.161, 100))!;

      expect(kcal(milk, 3.5, 'FL_OZ')).toBe(39.903);
      expect(basisAmount(pieces, 3, 'MEASURE', '1 piece')).toBe(10.081);
    });

    it('changes by servings when that is all there is, and a quick add has no food', () => {
      const bowl = storedFood(entry(amount(1, 'SERVING'), 'SERVING', 1, 640))!;

      expect(kcal(bowl, 0.5, 'SERVING')).toBe(320);
      expect(unitChoices(bowl, 'METRIC')).toEqual([{ unit: 'SERVING', unitLabel: null }]);
      expect(storedFood(entry(amount(1, 'KCAL'), 'SERVING', 1, 300, null))).toBeNull();
    });
  });
});
