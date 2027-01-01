package com.fitt.nutrition.foods.usda;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import java.nio.file.Path;

// Loads the food file when the server starts, only when fitt.foods.file names one
// (FITT_FOODS_FILE in the environment). Without the property this bean does not exist.
@Component
@ConditionalOnProperty("fitt.foods.file")
class FoodLoadRunner implements ApplicationRunner {

    private static final Logger log = LoggerFactory.getLogger(FoodLoadRunner.class);

    private final FoodLoader loader;
    private final String file;

    FoodLoadRunner(FoodLoader loader, @Value("${fitt.foods.file}") String file) {
        this.loader = loader;
        this.file = file;
    }

    // A load that fails is logged and the server stays up: the foods already in the
    // table still work, and an error out of here would stop the whole app.
    @Override
    public void run(ApplicationArguments args) {
        if (file.isBlank()) {
            return;
        }
        log.info("Food load started");
        try {
            FoodLoader.Result result = loader.load(Path.of(file));
            log.info("Food load finished: {} foods loaded, {} retired", result.loaded(), result.retired());
        } catch (Exception ex) {
            log.error("Food load failed", ex);
        }
    }
}
