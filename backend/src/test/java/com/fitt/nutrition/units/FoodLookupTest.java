package com.fitt.nutrition.units;

import org.junit.jupiter.api.Test;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;

import java.math.BigDecimal;
import java.util.List;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

// Runs in a real, small Spring context, because collecting the sources is the part
// that can go wrong: with no source at all the class still has to start.
class FoodLookupTest {

    private static final long OWNER = 1L;
    private static final long SOMEONE_ELSE = 2L;

    private record FakeSource(String prefix, Long owner) implements FoodSource {
        @Override
        public boolean supports(String ref) {
            return ref.startsWith(prefix);
        }

        @Override
        public Optional<FoodFacts> find(Long userId, String ref) {
            return owner.equals(userId) && ref.equals(prefix + "1") ? Optional.of(food(ref)) : Optional.empty();
        }
    }

    private static FoodFacts food(String ref) {
        return new FoodFacts(ref, "Food", null, Basis.G,
                new Nutrients(BigDecimal.ONE, null, null, null, null, null, null, null), List.of());
    }

    private static AnnotationConfigApplicationContext context(FakeSource... sources) {
        AnnotationConfigApplicationContext context = new AnnotationConfigApplicationContext();
        for (FakeSource source : sources) {
            context.registerBean(source.prefix(), FoodSource.class, () -> source);
        }
        context.register(FoodLookup.class);
        context.refresh();
        return context;
    }

    @Test
    void asksTheSourceThatSupportsTheReference() {
        try (var context = context(new FakeSource("usda:", OWNER), new FakeSource("mine:", OWNER))) {
            FoodLookup lookup = context.getBean(FoodLookup.class);

            assertThat(lookup.get(OWNER, "mine:1").ref()).isEqualTo("mine:1");
            assertThat(lookup.get(OWNER, "usda:1").ref()).isEqualTo("usda:1");
        }
    }

    @Test
    void foodOfSomeoneElse_looksLikeNoFood() {
        try (var context = context(new FakeSource("mine:", OWNER))) {
            FoodLookup lookup = context.getBean(FoodLookup.class);

            assertThatThrownBy(() -> lookup.get(SOMEONE_ELSE, "mine:1"))
                    .isInstanceOf(FoodNotFoundException.class).hasMessage("Food not found");
            assertThatThrownBy(() -> lookup.get(OWNER, "mine:2"))
                    .isInstanceOf(FoodNotFoundException.class).hasMessage("Food not found");
        }
    }

    @Test
    void noSource_orNoReference_findsNothing() {
        try (var context = context()) {
            FoodLookup lookup = context.getBean(FoodLookup.class);

            assertThat(lookup.find(OWNER, "usda:1")).isEmpty();
            assertThat(lookup.find(OWNER, null)).isEmpty();
        }
    }
}
