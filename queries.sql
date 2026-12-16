-- Задание 1: процент размера индексов к размеру данных
SELECT ROUND(SUM(index_length)/SUM(data_length)*100, 2) AS index_to_data_percent
FROM information_schema.TABLES
WHERE table_schema='sakila' AND table_type='BASE TABLE';

-- Задание 2: исходный запрос (как в задании)
EXPLAIN ANALYZE
SELECT DISTINCT CONCAT(c.last_name, ' ', c.first_name),
       SUM(p.amount) OVER (PARTITION BY c.customer_id, f.title)
FROM payment p, rental r, customer c, inventory i, film f
WHERE DATE(p.payment_date) = '2005-07-30'
  AND p.payment_date = r.rental_date
  AND r.customer_id = c.customer_id
  AND i.inventory_id = r.inventory_id;

-- Оптимизация: индекс
CREATE INDEX idx_payment_payment_date ON payment (payment_date);

-- Оптимизированный запрос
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
