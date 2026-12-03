-- AgroLoop: db/queries.sql (5-жұмыс). Әр сұрауда қай прецедентке керек екені жазылған.
-- Іске қосу: sqlite3 agroloop.db < db/schema.sql  ->  sqlite3 agroloop.db < db/queries.sql

-- Прецедент: UC02 Қалдық партиясын жариялау (жарияланған ашық партиялар және бұзылуға қалған уақыт)  [JOIN]
SELECT b.id, e.name AS enterprise, c.name AS category, b.weight_kg, b.expires_at,
       ROUND((julianday(b.expires_at) - julianday('2026-12-01 08:00')) * 24, 1) AS hours_left
FROM waste_batches b
JOIN enterprises e ON e.id = b.enterprise_id
JOIN waste_categories c ON c.id = b.category_id
WHERE b.status = 'open'
ORDER BY b.expires_at;

-- Прецедент: UC05 Фермерді автоматты сәйкестендіру (5-партияға үміткер фермалар: санат сәйкес, сыйымдылық жеткілікті)  [JOIN]
SELECT f.id, f.name, f.rating, fa.daily_capacity_kg, f.max_radius_km
FROM waste_batches b
JOIN farm_accepted fa ON fa.category_id = b.category_id
JOIN farms f ON f.id = fa.farm_id
WHERE b.id = 5 AND fa.daily_capacity_kg >= b.weight_kg
ORDER BY f.rating DESC;

-- Прецедент: UC12 Экологиялық есепті көру (кәсіпорын бойынша жеткізілген қалдық және үнемделген CO2)  [JOIN, GROUP BY]
SELECT e.name AS enterprise, COUNT(p.id) AS deliveries,
       ROUND(SUM(p.actual_weight_kg), 1) AS diverted_kg,
       ROUND(SUM(p.actual_weight_kg * c.co2_factor_kg), 1) AS co2_saved_kg
FROM pickups p
JOIN matches m ON m.id = p.match_id
JOIN waste_batches b ON b.id = m.batch_id
JOIN enterprises e ON e.id = b.enterprise_id
JOIN waste_categories c ON c.id = b.category_id
WHERE p.status = 'delivered'
GROUP BY e.id, e.name
ORDER BY co2_saved_kg DESC;

-- Прецедент: UC11 Пікір және баға қалдыру (фермалардың орташа бағасы және қабылдаған көлемі)  [JOIN, GROUP BY]
SELECT f.name, ROUND(AVG(r.rating), 2) AS avg_rating, COUNT(DISTINCT p.id) AS deliveries,
       ROUND(SUM(p.actual_weight_kg), 1) AS received_kg
FROM farms f
JOIN matches m ON m.farm_id = f.id
JOIN pickups p ON p.match_id = m.id
LEFT JOIN reviews r ON r.pickup_id = p.id AND r.target_user_id = f.owner_user_id
WHERE p.status = 'delivered'
GROUP BY f.id, f.name
ORDER BY received_kg DESC;

-- Прецедент: UC06 Ұсынысты қабылдау / қабылдамау (фермалардың ұсынысты қабылдау үлесі)  [JOIN, GROUP BY]
SELECT f.name, COUNT(*) AS proposals, SUM(m.status = 'accepted') AS accepted,
       ROUND(100.0 * SUM(m.status = 'accepted') / COUNT(*), 0) AS accept_pct
FROM matches m JOIN farms f ON f.id = m.farm_id
GROUP BY f.id, f.name
ORDER BY accept_pct DESC;

-- Прецедент: UC08 Тасымал тапсырмасын қабылдау (тасымалдаушының тапсырмалары: көлік, уақыт, мәртебе)  [JOIN]
SELECT u.full_name AS driver, v.plate, p.scheduled_at, p.status, b.weight_kg, f.name AS farm
FROM pickups p
JOIN vehicles v ON v.id = p.vehicle_id
JOIN users u ON u.id = v.driver_id
JOIN matches m ON m.id = p.match_id
JOIN waste_batches b ON b.id = m.batch_id
JOIN farms f ON f.id = m.farm_id
ORDER BY p.scheduled_at;

-- Прецедент: UC04 Партияны модерациялау (қабылданбаған партиялар және себептері)  [JOIN]
SELECT b.id, e.name AS enterprise, c.name AS category, mc.reason, mc.checked_at
FROM moderation_checks mc
JOIN waste_batches b ON b.id = mc.batch_id
JOIN enterprises e ON e.id = b.enterprise_id
JOIN waste_categories c ON c.id = b.category_id
WHERE mc.result = 'rejected';

-- Прецедент: UC14 Хабарлама алу (пайдаланушының оқылмаған хабарламалары, мысалы фермер 5)  [JOIN]
SELECT u.full_name, n.type, n.message, n.created_at
FROM notifications n JOIN users u ON u.id = n.user_id
WHERE n.user_id = 5 AND n.is_read = 0
ORDER BY n.created_at DESC;
