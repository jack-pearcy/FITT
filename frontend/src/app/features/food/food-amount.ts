import { DiaryEntry, Food, FoodAmount, FoodBasis, FoodMeasure, FoodUnit, NUTRIENTS, Nutrients } from './models/food.model';

// The same math as the server's AmountConverter, so a form can show the numbers while
// the user types. It is a preview only: what is stored, and shown afterwards, is what
// the server worked out.
//
// Weight and volume only meet through a measure of the food itself: when one cup is
// 33 g, a tablespoon is a sixteenth of that. Nothing is treated as water.

export type AmountResult =
  | { ok: true; basisAmount: number; nutrients: Nutrients }
  // The names and messages of the server, with the units written out.
  | { ok: false; field: 'quantity' | 'unit' | 'unitLabel'; message: string };

const MAX_QUANTITY = 99_999;
const MAX_BASIS_AMOUNT = 100_000;
const MAX_ENTRY_KCAL = 20_000;
const MAX_STORED = 999_999.999;

// How many grams, milliliters or servings one of a unit is. Cups and spoons are the
// sizes US food labels use.
const UNIT_SIZES: Partial<Record<FoodUnit, { basis: FoodBasis; size: number }>> = {
  G: { basis: 'G', size: 1 },
  KG: { basis: 'G', size: 1000 },
  OZ: { basis: 'G', size: 28.349523125 },
  LB: { basis: 'G', size: 453.59237 },
  ML: { basis: 'ML', size: 1 },
  L: { basis: 'ML', size: 1000 },
  TSP: { basis: 'ML', size: 5 },
  TBSP: { basis: 'ML', size: 15 },
  FL_OZ: { basis: 'ML', size: 30 },
  CUP: { basis: 'ML', size: 240 },
  SERVING: { basis: 'SERVING', size: 1 }
};

const UNIT_NAMES: Record<FoodUnit, string> = {
  G: 'g', KG: 'kg', OZ: 'oz', LB: 'lb', ML: 'ml', L: 'L', TSP: 'tsp', TBSP: 'tbsp',
  FL_OZ: 'fl oz', CUP: 'cup', SERVING: 'serving', MEASURE: '', KCAL: 'kcal'
};

export function unitName(unit: FoodUnit, quantity = 1): string {
  const plural = quantity > 1 && (unit === 'CUP' || unit === 'SERVING');
  return UNIT_NAMES[unit] + (plural ? 's' : '');
}

// -- Exact decimals --

// 1.005 times 100 is 100.49999999999999 in a browser and 100.5 on the server, so the
// math runs on whole numbers: a value is top / bottom.
type Exact = [top: bigint, bottom: bigint];

function exact(value: number): Exact {
  const [digits, exponent = '0'] = String(value).split('e');
  const [whole, fraction = ''] = digits.split('.');
  const places = fraction.length - Number(exponent);
  const top = BigInt(whole + fraction);
  return places > 0 ? [top, 10n ** BigInt(places)] : [top * 10n ** BigInt(-places), 1n];
}

function product(...factors: Exact[]): Exact {
  return factors.reduce(([top, bottom], factor) => [top * factor[0], bottom * factor[1]], [1n, 1n]);
}

// Half up. Nothing here is below zero.
function rounded([top, bottom]: Exact, places: number): Exact {
  const scale = 10n ** BigInt(places);
  return [(top * scale * 2n + bottom) / (bottom * 2n), scale];
}

// Ten places first: a number that went through a division can sit just below its half.
function stored(value: Exact): number {
  const [top, bottom] = rounded(rounded(value, 10), 3);
  return Number(top) / Number(bottom);
}

// -- The amount --

export function workOut(food: Food, amount: FoodAmount): AmountResult {
  const { quantity, unit, unitLabel } = amount;
  const refuse = (message: string): AmountResult => ({ ok: false, field: 'quantity', message });

  if (!(quantity > 0 && quantity <= MAX_QUANTITY)) return refuse('Quantity must be above 0 and at most 99999');
  const typed = exact(quantity);
  if ((typed[0] * 1000n) % typed[1] !== 0n) return refuse('Quantity can have at most 3 decimal places');

  const one = oneOf(food, unit, unitLabel);
  if (!one) {
    return unit === 'MEASURE'
      ? { ok: false, field: 'unitLabel', message: 'This food does not have that measure' }
      : { ok: false, field: 'unit', message: `This food cannot be entered in ${unitName(unit)}` };
  }
  const basisAmount = stored(product(typed, one));
  if (basisAmount < (food.basis === 'SERVING' ? 0.01 : 0.1)) return refuse('That amount is too small');
  if (basisAmount > MAX_BASIS_AMOUNT) return refuse('That amount is too large');

  const factor = product(exact(basisAmount), [1n, food.basis === 'SERVING' ? 1n : 100n]);
  const nutrients = mapNutrients(food.nutrients, value => stored(product(exact(value), factor)));
  if ((nutrients.kcal ?? 0) > MAX_ENTRY_KCAL) return refuse('One entry can have at most 20000 kcal');
  if (NUTRIENTS.some(name => (nutrients[name] ?? 0) > MAX_STORED)) {
    return refuse('That amount is too large for one entry');
  }
  return { ok: true, basisAmount, nutrients };
}

function mapNutrients(nutrients: Nutrients, change: (value: number) => number): Nutrients {
  const changed = { ...nutrients };
  for (const name of NUTRIENTS) {
    const value = nutrients[name];
    changed[name] = value == null ? null : change(value);
  }
  return changed;
}

// What one of the unit comes to in the basis of the food. Null when the food does not
// take the unit.
function oneOf(food: Food, unit: FoodUnit, label: string | null): Exact | null {
  if (unit === 'MEASURE') {
    const measure = food.measures.find(own => own.label === label);
    return measure ? exact(measure.basisAmount) : null;
  }
  const size = UNIT_SIZES[unit];
  if (!size) return null;
  if (size.basis === food.basis) return exact(size.size);

  // The measure that ties the unit to the basis. One in the same unit comes first: a
  // weighed cup is better than a cup worked out from a spoon.
  const bridge = food.measures.find(own => own.unit === unit)
    ?? food.measures.find(own => basisOf(own.unit) === size.basis);
  const bridgeSize = bridge && UNIT_SIZES[bridge.unit];
  if (!bridge?.unitQuantity || !bridgeSize) return null;
  const [top, bottom] = product(exact(bridgeSize.size), exact(bridge.unitQuantity));
  return product(exact(size.size), exact(bridge.basisAmount), [bottom, top]);
}

function basisOf(unit: FoodUnit): FoodBasis | null {
  return UNIT_SIZES[unit]?.basis ?? null;
}

// -- What to offer --

// True for a measure that says no more than a unit does: "1 cup" of a solid, where the
// cup is worked out through this very measure. "1 oz" of a solid is not one, since a
// label can round it to 28 g.
function isPlainUnit(food: Food, measure: FoodMeasure): boolean {
  return measure.unitQuantity === 1 && measure.label === `1 ${unitName(measure.unit)}`
    && basisOf(measure.unit) !== food.basis && food.units.includes(measure.unit)
    && food.measures.find(own => own.unit === measure.unit) === measure;
}

// The same amount in the unit when its measure is a plain one: 1 x "1 cup" becomes
// 1 cup, which reads better once it is 1.5.
export function plainAmount(food: Food, amount: FoodAmount): FoodAmount {
  const measure = amount.unit === 'MEASURE' && food.measures.find(own => own.label === amount.unitLabel);
  return measure && isPlainUnit(food, measure)
    ? { quantity: amount.quantity, unit: measure.unit, unitLabel: null }
    : amount;
}

const UNIT_ORDER: Record<'METRIC' | 'IMPERIAL', FoodUnit[]> = {
  METRIC: ['SERVING', 'G', 'ML', 'KG', 'L', 'TBSP', 'TSP', 'CUP', 'OZ', 'LB', 'FL_OZ'],
  IMPERIAL: ['SERVING', 'CUP', 'OZ', 'TBSP', 'TSP', 'FL_OZ', 'LB', 'G', 'ML', 'KG', 'L']
};

export type UnitChoice = Omit<FoodAmount, 'quantity'>;

// The food's own measures first, then what the user is used to. A plain measure is
// left out, because its unit is there, unless the entry being changed was logged in it.
export function unitChoices(food: Food, units: 'METRIC' | 'IMPERIAL', current?: UnitChoice): UnitChoice[] {
  const labels = food.measures
    .filter(measure => !isPlainUnit(food, measure) || measure.label === current?.unitLabel)
    .map(measure => measure.label);
  return [
    ...[...new Set(labels)].map((unitLabel): UnitChoice => ({ unit: 'MEASURE', unitLabel })),
    ...UNIT_ORDER[units].filter(unit => food.units.includes(unit)).map(unit => ({ unit, unitLabel: null }))
  ];
}

// Stands in for a food that is gone, so its amount can still be changed. The amount it
// was logged with is the one measure still known: "2 slices, 60 g" can become 3 slices
// or 90 g, but not cups. Null for a quick add.
export function storedFood(entry: DiaryEntry): Food | null {
  const { foodRef, name, brand, basis, basisAmount, quantity, unit, unitLabel } = entry;
  if (foodRef === null || unit === 'KCAL') return null;

  const perOne = basisAmount / quantity;
  const kind = basisOf(unit);
  const measures: FoodMeasure[] = unit === 'MEASURE'
    ? [{ label: unitLabel ?? '', unit, unitQuantity: null, basisAmount: perOne }]
    // A unit of the food's own kind needs no measure: grams of a solid are grams.
    : kind === basis ? [] : [{ label: `1 ${unitName(unit)}`, unit, unitQuantity: 1, basisAmount: perOne }];
  const per = basis === 'SERVING' ? 1 : 100;
  return {
    ref: foodRef, name, brand, source: null, basis, measures,
    nutrients: mapNutrients(entry.nutrients, value => value * per / basisAmount),
    units: (Object.keys(UNIT_NAMES) as FoodUnit[]).filter(other =>
      other === unit || (basisOf(other) !== null && [basis, kind].includes(basisOf(other))))
  };
}
