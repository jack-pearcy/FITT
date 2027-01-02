package com.fitt.shared.dto;

import java.util.regex.Pattern;

// What a name typed by a person may hold: any script and emoji, but no line breaks
// or other control characters, and nothing that turns the direction of the text
// around it, since a name is shown in lists, exports and messages.
public final class PlainText {

    public static final String PATTERN = "[^\\p{Cc}\\p{Cs}\\u2028\\u2029\\u202A-\\u202E\\u2066-\\u2069]*";

    public static final String MESSAGE = "Use letters, numbers, signs and spaces only";

    private static final Pattern NOTHING_TO_SEE = Pattern.compile("[\\p{Z}\\p{C}]*");

    private PlainText() {}

    // Without the spaces around it. Null when a person would see nothing, which
    // includes text made only of characters with no width.
    public static String orNull(String text) {
        return text == null || NOTHING_TO_SEE.matcher(text).matches() ? null : text.strip();
    }
}
