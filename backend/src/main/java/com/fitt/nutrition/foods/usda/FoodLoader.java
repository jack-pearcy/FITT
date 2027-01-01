package com.fitt.nutrition.foods.usda;

import com.fitt.nutrition.units.FoodUnit;
import com.fitt.nutrition.units.Measure;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.io.IOException;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

// Copies the file UsdaTrim wrote into food_items. Each batch is one transaction, so
// the app keeps reading foods while it runs. Running it again is safe: a food is found
// by its key and updated, and one that is not in the file any more is retired.
//
// Plain SQL instead of entities, because this writes some hundred thousand rows.
@Component
public class FoodLoader {

    public record Result(int loaded, int retired) {
    }

    private static final int BATCH = 1000;
    private static final int FOOD_COLUMNS = 14;
    private static final String FOOD_SQL = "insert into food_items (food_key, kind, name, brand, gtin, basis, kcal,"
            + " protein_g, carbs_g, fat_g, fiber_g, sugar_g, saturated_fat_g, sodium_mg, retired) values %s as fresh"
            + " on duplicate key update kind = fresh.kind, name = fresh.name, brand = fresh.brand,"
            + " gtin = fresh.gtin, basis = fresh.basis, kcal = fresh.kcal, protein_g = fresh.protein_g,"
            + " carbs_g = fresh.carbs_g, fat_g = fresh.fat_g, fiber_g = fresh.fiber_g, sugar_g = fresh.sugar_g,"
            + " saturated_fat_g = fresh.saturated_fat_g, sodium_mg = fresh.sodium_mg, retired = 0";
    private static final String FOOD_ROW = "(" + marks(FOOD_COLUMNS) + ", 0)";
    private static final String MEASURE_SQL = "insert into food_item_measures"
            + " (food_item_id, order_index, label, unit, unit_quantity, basis_amount) values (?, ?, ?, ?, ?, ?)";

    private final JdbcTemplate jdbc;
    private final TransactionTemplate transaction;

    public FoodLoader(JdbcTemplate jdbc, PlatformTransactionManager transactionManager) {
        this.jdbc = jdbc;
        this.transaction = new TransactionTemplate(transactionManager);
    }

    public Result load(Path file) throws IOException {
        int foods = countFoods(file);
        Integer active = jdbc.queryForObject("select count(*) from food_items where retired = 0", Integer.class);
        // A wrong or partial file would retire most of the table, so it is refused
        // before the first write.
        if (foods == 0 || active != null && foods < active / 2) {
            throw new IOException("The food file holds " + foods + " foods and the table " + active
                    + ". Nothing was changed.");
        }
        BitSet seen = new BitSet();
        int loaded = 0;
        try (FoodFile.Reader reader = new FoodFile.Reader(file)) {
            List<TrimmedFood> batch = new ArrayList<>(BATCH);
            for (TrimmedFood food = reader.next(); food != null; food = reader.next()) {
                batch.add(food);
                if (batch.size() == BATCH) {
                    loaded += store(batch, seen);
                    batch.clear();
                }
            }
            loaded += store(batch, seen);
        }
        return new Result(loaded, retireUnseen(seen));
    }

    // Reads the whole file once, which also proves it is complete.
    private static int countFoods(Path file) throws IOException {
        try (FoodFile.Reader reader = new FoodFile.Reader(file)) {
            int count = 0;
            while (reader.next() != null) {
                count++;
            }
            return count;
        }
    }

    private int store(List<TrimmedFood> foods, BitSet seen) {
        if (foods.isEmpty()) {
            return 0;
        }
        transaction.executeWithoutResult(status -> {
            List<Object> values = new ArrayList<>(foods.size() * FOOD_COLUMNS);
            for (TrimmedFood food : foods) {
                Collections.addAll(values, food.key(), food.branded() ? "BRANDED" : "PLAIN", food.name(),
                        food.brand(), food.gtin(), food.basis().name());
                values.addAll(food.nutrients());
            }
            jdbc.update(FOOD_SQL.formatted(String.join(",", Collections.nCopies(foods.size(), FOOD_ROW))),
                    values.toArray());

            Map<String, Long> ids = new HashMap<>();
            jdbc.query("select id, food_key from food_items where food_key in (" + marks(foods.size()) + ")",
                    row -> {
                        ids.put(row.getString(2), row.getLong(1));
                    }, foods.stream().map(TrimmedFood::key).toArray());
            ids.values().forEach(id -> seen.set(Math.toIntExact(id)));

            jdbc.update("delete from food_item_measures where food_item_id in (" + marks(ids.size()) + ")",
                    ids.values().toArray());
            List<Object[]> measures = new ArrayList<>();
            for (TrimmedFood food : foods) {
                for (int i = 0; i < food.measures().size(); i++) {
                    Measure measure = food.measures().get(i);
                    measures.add(new Object[]{ids.get(food.key()), i, measure.label(),
                            measure.unit() == FoodUnit.MEASURE ? null : measure.unit().name(),
                            measure.unitQuantity(), measure.basisAmount()});
                }
            }
            jdbc.batchUpdate(MEASURE_SQL, measures);
        });
        return foods.size();
    }

    private int retireUnseen(BitSet seen) {
        int retired = 0;
        long after = 0;
        while (true) {
            List<Long> page = jdbc.queryForList(
                    "select id from food_items where id > ? and retired = 0 order by id limit " + BATCH,
                    Long.class, after);
            if (page.isEmpty()) {
                return retired;
            }
            Object[] gone = page.stream().filter(id -> !seen.get(Math.toIntExact(id))).toArray();
            if (gone.length > 0) {
                retired += jdbc.update("update food_items set retired = 1 where id in (" + marks(gone.length) + ")",
                        gone);
            }
            after = page.getLast();
        }
    }

    private static String marks(int count) {
        return String.join(", ", Collections.nCopies(count, "?"));
    }
}
