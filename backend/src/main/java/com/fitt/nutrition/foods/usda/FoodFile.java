package com.fitt.nutrition.foods.usda;

import com.fitt.nutrition.units.Basis;
import com.fitt.nutrition.units.FoodUnit;
import com.fitt.nutrition.units.Measure;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.stream.Collectors;
import java.util.zip.GZIPInputStream;
import java.util.zip.GZIPOutputStream;

// The small compressed file between the trim and the load: tab separated lines, F for
// a food and M for a measure of the food above it. The last line says how many foods
// there are, so a file that was cut short is refused and never half loaded.
final class FoodFile {

    private static final String FIRST_LINE = "FITT-FOODS\t1";
    private static final String LAST_LINE = "END\t";

    private FoodFile() {
    }

    static void write(Path path, Iterable<TrimmedFood> foods) throws IOException {
        try (BufferedWriter out = new BufferedWriter(new OutputStreamWriter(
                new GZIPOutputStream(Files.newOutputStream(path)), StandardCharsets.UTF_8))) {
            out.write(FIRST_LINE + "\n");
            int count = 0;
            for (TrimmedFood food : foods) {
                List<Object> cells = new ArrayList<>(Arrays.asList("F", food.key(),
                        food.branded() ? "BRANDED" : "PLAIN", food.name(), food.brand(), food.gtin(), food.basis()));
                cells.addAll(food.nutrients());
                out.write(line(cells));
                for (Measure measure : food.measures()) {
                    out.write(line(Arrays.asList("M", measure.label(), measure.unit(), measure.unitQuantity(),
                            measure.basisAmount())));
                }
                count++;
            }
            out.write(LAST_LINE + count + "\n");
        }
    }

    private static String line(List<?> cells) {
        return cells.stream().map(FoodFile::cell).collect(Collectors.joining("\t", "", "\n"));
    }

    private static String cell(Object value) {
        if (value == null) {
            return "";
        }
        return value instanceof BigDecimal number ? number.toPlainString() : value.toString();
    }

    static final class Reader implements Closeable {

        private final BufferedReader in;
        private String line;
        private int count;

        Reader(Path path) throws IOException {
            in = new BufferedReader(new InputStreamReader(
                    new GZIPInputStream(Files.newInputStream(path)), StandardCharsets.UTF_8));
            if (!FIRST_LINE.equals(in.readLine())) {
                in.close();
                throw new IOException("Not a FITT food file: " + path.getFileName());
            }
            line = in.readLine();
        }

        // The next food, or null after the last one. Throws when the file ends early.
        TrimmedFood next() throws IOException {
            if (line != null && line.equals(LAST_LINE + count)) {
                return null;
            }
            if (line == null || !line.startsWith("F\t")) {
                throw new IOException("The food file is damaged or cut short after " + count + " foods");
            }
            String[] cells = cells(7 + TrimmedFood.NUTRIENTS);
            List<BigDecimal> nutrients = new ArrayList<>();
            for (int i = 0; i < TrimmedFood.NUTRIENTS; i++) {
                nutrients.add(number(cells[7 + i]));
            }
            List<Measure> measures = new ArrayList<>();
            while ((line = in.readLine()) != null && line.startsWith("M\t")) {
                String[] measure = cells(5);
                measures.add(new Measure(measure[1], FoodUnit.valueOf(measure[2]),
                        number(measure[3]), number(measure[4])));
            }
            count++;
            return new TrimmedFood(cells[1], "BRANDED".equals(cells[2]), cells[3], text(cells[4]), text(cells[5]),
                    Basis.valueOf(cells[6]), Collections.unmodifiableList(nutrients), List.copyOf(measures));
        }

        private String[] cells(int expected) throws IOException {
            String[] cells = line.split("\t", -1);
            if (cells.length != expected) {
                throw new IOException("The food file is damaged after " + count + " foods");
            }
            return cells;
        }

        private static String text(String cell) {
            return cell.isEmpty() ? null : cell;
        }

        private static BigDecimal number(String cell) {
            return cell.isEmpty() ? null : new BigDecimal(cell);
        }

        @Override
        public void close() throws IOException {
            in.close();
        }
    }
}
