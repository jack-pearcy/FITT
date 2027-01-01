package com.fitt.nutrition.units;

import java.util.Optional;

// One place foods come from. A source whose foods belong to a user answers empty for
// a food of someone else, the same as for one that does not exist.
public interface FoodSource {

    boolean supports(String ref);

    Optional<FoodFacts> find(Long userId, String ref);
}
