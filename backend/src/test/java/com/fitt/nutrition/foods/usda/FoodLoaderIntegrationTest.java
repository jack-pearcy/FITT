package com.fitt.nutrition.foods.usda;

import com.fitt.nutrition.units.Basis;
import com.fitt.nutrition.units.FoodUnit;
import com.fitt.nutrition.units.Measure;
import com.zaxxer.hikari.HikariDataSource;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Tag;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.JdbcTransactionManager;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import java.io.IOException;
import java.math.BigDecimal;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

// On MySQL with the real migrations, because the load uses MySQL's own way to insert
// or update, which H2 does not have.
@Testcontainers
@Tag("integration")
class FoodLoaderIntegrationTest {

    @Container
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4");

    private static HikariDataSource dataSource;
    private static JdbcTemplate jdbc;
    private static FoodLoader loader;

    @TempDir
    private Path folder;

    @BeforeAll
    static void migrate() {
        dataSource = new HikariDataSource();
        dataSource.setJdbcUrl(mysql.getJdbcUrl());
        dataSource.setUsername(mysql.getUsername());
        dataSource.setPassword(mysql.getPassword());
        Flyway.configure().dataSource(dataSource).load().migrate();
        jdbc = new JdbcTemplate(dataSource);
        loader = new FoodLoader(jdbc, new JdbcTransactionManager(dataSource));
    }

    @AfterAll
    static void close() {
        dataSource.close();
    }

    @BeforeEach
    void empty() {
        jdbc.update("delete from food_item_measures");
        jdbc.update("delete from food_items");
    }

    private static TrimmedFood food(int number, String name, String kcal, Measure... measures) {
        List<BigDecimal> nutrients = new ArrayList<>(Collections.nCopies(TrimmedFood.NUTRIENTS, null));
        nutrients.set(0, new BigDecimal(kcal));
        return new TrimmedFood("s" + number, false, name, null, null, Basis.G, nutrients, List.of(measures));
    }

    private FoodLoader.Result load(TrimmedFood... foods) throws IOException {
        Path file = folder.resolve("foods.tsv.gz");
        FoodFile.write(file, Arrays.asList(foods));
        return loader.load(file);
    }

    private static Map<String, Object> row(String key) {
        return jdbc.queryForMap("select * from food_items where food_key = ?", key);
    }

    // Zero stays zero and an unknown number stays null, all the way into the table.
    @Test
    void aBrandFood_isStoredAsItIsInTheFile() throws IOException {
        List<BigDecimal> nutrients = Arrays.asList(new BigDecimal("380.000"), new BigDecimal("10.500"),
                new BigDecimal("73.333"), new BigDecimal("5.000"), new BigDecimal("8.000"),
                new BigDecimal("0.000"), null, new BigDecimal("400.000"));

        load(new TrimmedFood("b00036000291452", true, "Oat cereal, \"crunchy\"", "Golden Mill", "00036000291452",
                Basis.ML, nutrients, List.of(
                new Measure("3/4 cup", FoodUnit.CUP, new BigDecimal("0.750"), new BigDecimal("30.000")),
                new Measure("1 box", null, null, new BigDecimal("340.000")))));

        assertThat(row("b00036000291452"))
                .containsEntry("kind", "BRANDED").containsEntry("name", "Oat cereal, \"crunchy\"")
                .containsEntry("brand", "Golden Mill").containsEntry("gtin", "00036000291452")
                .containsEntry("basis", "ML").containsEntry("kcal", nutrients.get(0))
                .containsEntry("protein_g", nutrients.get(1)).containsEntry("carbs_g", nutrients.get(2))
                .containsEntry("fat_g", nutrients.get(3)).containsEntry("fiber_g", nutrients.get(4))
                .containsEntry("sugar_g", nutrients.get(5)).containsEntry("saturated_fat_g", null)
                .containsEntry("sodium_mg", nutrients.get(7)).containsEntry("retired", false);
        List<Map<String, Object>> measures = jdbc.queryForList(
                "select label, unit, unit_quantity, basis_amount from food_item_measures order by order_index");
        assertThat(measures.get(0)).containsEntry("label", "3/4 cup").containsEntry("unit", "CUP")
                .containsEntry("unit_quantity", new BigDecimal("0.750"))
                .containsEntry("basis_amount", new BigDecimal("30.000"));
        assertThat(measures.get(1)).containsEntry("label", "1 box").containsEntry("unit", null)
                .containsEntry("unit_quantity", null).containsEntry("basis_amount", new BigDecimal("340.000"));
    }

    @Test
    void aSecondLoad_updatesInPlace_retiresWhatIsGone_andBringsBackWhatReturns() throws IOException {
        Measure cup = new Measure("1 cup", FoodUnit.CUP, BigDecimal.ONE, new BigDecimal("158"));
        Measure bowl = new Measure("1 bowl", null, null, new BigDecimal("200"));
        load(food(1, "Rice", "130", cup), food(2, "Oats", "380", cup));
        Object riceId = row("s1").get("id");

        assertThat(load(food(1, "Rice, white", "131", bowl, cup))).isEqualTo(new FoodLoader.Result(1, 1));

        assertThat(row("s1")).containsEntry("id", riceId).containsEntry("name", "Rice, white")
                .containsEntry("kcal", new BigDecimal("131.000"));
        assertThat(jdbc.queryForList("select label from food_item_measures where food_item_id = ?"
                + " order by order_index", String.class, riceId)).containsExactly("1 bowl", "1 cup");
        assertThat(row("s2")).containsEntry("name", "Oats").containsEntry("retired", true);

        load(food(1, "Rice, white", "131"), food(2, "Oats", "380"));
        assertThat(row("s2")).containsEntry("retired", false);
    }

    // More foods than one batch, so the last short batch and the pages of the retire
    // step are both used.
    @Test
    void manyFoods_areAllStored_andTheSameFileAgainChangesNothing() throws IOException {
        TrimmedFood[] foods = new TrimmedFood[2500];
        for (int i = 0; i < foods.length; i++) {
            foods[i] = food(i + 1, "Food " + i, "100", new Measure("1 piece", null, null, BigDecimal.TEN));
        }

        assertThat(load(foods)).isEqualTo(new FoodLoader.Result(2500, 0));
        assertThat(load(foods)).isEqualTo(new FoodLoader.Result(2500, 0));

        assertThat(jdbc.queryForObject("select count(*) from food_items where retired = 0", Integer.class))
                .isEqualTo(2500);
        assertThat(jdbc.queryForObject("select count(*) from food_item_measures", Integer.class)).isEqualTo(2500);
        assertThat(load(Arrays.copyOf(foods, 1300))).isEqualTo(new FoodLoader.Result(1300, 1200));
    }

    @Test
    void aFileWithFarFewerFoodsThanTheTable_isRefused_andChangesNothing() throws IOException {
        load(food(1, "Rice", "130"), food(2, "Oats", "380"), food(3, "Milk", "61"), food(4, "Egg", "143"));

        assertThatThrownBy(() -> load(food(1, "Changed", "1"))).isInstanceOf(IOException.class)
                .hasMessageContaining("Nothing was changed");
        assertThatThrownBy(this::load).isInstanceOf(IOException.class);

        assertThat(row("s1")).containsEntry("name", "Rice");
        assertThat(jdbc.queryForObject("select count(*) from food_items where retired = 0", Integer.class))
                .isEqualTo(4);
    }

    @Test
    void aFileCutShort_isRefused_andChangesNothing() throws IOException {
        Path whole = folder.resolve("whole.tsv.gz");
        FoodFile.write(whole, List.of(food(1, "Rice", "130"), food(2, "Oats", "380")));
        byte[] bytes = Files.readAllBytes(whole);
        Path cut = folder.resolve("cut.tsv.gz");
        Files.write(cut, Arrays.copyOf(bytes, bytes.length - 20));

        assertThatThrownBy(() -> loader.load(cut)).isInstanceOf(IOException.class);

        assertThat(jdbc.queryForObject("select count(*) from food_items", Integer.class)).isZero();
    }
}
