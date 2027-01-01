package com.fitt.nutrition.foods.usda;

import com.fitt.nutrition.units.Basis;
import com.fitt.nutrition.units.Measure;

import java.math.BigDecimal;
import java.util.List;

// One food on its way from the USDA file to food_items. nutrients holds the eight
// values in the order of the table, null where USDA gives none.
record TrimmedFood(String key, boolean branded, String name, String brand, String gtin, Basis basis,
                   List<BigDecimal> nutrients, List<Measure> measures) {

    static final int NUTRIENTS = 8;
}
