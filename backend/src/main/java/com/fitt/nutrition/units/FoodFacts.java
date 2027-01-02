package com.fitt.nutrition.units;

import java.util.List;

// A food as the rest of nutrition sees it, wherever it came from. ref names it
// ("usda:b00012345678905"), nutrients are per 100 g, per 100 ml or per serving.
// A food without calories cannot be logged, so a source leaves it out.
public record FoodFacts(String ref, String name, String brand, Basis basis,
                        Nutrients nutrients, List<Measure> measures) {

    public FoodFacts {
        if (nutrients == null || nutrients.kcal() == null) {
            throw new IllegalArgumentException("A food needs calories");
        }
        measures = measures == null ? List.of() : List.copyOf(measures);
    }
}
