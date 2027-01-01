package com.fitt.shared.dto;

import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.NullSource;
import org.junit.jupiter.params.provider.ValueSource;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

class PlainTextTest {

    @ParameterizedTest
    @ValueSource(strings = {"", "Crème brûlée 50%", "味噌汁", "שוקו", "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67 dinner"})
    void anyScriptAndEmoji_areAllowed(String name) {
        assertThat(name).matches(PlainText.PATTERN);
    }

    @ParameterizedTest
    @ValueSource(strings = {"a\u0000b", "a\nb", "a\u001b[31m", "a\u202eb", "a\u2066b", "a\u2028b", "a\ud800"})
    void controlAndDirectionCharacters_areNot(String name) {
        assertThat(name).doesNotMatch(PlainText.PATTERN);
    }

    @ParameterizedTest
    @NullSource
    @ValueSource(strings = {"", "  ", "\u200b", "\u00a0\u200d"})
    void aNameNobodyCanSee_isNoName(String name) {
        assertThat(PlainText.orNull(name)).isNull();
    }

    @Test
    void spacesAroundAName_areRemoved() {
        assertThat(PlainText.orNull("  Oat cake ")).isEqualTo("Oat cake");
    }
}
