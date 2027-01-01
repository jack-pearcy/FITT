package com.fitt.nutrition.units;

import jakarta.persistence.Column;
import jakarta.validation.ConstraintViolation;
import jakarta.validation.Validation;
import jakarta.validation.ValidatorFactory;
import org.junit.jupiter.api.Test;

import java.lang.reflect.Field;
import java.math.BigDecimal;
import java.util.List;
import java.util.Locale;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatExceptionOfType;

class NutrientsTest {

    // In the order of the record. "-" is a number the source did not give.
    private static Nutrients nutrients(String... values) {
        BigDecimal[] n = new BigDecimal[8];
        for (int i = 0; i < values.length; i++) {
            n[i] = "-".equals(values[i]) ? null : new BigDecimal(values[i]);
        }
        return new Nutrients(n[0], n[1], n[2], n[3], n[4], n[5], n[6], n[7]);
    }

    @Test
    void forAmount_isPerHundredForWeightAndVolume() {
        Nutrients oats = nutrients("379", "13.15", "67.7", "6.52", "10.1", "0.99", "1.11", "6");

        Nutrients expected = nutrients("151.600", "5.260", "27.080", "2.608", "4.040", "0.396", "0.444", "2.400");
        assertThat(oats.forAmount(Basis.G, new BigDecimal("40"))).isEqualTo(expected);
        assertThat(oats.forAmount(Basis.ML, new BigDecimal("40"))).isEqualTo(expected);
    }

    @Test
    void forAmount_isPerOneForServings() {
        assertThat(nutrients("250", "10").forAmount(Basis.SERVING, new BigDecimal("1.5")))
                .isEqualTo(nutrients("375.000", "15.000"));
    }

    @Test
    void forAmount_keepsMissingNumbersMissing_andRoundsHalfUp() {
        assertThat(nutrients("0.05", "-", "0").forAmount(Basis.G, BigDecimal.ONE))
                .isEqualTo(nutrients("0.001", "-", "0.000"));
    }

    @Test
    void forAmount_refusesMoreThanOneEntryCanHold() {
        Nutrients oil = nutrients("884");
        assertThat(nutrients("20000").forAmount(Basis.SERVING, BigDecimal.ONE).kcal()).isEqualTo("20000.000");
        assertThatExceptionOfType(InvalidAmountException.class)
                .isThrownBy(() -> oil.forAmount(Basis.G, new BigDecimal("2300")))
                .withMessage("One entry can have at most 20000 kcal");

        // Salt has no calories, and 3 kg of it still does not fit the sodium column.
        Nutrients salt = nutrients("0", "0", "0", "0", "0", "0", "0", "38758");
        assertThatExceptionOfType(InvalidAmountException.class)
                .isThrownBy(() -> salt.forAmount(Basis.G, new BigDecimal("3000")))
                .withMessage("That amount is too large for one entry");
    }

    // An average over many days starts from a sum far above one entry.
    @Test
    void scale_doesNotApplyTheEntryLimit() {
        assertThat(nutrients("90000").scale(new BigDecimal("0.5")).kcal()).isEqualTo("45000.000");
    }

    @Test
    void plus_addsWhatIsKnown_andStaysNullWhenNeitherSideKnows() {
        assertThat(nutrients("100", "5", "-", "-").plus(nutrients("50", "-", "7", "-")))
                .isEqualTo(nutrients("150", "5", "7", "-"));
    }

    @Test
    void totals_sayHowManyEntriesHadEachNumber() {
        NutrientTotals totals = NutrientTotals.of(List.of(
                nutrients("100", "5", "-", "1"),
                nutrients("50", "-", "-", "2"),
                nutrients("25", "1", "-", "3")));

        assertThat(totals.count()).isEqualTo(3);
        assertThat(totals.nutrients()).isEqualTo(nutrients("175", "6", "-", "6"));
        assertThat(totals.known()).isEqualTo(new NutrientTotals.Known(3, 2, 0, 3, 0, 0, 0, 0));
    }

    @Test
    void totals_ofNothing_areZero() {
        NutrientTotals totals = NutrientTotals.of(List.of());

        assertThat(totals.count()).isZero();
        assertThat(totals.nutrients().kcal()).isEqualByComparingTo("0");
        assertThat(totals.nutrients().sodiumMg()).isEqualByComparingTo("0");
    }

    @Test
    void columns_giveBackTheSameNumbers() {
        Nutrients all = nutrients("1", "2", "3", "4", "5", "6", "7", "8");
        Nutrients onlyCalories = nutrients("1");

        assertThat(NutrientValues.of(all).toNutrients()).isEqualTo(all);
        assertThat(NutrientValues.of(onlyCalories).toNutrients()).isEqualTo(onlyCalories);
    }

    // Two swapped column names would still give back the same numbers above.
    @Test
    void columns_haveTheNameOfTheirNumber() {
        for (Field field : NutrientValues.class.getDeclaredFields()) {
            if (!field.isAnnotationPresent(Column.class)) {
                continue;
            }
            String expected = field.getName().replaceAll("([A-Z])", "_$1").toLowerCase(Locale.ROOT);
            assertThat(field.getAnnotation(Column.class).name()).isEqualTo(expected);
        }
    }

    @Test
    void request_needsOnlyCalories_andKeepsToTheColumns() {
        assertThat(problems(nutrients("20000"))).isEmpty();
        assertThat(problems(nutrients("-"))).containsExactly("kcal");
        assertThat(problems(nutrients("20000.001"))).containsExactly("kcal");
        assertThat(problems(nutrients("1", "-1", "1000000", "1.0005", "-1", "-1", "-1", "-1")))
                .containsExactlyInAnyOrder("proteinG", "carbsG", "fatG", "fiberG", "sugarG", "saturatedFatG", "sodiumMg");
    }

    private static List<String> problems(Nutrients nutrients) {
        try (ValidatorFactory factory = Validation.buildDefaultValidatorFactory()) {
            return factory.getValidator().validate(nutrients).stream()
                    .map(ConstraintViolation::getPropertyPath).map(Object::toString).toList();
        }
    }
}
