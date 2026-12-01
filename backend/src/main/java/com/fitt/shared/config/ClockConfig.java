package com.fitt.shared.config;

import org.springframework.boot.validation.autoconfigure.ValidationConfigurationCustomizer;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import java.time.Clock;

// The time source for code whose answer depends on the current time, such as
// the codes of an authenticator app. A bean so a test can put its own clock in.
@Configuration
public class ClockConfig {

    @Bean
    public Clock clock() {
        return Clock.systemUTC();
    }

    // Bean Validation's own date checks, such as @Past, read "today" from this clock
    // too. Otherwise they would use the JVM's time zone while @MinimumAge uses UTC,
    // and near midnight the two would disagree on what day it is.
    @Bean
    public ValidationConfigurationCustomizer validationClock(Clock clock) {
        return configuration -> configuration.clockProvider(() -> clock);
    }
}
