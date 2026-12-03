-- Триггерлердің теріс тесттері: әр INSERT қате беруі керек (бөлек орындаңыз).
-- T2 күтілетін қате: «Фермер бұл қалдық санатын қабылдамайды» (сүт, 7-партия -> 1-ферма сүтті қабылдамайды)
INSERT INTO matches(batch_id, farm_id, score, distance_km, proposed_at) VALUES (7, 1, 0.5, 20, '2026-12-01 08:00');

-- T3 күтілетін қате: «Тасымал уақыты қалдықтың жарамдылық мерзімінен асып кетеді» (сүт 12 сағат, келесі күнге жоспарланған)
INSERT INTO matches(id, batch_id, farm_id, score, distance_km, proposed_at) VALUES (20, 7, 2, 0.8, 38, '2026-12-01 08:00');
INSERT INTO pickups(match_id, vehicle_id, scheduled_at) VALUES (20, 2, '2026-12-02 09:00');

-- T4 күтілетін қате: «Пікір тек жеткізілген тасымалға қалдырылады» (жеткізілмеген тасымал)
INSERT INTO pickups(id, match_id, vehicle_id, scheduled_at, status) VALUES (30, 20, 2, '2026-12-01 09:00', 'scheduled');
INSERT INTO reviews(pickup_id, author_user_id, target_user_id, rating, created_at) VALUES (30, 3, 6, 5, '2026-12-01 12:00');
