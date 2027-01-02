package com.fitt.nutrition.foods;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.ValueSource;

import static org.assertj.core.api.Assertions.assertThat;

class GtinTest {

    @ParameterizedTest
    @CsvSource({
            "96385074, 00000096385074",
            "036000291452, 00036000291452",
            "4006381333931, 04006381333931",
            "10012345678902, 10012345678902"})
    void everyLength_isPaddedToFourteen(String digits, String expected) {
        assertThat(Gtin.normalize(digits)).contains(expected);
    }

    @ParameterizedTest
    @ValueSource(strings = {"036000291453", "4006381333930", "1234567", "100123456789021", "03600029145X",
            "", "00000000", "٠٣٦٠٠٠٢٩١٤٥٢"})
    void aWrongCheckDigitOrShape_isNoBarcode(String digits) {
        assertThat(Gtin.normalize(digits)).isEmpty();
    }

    @Test
    void null_isNoBarcode() {
        assertThat(Gtin.normalize(null)).isEmpty();
    }
}
