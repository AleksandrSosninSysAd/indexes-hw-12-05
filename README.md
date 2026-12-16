# Домашнее задание «Индексы»
Автор: Соснин Александр

Все запросы собраны в файле [queries.sql](queries.sql). Выполнено в CLI MySQL 8.0.46 на базе sakila.

## Задание 1
```sql
SELECT ROUND(SUM(index_length)/SUM(data_length)*100, 2) AS index_to_data_percent
FROM information_schema.TABLES
WHERE table_schema='sakila' AND table_type='BASE TABLE';
```
Результат: **54.68%** — суммарный размер индексов составляет ~54.7% от размера данных. В sakila много внешних ключей, каждый тянет индекс, поэтому индексы «весят» больше половины данных. Это иллюстрация цены индексов: ускоряют SELECT, но занимают место и замедляют INSERT/UPDATE/DELETE.
![Задание 1](1.png)

## Задание 2
### Исходный запрос и план «до»
```sql
EXPLAIN ANALYZE
SELECT DISTINCT CONCAT(c.last_name, ' ', c.first_name),
       SUM(p.amount) OVER (PARTITION BY c.customer_id, f.title)
FROM payment p, rental r, customer c, inventory i, film f
WHERE DATE(p.payment_date) = '2005-07-30'
  AND p.payment_date = r.rental_date
  AND r.customer_id = c.customer_id
  AND i.inventory_id = r.inventory_id;
```
![План до](2.png)

### Узкие места
1. `DATE(p.payment_date)=...` — функция над колонкой → в плане `Filter: cast(p.payment_date as date)` + `Table scan on p (rows=16044)`: индекс не используется. Лечение: диапазон `>= '2005-07-30' AND < '2005-07-31'`.
2. `film` без условия join → `Inner hash join (no condition)`: 634×1000 = 634000 строк (cross join). Лечение: `f.film_id = i.film_id`.
3. Связь payment↔rental по датам `p.payment_date = r.rental_date` → `lookup on r using rental_date`, loops=634000, колонки без индексов. Лечение: FK `p.rental_id = r.rental_id`.
4. Неявные джойны запятыми + DISTINCT поверх окна → `Temporary table with deduplication` раздувался до 642000 входных строк; после исправления связей работает на корректных 634.
5. Нет индекса по payment_date → добавлен `idx_payment_payment_date`.

### Оптимизация
```sql
CREATE INDEX idx_payment_payment_date ON payment (payment_date);
```
![Создание индекса](3.png)
```sql
EXPLAIN ANALYZE
SELECT DISTINCT CONCAT(c.last_name, ' ', c.first_name) AS customer_name,
       SUM(p.amount) OVER (PARTITION BY c.customer_id, f.title) AS sum_per_customer_film
FROM payment p
JOIN rental r    ON r.rental_id = p.rental_id
JOIN customer c  ON c.customer_id = r.customer_id
JOIN inventory i ON i.inventory_id = r.inventory_id
JOIN film f      ON f.film_id = i.film_id
WHERE p.payment_date >= '2005-07-30'
  AND p.payment_date <  '2005-07-31';
```
![План после](4.png)

### Сравнение до/после
| Маркер | До | После |
|---|---|---|
| Доступ к payment | Table scan on p, rows=16044 | Index range scan using idx_payment_payment_date, rows=634 |
| Связь с film | Inner hash join (no condition), 634000 | Single-row index lookup on f using PRIMARY, loops=634 |
| Связь payment↔rental | lookup on r using rental_date, loops=634000 | lookup on r using PRIMARY (rental_id), loops=634 |
| Строк в оконной агрегации/сортировке | 642000 | 634 |
| Фактическое время | 24509 ms (24.53 s) | ~30 ms (0.03 s) |

Ускорение ~в 800 раз. Разница итоговых строк (391 до / 599 после) ожидаема: до оптимизации cross join делал partition-суммы вырожденными, после — суммы считаются осмысленно по паре клиент+фильм.

## Задание 3*
Типы индексов PostgreSQL, которых нет в MySQL: **GiST, SP-GiST, GIN, BRIN** (плюс расширяемые через extensions: bloom, rum).
- GIN — обобщённый инвертированный индекс «значение → список строк»: массивы, jsonb, полнотекстовый поиск tsvector;
- GiST — обобщённое дерево поиска для нестандартных типов: геометрия, диапазоны, нечёткий поиск;
- SP-GiST — несбалансированные структуры (квадродеревья, k-d деревья, trie): пространственные данные, строки;
- BRIN — min/max по диапазонам блоков, для огромных таблиц с естественным порядком (временные ряды), занимает копейки.
В MySQL есть B-tree, Hash (движок Memory; в InnoDB — адаптивный hash), R-tree (spatial), FULLTEXT (инвертированный), поэтому уникальны именно GiST/SP-GiST/GIN/BRIN. Причина: в PostgreSQL расширяемая подсистема методов доступа (`CREATE INDEX ... USING`), в MySQL набор типов индекса задан движком.
