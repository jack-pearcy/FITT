package com.fitt.nutrition.units;

public class FoodNotFoundException extends RuntimeException {

    public FoodNotFoundException() {
        super("Food not found");
    }
}
