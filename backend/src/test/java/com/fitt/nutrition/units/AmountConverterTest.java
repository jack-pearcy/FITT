package com.fitt.nutrition.units;

import org.assertj.core.api.ThrowableAssert.ThrowingCallable;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.EnumSource;
import org.junit.jupiter.params.provider.ValueSource;

import java.math.BigDecimal;
import java.time.Duration;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatExceptionOfType;
import static org.assertj.core.api.Assertions.assertThatIllegalArgumentException;
import static org.junit.jupiter.api.Assertions.assertTimeoutPreemptively;

class AmountConverterTest {

    private static final Measure CUP_OF_FLOUR = measure("1 cup", FoodUnit.CUP, "1", "125");
    private static final Measure LARGE_EGG = measure("1 large", null, null, "50");

    private static Measure measure(String label, FoodUnit unit, String unitQuantity, String basisAmount) {
        return new Measure(label, unit, unitQuantity == null ? null : new BigDecimal(unitQuantity),
                new BigDecimal(basisAmount));
    }

    private static FoodFacts food(Basis basis, Measure... measures) {
        Nutrients nutrients = new Nutrients(new BigDecimal("100"), null, null, null, null, null, null, null);
        return new FoodFacts("usda:s1", "Food", null, basis, nutrients, List.of(measures));
    }

    private static BigDecimal convert(FoodFacts food, String quantity, FoodUnit unit) {
        return AmountConverter.toBasisAmount(food, new BigDecimal(quantity), unit, null);
    }

    private static void assertRefused(ThrowingCallable call, String field, String message) {
        assertThatExceptionOfType(InvalidAmountException.class).isThrownBy(call)
                .withMessage(message)
                .extracting(InvalidAmountException::getField).isEqualTo(field);
    }

    @ParameterizedTest
    @CsvSource({
            "G, 250, G, 250.000",
            "G, 1.5, KG, 1500.000",
            "G, 1, OZ, 28.350",
            "G, 4, OZ, 113.398",
            "G, 1, LB, 453.592",
            "ML, 330, ML, 330.000",
            "ML, 1.5, L, 1500.000",
            "ML, 1, TSP, 5.000",
            "ML, 2, TBSP, 30.000",
            "ML, 12, FL_OZ, 360.000",
            "ML, 0.5, CUP, 120.000",
            "SERVING, 1.5, SERVING, 1.500"
    })
    void unitOfTheSameKind_usesItsSize(Basis basis, String quantity, FoodUnit unit, String expected) {
        assertThat(convert(food(basis), quantity, unit)).isEqualTo(expected);
    }

    @ParameterizedTest
    @CsvSource({
            "1, CUP, 125.000",
            "1, TBSP, 7.813",
            "1, TSP, 2.604",
            "2, FL_OZ, 31.250",
            "100, ML, 52.083"
    })
    void volumeOfASolid_goesThroughItsOwnCup(String quantity, FoodUnit unit, String expected) {
        assertThat(convert(food(Basis.G, CUP_OF_FLOUR), quantity, unit)).isEqualTo(expected);
    }

    @Test
    void measureOfSeveralUnits_isDividedByItsQuantity() {
        FoodFacts cereal = food(Basis.G, measure("0.75 cup", FoodUnit.CUP, "0.75", "30"));

        assertThat(convert(cereal, "1", FoodUnit.CUP)).isEqualTo("40.000");
    }

    @Test
    void weightOfADrink_goesThroughItsOwnWeighedMeasure() {
        FoodFacts syrup = food(Basis.ML, measure("100 g", FoodUnit.G, "100", "75"));

        assertThat(convert(syrup, "1", FoodUnit.KG)).isEqualTo("750.000");
    }

    @Test
    void foodWithoutAWeight_takesPartsOfItsServing() {
        FoodFacts soup = food(Basis.SERVING, measure("1 cup", FoodUnit.CUP, "1", "1"));

        assertThat(convert(soup, "4", FoodUnit.TBSP)).isEqualTo("0.250");
        assertThat(convert(soup, "1", FoodUnit.TSP)).isEqualTo("0.021");
        assertRefused(() -> convert(soup, "1", FoodUnit.ML), "quantity", "That amount is too small");
    }

    @Test
    void measureInTheSameUnit_winsOverAnEarlierOneOfTheSameKind() {
        FoodFacts oats = food(Basis.G, measure("1 tbsp", FoodUnit.TBSP, "1", "6"),
                measure("1 cup", FoodUnit.CUP, "1", "81"));

        assertThat(convert(oats, "1", FoodUnit.CUP)).isEqualTo("81.000");
        assertThat(convert(oats, "1", FoodUnit.TBSP)).isEqualTo("6.000");
        // No teaspoon of its own: the first measure by volume is used.
        assertThat(convert(oats, "3", FoodUnit.TSP)).isEqualTo("6.000");
    }

    @Test
    void namedMeasure_isFoundByItsLabel() {
        FoodFacts egg = food(Basis.G, LARGE_EGG, measure("1 medium", null, null, "44"));

        assertThat(AmountConverter.toBasisAmount(egg, new BigDecimal("3"), FoodUnit.MEASURE, "1 medium"))
                .isEqualTo("132.000");
    }

    @Test
    void namedMeasure_unknownOrMissingLabel_isRefused() {
        FoodFacts egg = food(Basis.G, LARGE_EGG);

        for (String label : new String[]{"1 huge", null}) {
            assertRefused(() -> AmountConverter.toBasisAmount(egg, BigDecimal.ONE, FoodUnit.MEASURE, label),
                    "unitLabel", "This food does not have that measure");
        }
    }

    // Water would make this 240 g. Nothing is water unless its own measure says so.
    @ParameterizedTest
    @EnumSource(value = FoodUnit.class, names = {"ML", "L", "TSP", "TBSP", "FL_OZ", "CUP", "SERVING", "KCAL"})
    void solidWithoutAVolumeMeasure_refusesVolume(FoodUnit unit) {
        FoodFacts egg = food(Basis.G, LARGE_EGG);

        assertRefused(() -> convert(egg, "1", unit),
                "unit", "This food cannot be entered in " + unit);
    }

    @ParameterizedTest
    @ValueSource(strings = {"0", "-1", "99999.001"})
    void quantityOutOfRange_isRefused(String quantity) {
        assertRefused(() -> convert(food(Basis.G), quantity, FoodUnit.G),
                "quantity", "Quantity must be above 0 and at most 99999");
    }

    // The second one is a few bytes in a request and would take minutes to round.
    @ParameterizedTest
    @ValueSource(strings = {"0.0004", "1E-100000000"})
    void quantityWithMorePlacesThanItsColumn_isRefused(String quantity) {
        assertTimeoutPreemptively(Duration.ofSeconds(5), () -> assertRefused(
                () -> convert(food(Basis.G), quantity, FoodUnit.KG),
                "quantity", "Quantity can have at most 3 decimal places"));
    }

    @Test
    void scaledAmount_isRoundedAndKeptInsideTheSameLimits() {
        assertThat(AmountConverter.requireBasisAmount(Basis.G, new BigDecimal("33.33333"))).isEqualTo("33.333");
        assertRefused(() -> AmountConverter.requireBasisAmount(Basis.G, new BigDecimal("99999000")),
                "quantity", "That amount is too large");
        assertRefused(() -> AmountConverter.requireBasisAmount(Basis.ML, new BigDecimal("0.05")),
                "quantity", "That amount is too small");
    }

    @Test
    void refusalInsideAList_namesTheRow() {
        InvalidAmountException inList = new InvalidAmountException("unit", "No").at("entries[7]");

        assertThat(inList.getField()).isEqualTo("entries[7].unit");
        assertThat(inList).hasMessage("No");
    }

    @Test
    void foodWithoutCalories_cannotBeMade() {
        Nutrients unknown = new Nutrients(null, BigDecimal.ONE, null, null, null, null, null, null);

        assertThatIllegalArgumentException().isThrownBy(
                () -> new FoodFacts("off:1", "Food", null, Basis.G, unknown, List.of()));
    }

    @Test
    void missingQuantityOrUnit_isRefused() {
        assertRefused(() -> AmountConverter.toBasisAmount(food(Basis.G), null, FoodUnit.G, null),
                "quantity", "Quantity must be above 0 and at most 99999");
        assertRefused(() -> AmountConverter.toBasisAmount(food(Basis.G), BigDecimal.ONE, null, null),
                "unit", "Unit is required");
    }

    @Test
    void basisAmount_staysInsideItsBounds() {
        assertThat(convert(food(Basis.G), "0.1", FoodUnit.G)).isEqualTo("0.100");
        assertThat(convert(food(Basis.G), "100", FoodUnit.KG)).isEqualTo("100000.000");

        assertRefused(() -> convert(food(Basis.G), "0.099", FoodUnit.G),
                "quantity", "That amount is too small");
        assertRefused(() -> convert(food(Basis.G), "100.001", FoodUnit.KG),
                "quantity", "That amount is too large");
    }

    @Test
    void unitsFor_offersOnlyWhatConverts() {
        assertThat(AmountConverter.unitsFor(food(Basis.G)))
                .containsExactly(FoodUnit.G, FoodUnit.KG, FoodUnit.OZ, FoodUnit.LB);
        assertThat(AmountConverter.unitsFor(food(Basis.G, LARGE_EGG)))
                .containsExactly(FoodUnit.G, FoodUnit.KG, FoodUnit.OZ, FoodUnit.LB, FoodUnit.MEASURE);
        assertThat(AmountConverter.unitsFor(food(Basis.ML)))
                .containsExactly(FoodUnit.ML, FoodUnit.L, FoodUnit.TSP, FoodUnit.TBSP, FoodUnit.FL_OZ, FoodUnit.CUP);
        assertThat(AmountConverter.unitsFor(food(Basis.SERVING))).containsExactly(FoodUnit.SERVING);
        assertThat(AmountConverter.unitsFor(food(Basis.G, CUP_OF_FLOUR)))
                .contains(FoodUnit.G, FoodUnit.TBSP, FoodUnit.CUP, FoodUnit.MEASURE)
                .doesNotContain(FoodUnit.SERVING, FoodUnit.KCAL);
    }

    @Test
    void measure_withoutAnAmountOrAQuantityForItsUnit_cannotBeMade() {
        assertThatIllegalArgumentException().isThrownBy(() -> measure("1 cup", FoodUnit.CUP, null, "125"));
        assertThatIllegalArgumentException().isThrownBy(() -> measure("1 cup", FoodUnit.CUP, "0", "125"));
        assertThatIllegalArgumentException().isThrownBy(() -> measure("1 large", null, null, "0"));
        assertThatIllegalArgumentException().isThrownBy(() -> measure(" ", null, null, "50"));
    }
}
