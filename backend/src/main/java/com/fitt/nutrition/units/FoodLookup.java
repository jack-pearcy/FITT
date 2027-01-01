package com.fitt.nutrition.units;

import org.springframework.beans.factory.ObjectProvider;
import org.springframework.stereotype.Component;

import java.util.Optional;

// Finds a food by its reference, whichever source has it. The sources are looked up
// on each call, so a source may itself use this class.
@Component
public class FoodLookup {

    private final ObjectProvider<FoodSource> sources;

    public FoodLookup(ObjectProvider<FoodSource> sources) {
        this.sources = sources;
    }

    public Optional<FoodFacts> find(Long userId, String ref) {
        if (ref == null) {
            return Optional.empty();
        }
        return sources.stream()
                .filter(source -> source.supports(ref))
                .findFirst()
                .flatMap(source -> source.find(userId, ref));
    }

    public FoodFacts get(Long userId, String ref) {
        return find(userId, ref).orElseThrow(FoodNotFoundException::new);
    }
}
