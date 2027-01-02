package com.fitt.nutrition.units;

// An amount or unit that does not fit the food or the limits of one entry.
// Carries the field name so the client can show the message beside it.
public class InvalidAmountException extends RuntimeException {

    private final String field;

    public InvalidAmountException(String field, String message) {
        super(message);
        this.field = field;
    }

    public String getField() {
        return field;
    }

    // The same problem inside a list: at("entries[7]") turns "unit" into "entries[7].unit",
    // the way validation names a field there.
    public InvalidAmountException at(String path) {
        return new InvalidAmountException(path + "." + field, getMessage());
    }
}
