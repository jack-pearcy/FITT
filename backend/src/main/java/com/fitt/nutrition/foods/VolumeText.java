package com.fitt.nutrition.foods;

import com.fitt.nutrition.units.FoodUnit;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

// Reads the volume at the start of a household amount: "1/4 cup, chopped" is 0.25 CUP.
// Anything else, such as "3 cookies", is no volume.
public record VolumeText(FoodUnit unit, BigDecimal quantity) {

    // The US label sizes in milliliters, 21 CFR 101.9(b)(5)(viii).
    private static final Map<FoodUnit, Integer> MILLILITERS = Map.of(
            FoodUnit.ML, 1, FoodUnit.TSP, 5, FoodUnit.TBSP, 15, FoodUnit.FL_OZ, 30, FoodUnit.CUP, 240);

    // Grams in a milliliter, far outside what any food weighs. Puffed cereal is near
    // 0.05 and honey near 1.4, so beyond these the text or the weight is wrong.
    private static final BigDecimal LIGHTEST = new BigDecimal("0.02");
    private static final BigDecimal HEAVIEST = new BigDecimal("2.5");

    private static final Pattern VOLUME = Pattern.compile(
            "^(\\d{1,3}[ -]\\d{1,2}/\\d{1,2}|\\d{1,2}/\\d{1,2}|\\d{0,3}\\.\\d{1,3}|\\d{1,4})\\s*"
                    + "(fl\\.? ?oz|fluid ounces?|cups?|tbsps?|tablespoons?|tsps?|teaspoons?|ml|milliliters?)\\b",
            Pattern.CASE_INSENSITIVE);

    // The volume of a label that stands for this many grams.
    public static Optional<VolumeText> read(String label, BigDecimal grams) {
        return read(label).filter(volume -> {
            BigDecimal milliliters = volume.quantity.multiply(BigDecimal.valueOf(MILLILITERS.get(volume.unit)));
            BigDecimal density = grams.divide(milliliters, 6, RoundingMode.HALF_UP);
            return density.compareTo(LIGHTEST) >= 0 && density.compareTo(HEAVIEST) <= 0;
        });
    }

    // The same for a label with no weight beside it.
    public static Optional<VolumeText> read(String label) {
        Matcher matcher = VOLUME.matcher(label);
        BigDecimal quantity = matcher.find() ? number(matcher.group(1)) : null;
        return quantity == null || quantity.signum() <= 0 ? Optional.empty()
                : Optional.of(new VolumeText(unitOf(matcher.group(2).toLowerCase(Locale.ROOT)), quantity));
    }

    private static FoodUnit unitOf(String word) {
        return switch (word.charAt(0)) {
            case 'f' -> FoodUnit.FL_OZ;
            case 'c' -> FoodUnit.CUP;
            case 'm' -> FoodUnit.ML;
            default -> word.startsWith("ts") || word.startsWith("te") ? FoodUnit.TSP : FoodUnit.TBSP;
        };
    }

    // "1 1/2", "1/4", ".5" or "2", to three places. Null for a fraction over zero.
    private static BigDecimal number(String text) {
        BigDecimal total = BigDecimal.ZERO;
        for (String part : text.split("[ -]")) {
            String[] fraction = (part + "/1").split("/");
            BigDecimal below = new BigDecimal(fraction[1]);
            if (below.signum() == 0) {
                return null;
            }
            BigDecimal value = new BigDecimal(fraction[0]).divide(below, 3, RoundingMode.HALF_UP);
            total = total.add(value);
        }
        return total;
    }
}
