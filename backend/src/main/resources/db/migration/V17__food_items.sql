-- V17. The shared food copy: what foods hold per 100 g or 100 ml.
--
-- Filled by hand from the public USDA FoodData Central file, never by a user, so
-- nothing here belongs to an account. A null nutrient means the source did not
-- give it, which is not the same as zero.
--
-- food_key stays the same when USDA publishes a new file, which its own ids do
-- not. A food that is gone from a newer file is marked retired, not deleted.
-- basis says what the numbers are for: 100 g or 100 ml.
--
-- The search reads the fulltext key. MySQL leaves words under three letters out of
-- it, so a search that short goes by the start of the name, through the other key.
-- Only MySQL runs what is inside the /*! */ marks. The fast tests run this file on
-- H2, which has no fulltext key and reads it as a comment.

create table food_items (
    id bigint not null auto_increment,
    food_key varchar(40) not null,
    kind enum ('BRANDED','PLAIN') not null,
    name varchar(200) not null,
    brand varchar(120),
    gtin char(14),
    basis enum ('G','ML') not null,
    kcal decimal(9,3) not null,
    protein_g decimal(9,3),
    carbs_g decimal(9,3),
    fat_g decimal(9,3),
    fiber_g decimal(9,3),
    sugar_g decimal(9,3),
    saturated_fat_g decimal(9,3),
    sodium_mg decimal(9,3),
    retired bit not null,
    primary key (id),
    constraint uk_food_items_key unique (food_key),
    constraint uk_food_items_gtin unique (gtin),
    key idx_food_items_kind_name (kind, retired, name)
    /*! , fulltext key ft_food_items_name (name, brand) */
) engine=InnoDB default charset=utf8mb4 collate=utf8mb4_0900_ai_ci;

-- The household amounts of a food, such as "1 cup" or "1 large", and what each
-- one comes to in the food's basis. unit and unit_quantity are set only when the
-- amount is a volume, which is what lets a spoon be worked out from a cup.
create table food_item_measures (
    id bigint not null auto_increment,
    food_item_id bigint not null,
    order_index integer not null,
    label varchar(100) not null,
    unit varchar(16),
    unit_quantity decimal(9,3),
    basis_amount decimal(10,3) not null,
    primary key (id),
    constraint uk_food_item_measures_order unique (food_item_id, order_index),
    constraint fk_food_item_measures_item foreign key (food_item_id) references food_items (id)
) engine=InnoDB default charset=utf8mb4 collate=utf8mb4_0900_ai_ci;
