package com.fitt.nutrition.foods;

import java.util.Optional;

// Barcode numbers are kept as GTIN-14: digits only, padded on the left with zeros.
// The shorter kinds (EAN-8, UPC-A, EAN-13) keep their check digit when padded.
public final class Gtin {

    private static final int LENGTH = 14;
    private static final int SHORTEST = 8;

    private Gtin() {
    }

    // Empty when the text is no barcode number or its check digit is wrong.
    public static Optional<String> normalize(String digits) {
        if (digits == null || !digits.matches("[0-9]{" + SHORTEST + "," + LENGTH + "}")) {
            return Optional.empty();
        }
        String padded = "0".repeat(LENGTH - digits.length()) + digits;
        int sum = 0;
        for (int i = 0; i < LENGTH; i++) {
            sum += (padded.charAt(i) - '0') * (i % 2 == 0 ? 3 : 1);
        }
        return sum == 0 || sum % 10 != 0 ? Optional.empty() : Optional.of(padded);
    }
}
