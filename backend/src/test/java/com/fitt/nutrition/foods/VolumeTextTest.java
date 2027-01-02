package com.fitt.nutrition.foods;

import com.fitt.nutrition.units.FoodUnit;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;

import java.math.BigDecimal;

import static org.assertj.core.api.Assertions.assertThat;

class VolumeTextTest {

    @ParameterizedTest
    @CsvSource(delimiter = '|', value = {
            "1 cup               | 30   | CUP   | 1",
            "0.75 CUP            | 30   | CUP   | 0.75",
            "3/4 cup, chopped    | 30   | CUP   | 0.75",
            "1 1/2 cups          | 300  | CUP   | 1.5",
            "1-1/2 cups          | 300  | CUP   | 1.5",
            ".5 cup              | 60   | CUP   | 0.5",
            "2 Tbsp              | 32   | TBSP  | 2",
            "2 tablespoons       | 32   | TBSP  | 2",
            "1 tsp               | 4    | TSP   | 1",
            "1 teaspoon          | 4    | TSP   | 1",
            "8 fl oz             | 244  | FL_OZ | 8",
            "8 FL. OZ. (1 cup)   | 244  | FL_OZ | 8",
            "240 ml              | 244  | ML    | 240"})
    void aVolumeAtTheStart_isRead(String label, BigDecimal grams, FoodUnit unit, BigDecimal quantity) {
        assertThat(VolumeText.read(label, grams)).hasValueSatisfying(volume -> {
            assertThat(volume.unit()).isEqualTo(unit);
            assertThat(volume.quantity()).isEqualByComparingTo(quantity);
        });
    }

    @ParameterizedTest
    @CsvSource(delimiter = '|', value = {
            "3 cookies        | 30",
            "1 cupcake        | 60",
            "1 bottle (8 fl oz) | 240",
            "1 oz             | 28",
            "cup              | 30",
            "0 cup            | 30",
            "1/0 cup          | 30",
            "1 cup            | 2",
            "1 tsp            | 240"})
    void anythingElse_orAWeightThatCannotBe_isNoVolume(String label, BigDecimal grams) {
        assertThat(VolumeText.read(label, grams)).isEmpty();
    }

    @Test
    void withoutAWeight_theTextAloneDecides() {
        assertThat(VolumeText.read("1 cup")).contains(new VolumeText(FoodUnit.CUP, new BigDecimal("1.000")));
        assertThat(VolumeText.read("1 slice")).isEmpty();
    }
}
