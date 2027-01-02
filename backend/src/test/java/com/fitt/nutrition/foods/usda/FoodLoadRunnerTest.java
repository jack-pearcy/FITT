package com.fitt.nutrition.foods.usda;

import org.junit.jupiter.api.Test;
import org.springframework.boot.DefaultApplicationArguments;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;

import java.io.IOException;
import java.nio.file.Path;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

class FoodLoadRunnerTest {

    private final FoodLoader loader = mock(FoodLoader.class);

    private final ApplicationContextRunner context = new ApplicationContextRunner()
            .withBean(FoodLoader.class, () -> loader)
            .withUserConfiguration(FoodLoadRunner.class);

    @Test
    void withoutTheProperty_nothingCanLoad() {
        context.run(started -> assertThat(started).doesNotHaveBean(FoodLoadRunner.class));
    }

    @Test
    void anEmptyProperty_loadsNothing() {
        context.withPropertyValues("fitt.foods.file=").run(started -> {
            started.getBean(FoodLoadRunner.class).run(new DefaultApplicationArguments());
            verifyNoInteractions(loader);
        });
    }

    // An error out of a runner stops the whole app, so a bad file must not throw.
    @Test
    void aLoadThatFails_leavesTheAppRunning() throws IOException {
        when(loader.load(any())).thenThrow(new IOException("cut short"));

        context.withPropertyValues("fitt.foods.file=/foods.tsv.gz").run(started ->
                started.getBean(FoodLoadRunner.class).run(new DefaultApplicationArguments()));

        verify(loader).load(Path.of("/foods.tsv.gz"));
    }
}
