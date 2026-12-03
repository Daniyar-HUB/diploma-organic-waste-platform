-- AgroLoop: қоғамдық тамақтандыру мен фермерлерді байланыстыратын органикалық қалдық платформасы (5-жұмыс)
-- СУБД: SQLite 3 (PostgreSQL-ге де оңай бейімделеді). Үшінші қалыпты форма (3NF) сақталған.
PRAGMA foreign_keys = ON;

DROP VIEW IF EXISTS v_eco_stats;
DROP TABLE IF EXISTS audit_log; DROP TABLE IF EXISTS notifications; DROP TABLE IF EXISTS reviews;
DROP TABLE IF EXISTS pickups; DROP TABLE IF EXISTS matches; DROP TABLE IF EXISTS moderation_checks;
DROP TABLE IF EXISTS waste_batches; DROP TABLE IF EXISTS vehicles; DROP TABLE IF EXISTS farm_accepted;
DROP TABLE IF EXISTS farms; DROP TABLE IF EXISTS enterprises; DROP TABLE IF EXISTS waste_categories;
DROP TABLE IF EXISTS users; DROP TABLE IF EXISTS roles;

CREATE TABLE roles (
  id INTEGER PRIMARY KEY, code VARCHAR(30) NOT NULL UNIQUE, name VARCHAR(100) NOT NULL);

CREATE TABLE users (
  id INTEGER PRIMARY KEY, full_name VARCHAR(100) NOT NULL, email VARCHAR(100) NOT NULL UNIQUE, phone VARCHAR(20) NOT NULL,
  password_hash VARCHAR(100) NOT NULL, role_id INTEGER NOT NULL REFERENCES roles(id),
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP);

-- Қалдық санаты: сақтау мерзімі, салқындату қажеттілігі, қолдану түрі
CREATE TABLE waste_categories (
  id INTEGER PRIMARY KEY, name VARCHAR(100) NOT NULL UNIQUE,
  usage_type VARCHAR(10) NOT NULL CHECK (usage_type IN ('feed','compost','biogas')),
  max_storage_hours INTEGER NOT NULL CHECK (max_storage_hours > 0),
  needs_cold_chain INTEGER NOT NULL DEFAULT 0 CHECK (needs_cold_chain IN (0,1)),
  co2_factor_kg DECIMAL(4,2) NOT NULL CHECK (co2_factor_kg >= 0));  -- 1 кг қалдықты полигонға жібермеуден үнемделген CO2-экв.

CREATE TABLE enterprises (
  id INTEGER PRIMARY KEY, owner_user_id INTEGER NOT NULL REFERENCES users(id),
  name VARCHAR(100) NOT NULL, kind VARCHAR(20) NOT NULL CHECK (kind IN ('restaurant','canteen','cafe','bakery')),
  bin VARCHAR(12) NOT NULL UNIQUE, address VARCHAR(200) NOT NULL, lat DOUBLE NOT NULL, lon DOUBLE NOT NULL);

CREATE TABLE farms (
  id INTEGER PRIMARY KEY, owner_user_id INTEGER NOT NULL REFERENCES users(id),
  name VARCHAR(100) NOT NULL, bin_iin VARCHAR(12) NOT NULL UNIQUE, address VARCHAR(200) NOT NULL, lat DOUBLE NOT NULL, lon DOUBLE NOT NULL,
  max_radius_km DECIMAL(6,1) NOT NULL CHECK (max_radius_km > 0),
  receive_from VARCHAR(5) NOT NULL, receive_to VARCHAR(5) NOT NULL,          -- қабылдау уақыты (HH:MM)
  rating DECIMAL(2,1) NOT NULL DEFAULT 5.0 CHECK (rating BETWEEN 1 AND 5));

-- Фермер қандай санатты және тәулігіне қанша кг қабылдай алады (көп-көпке байланыс)
CREATE TABLE farm_accepted (
  farm_id INTEGER NOT NULL REFERENCES farms(id), category_id INTEGER NOT NULL REFERENCES waste_categories(id),
  daily_capacity_kg DECIMAL(8,1) NOT NULL CHECK (daily_capacity_kg > 0),
  PRIMARY KEY (farm_id, category_id));

CREATE TABLE vehicles (
  id INTEGER PRIMARY KEY, driver_id INTEGER NOT NULL REFERENCES users(id), plate VARCHAR(10) NOT NULL UNIQUE,
  capacity_kg DECIMAL(8,1) NOT NULL CHECK (capacity_kg > 0), has_cooler INTEGER NOT NULL DEFAULT 0 CHECK (has_cooler IN (0,1)));

CREATE TABLE waste_batches (
  id INTEGER PRIMARY KEY, enterprise_id INTEGER NOT NULL REFERENCES enterprises(id),
  category_id INTEGER NOT NULL REFERENCES waste_categories(id),
  weight_kg DECIMAL(8,1) NOT NULL CHECK (weight_kg > 0), ready_from DATETIME NOT NULL, expires_at DATETIME,
  status VARCHAR(20) NOT NULL DEFAULT 'pending_moderation'
    CHECK (status IN ('pending_moderation','open','matched','picked_up','delivered','expired','rejected')),
  note VARCHAR(200), created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP);

CREATE TABLE moderation_checks (
  id INTEGER PRIMARY KEY, batch_id INTEGER NOT NULL REFERENCES waste_batches(id),
  moderator_id INTEGER NOT NULL REFERENCES users(id),
  result VARCHAR(10) NOT NULL CHECK (result IN ('approved','rejected')), reason VARCHAR(200), checked_at DATETIME NOT NULL);

CREATE TABLE matches (
  id INTEGER PRIMARY KEY, batch_id INTEGER NOT NULL REFERENCES waste_batches(id),
  farm_id INTEGER NOT NULL REFERENCES farms(id), score DECIMAL(4,2) NOT NULL, distance_km DECIMAL(6,1) NOT NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'proposed' CHECK (status IN ('proposed','accepted','rejected','expired')),
  proposed_at DATETIME NOT NULL, responded_at DATETIME, UNIQUE (batch_id, farm_id));

CREATE TABLE pickups (
  id INTEGER PRIMARY KEY, match_id INTEGER NOT NULL UNIQUE REFERENCES matches(id),
  vehicle_id INTEGER NOT NULL REFERENCES vehicles(id), scheduled_at DATETIME NOT NULL,
  picked_at DATETIME, delivered_at DATETIME, actual_weight_kg DECIMAL(8,1) CHECK (actual_weight_kg IS NULL OR actual_weight_kg > 0),
  status VARCHAR(20) NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','picked_up','delivered','cancelled')));

CREATE TABLE reviews (
  id INTEGER PRIMARY KEY, pickup_id INTEGER NOT NULL REFERENCES pickups(id),
  author_user_id INTEGER NOT NULL REFERENCES users(id), target_user_id INTEGER NOT NULL REFERENCES users(id),
  rating INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 5), comment VARCHAR(300), created_at DATETIME NOT NULL,
  UNIQUE (pickup_id, author_user_id));

CREATE TABLE notifications (
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
  type VARCHAR(20) NOT NULL, message VARCHAR(300) NOT NULL, is_read INTEGER NOT NULL DEFAULT 0, created_at DATETIME NOT NULL);

CREATE TABLE audit_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER REFERENCES users(id), action VARCHAR(30) NOT NULL, entity VARCHAR(30) NOT NULL,
  entity_id INTEGER NOT NULL, details VARCHAR(200), created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP);

CREATE INDEX idx_batches_status ON waste_batches(status, expires_at);
CREATE INDEX idx_matches_batch ON matches(batch_id);
CREATE INDEX idx_pickups_vehicle ON pickups(vehicle_id, scheduled_at);

-- ---------------- ТРИГГЕРЛЕР (қиын жердің негізгі ережелері дерекқорда да қайталанады) ----------------
-- T1: партия құрылғанда жарамдылық мерзімі санат бойынша автоматты есептеледі
CREATE TRIGGER trg_batch_expiry AFTER INSERT ON waste_batches WHEN NEW.expires_at IS NULL
BEGIN
  UPDATE waste_batches SET expires_at = datetime(NEW.ready_from, '+' ||
    (SELECT max_storage_hours FROM waste_categories WHERE id = NEW.category_id) || ' hours') WHERE id = NEW.id;
END;

-- T2: фермер қабылдамайтын санатқа ұсыныс жасауға болмайды
CREATE TRIGGER trg_match_category BEFORE INSERT ON matches
WHEN NOT EXISTS (SELECT 1 FROM waste_batches b JOIN farm_accepted fa ON fa.category_id = b.category_id
                 WHERE b.id = NEW.batch_id AND fa.farm_id = NEW.farm_id)
BEGIN SELECT RAISE(ABORT, 'Фермер бұл қалдық санатын қабылдамайды'); END;

-- T3: тасымал мерзімнен кеш жоспарлануға, көлік сыйымдылығынан артық тиеуге,
--     салқындатқышсыз көлікпен «салқын тізбекті» қалдық тасуға болмайды
CREATE TRIGGER trg_pickup_rules BEFORE INSERT ON pickups
BEGIN
  SELECT RAISE(ABORT, 'Тасымал уақыты қалдықтың жарамдылық мерзімінен асып кетеді')
  WHERE NEW.scheduled_at > (SELECT b.expires_at FROM matches m JOIN waste_batches b ON b.id = m.batch_id WHERE m.id = NEW.match_id);
  SELECT RAISE(ABORT, 'Көлік сыйымдылығы жетіспейді')
  WHERE (SELECT b.weight_kg FROM matches m JOIN waste_batches b ON b.id = m.batch_id WHERE m.id = NEW.match_id)
        > (SELECT capacity_kg FROM vehicles WHERE id = NEW.vehicle_id);
  SELECT RAISE(ABORT, 'Бұл санатқа салқындатқышы бар көлік керек')
  WHERE (SELECT c.needs_cold_chain FROM matches m JOIN waste_batches b ON b.id = m.batch_id
         JOIN waste_categories c ON c.id = b.category_id WHERE m.id = NEW.match_id) = 1
    AND (SELECT has_cooler FROM vehicles WHERE id = NEW.vehicle_id) = 0;
END;

-- T4: пікірді тек жеткізілген тасымалға ғана қалдыруға болады
CREATE TRIGGER trg_review_delivered BEFORE INSERT ON reviews
WHEN (SELECT status FROM pickups WHERE id = NEW.pickup_id) <> 'delivered'
BEGIN SELECT RAISE(ABORT, 'Пікір тек жеткізілген тасымалға қалдырылады'); END;

-- T5: тасымал жеткізілгенде партия мәртебесі жаңарады және аудит журналына жазылады
CREATE TRIGGER trg_pickup_delivered AFTER UPDATE OF status ON pickups WHEN NEW.status = 'delivered'
BEGIN
  UPDATE waste_batches SET status = 'delivered'
   WHERE id = (SELECT batch_id FROM matches WHERE id = NEW.match_id);
  INSERT INTO audit_log(action, entity, entity_id, details, created_at)
  VALUES ('delivered', 'pickup', NEW.id, 'actual_weight_kg=' || IFNULL(NEW.actual_weight_kg,'?'), CURRENT_TIMESTAMP);
END;

-- Экологиялық әсер: кәсіпорын бойынша жеткізілген қалдық және үнемделген CO2
CREATE VIEW v_eco_stats AS
SELECT e.id AS enterprise_id, e.name AS enterprise, COUNT(p.id) AS deliveries,
       ROUND(SUM(p.actual_weight_kg),1) AS diverted_kg,
       ROUND(SUM(p.actual_weight_kg * c.co2_factor_kg),1) AS co2_saved_kg
FROM pickups p JOIN matches m ON m.id = p.match_id JOIN waste_batches b ON b.id = m.batch_id
JOIN enterprises e ON e.id = b.enterprise_id JOIN waste_categories c ON c.id = b.category_id
WHERE p.status = 'delivered' GROUP BY e.id, e.name;

-- ---------------- ТЕСТ ДЕРЕКТЕР (әр кестеге ≥ 5 жазба) ----------------
INSERT INTO roles VALUES (1,'enterprise','Кәсіпорын өкілі'),(2,'farmer','Фермер'),(3,'driver','Тасымалдаушы'),(4,'moderator','Модератор'),(5,'admin','Әкімші'),(6,'auditor','Аудитор (тек көреді)');

INSERT INTO users(id,full_name,email,phone,password_hash,role_id,created_at) VALUES
(1,'Асел Нұрланқызы','asel@dastarkhan.kz','+77011110001','h$1',1,'2026-09-01'),
(2,'Ержан Мақсатов','erzhan@bakery-almaty.kz','+77011110002','h$2',1,'2026-09-03'),
(3,'Дина Сәрсенова','dina@kazgu-canteen.kz','+77011110003','h$3',1,'2026-09-05'),
(4,'Марат Оспанов','marat@cafechain.kz','+77011110004','h$4',1,'2026-09-07'),
(5,'Болат Темірханов','bolat@talgar-farm.kz','+77021110005','h$5',2,'2026-09-10'),
(6,'Гүлнар Исаева','gulnar@esik-agro.kz','+77021110006','h$6',2,'2026-09-11'),
(7,'Нұрсұлтан Жақыпов','nursultan@kaskelen-eco.kz','+77021110007','h$7',2,'2026-09-12'),
(8,'Айдос Бекенов','aidos@ile-pig.kz','+77021110008','h$8',2,'2026-09-14'),
(9,'Серік Қалиев','serik@driver.kz','+77031110009','h$9',3,'2026-09-15'),
(10,'Руслан Ахмедов','ruslan@driver.kz','+77031110010','h$10',3,'2026-09-16'),
(11,'Зарина Төлеуова','zarina@agroloop.kz','+77041110011','h$11',4,'2026-08-30');

INSERT INTO waste_categories VALUES
(1,'Көкөніс-жеміс қалдығы','feed',24,0,0.45),
(2,'Нан-тоқаш өнімдері','feed',48,0,0.60),
(3,'Сүт өнімдері','feed',12,1,0.90),
(4,'Піскен тағам қалдығы','biogas',10,1,0.80),
(5,'Кофе қалдығы','compost',72,0,0.30),
(6,'Ет-сүйек қалдығы','biogas',12,1,1.20),
(7,'Пайдаланылған май','biogas',168,0,2.10);

INSERT INTO enterprises VALUES
(1,1,'Дастархан мейрамханасы','restaurant','110240001111','Абай даңғ. 52, Алматы',43.2380,76.9450),
(2,2,'Алматы нан-тоқаш зауыты','bakery','110240002222','Райымбек даңғ. 210, Алматы',43.2810,76.9990),
(3,3,'ҚазҰУ студенттік асханасы','canteen','110240003333','Әл-Фараби даңғ. 71, Алматы',43.2240,76.9300),
(4,4,'CoffeeLine кафесі (Достық)','cafe','110240004444','Достық даңғ. 91, Алматы',43.2330,76.9570),
(5,4,'CoffeeLine кафесі (Самал)','cafe','110240005555','Самал-2, 111, Алматы',43.2350,76.9560);

INSERT INTO farms VALUES
(1,5,'Талғар Фермер Хаус','150340001111','Талғар қ.',43.3000,77.2400,45,'08:00','18:00',4.8),
(2,6,'Есік Агро','150340002222','Есік қ.',43.3550,77.4500,60,'07:00','20:00',4.5),
(3,7,'Қарасай Эко-ферма','150340003333','Қаскелең қ.',43.2000,76.6200,40,'09:00','17:00',4.9),
(4,8,'Іле шошқа шаруашылығы','150340004444','Өтеген батыр ауд.',43.4300,77.0600,50,'06:00','22:00',4.2),
(5,8,'Іле биогаз станциясы','150340005555','Өтеген батыр ауд.',43.4400,77.0800,70,'00:00','23:59',4.6);

INSERT INTO farm_accepted VALUES
(1,1,300),(1,2,200),(2,1,500),(2,2,400),(2,3,150),(3,1,200),(3,5,100),(4,2,300),(4,3,120),
(5,4,400),(5,6,300),(5,7,200),(5,1,250);

INSERT INTO vehicles VALUES
(1,9,'777ABC02',500,0),(2,9,'123KZA05',300,1),(3,10,'456MNO02',800,0),(4,10,'890XYZ05',400,1),(5,10,'321QWE05',1000,1);

-- Партиялар: 1-4 тарих (жеткізілген), 5-9 қазіргі партиялар (2026-12-01 күніне)
INSERT INTO waste_batches(id,enterprise_id,category_id,weight_kg,ready_from,status,note,created_at) VALUES
(1,1,1,60,'2026-11-20 09:00','delivered','Көкөніс тазалау қалдығы','2026-11-19'),
(2,2,2,120,'2026-11-21 08:00','delivered','Өткен күнгі нан','2026-11-20'),
(3,3,1,90,'2026-11-22 10:00','delivered','Асхана қалдығы','2026-11-21'),
(4,4,5,25,'2026-11-23 15:00','delivered','Кофе қалдығы','2026-11-22'),
(5,1,1,80,'2026-12-01 10:00','open','Таңғы дайындық қалдығы','2026-11-30'),
(6,2,2,200,'2026-12-01 07:30','open','Нан қалдығы','2026-11-30'),
(7,3,3,40,'2026-12-01 09:00','open','Ашытылған сүт','2026-11-30'),
(8,5,4,30,'2026-12-01 14:00','open','Піскен тағам','2026-11-30'),
(9,4,6,15,'2026-11-30 12:00','rejected','Ет-сүйек (қауіпсіздік тексеруінен өтпеді)','2026-11-30'),
(10,5,5,18,'2026-11-25 15:00','delivered','Кофе қалдығы','2026-11-24');

INSERT INTO moderation_checks VALUES
(1,1,11,'approved',NULL,'2026-11-19 18:00'),(2,2,11,'approved',NULL,'2026-11-20 18:10'),
(3,3,11,'approved',NULL,'2026-11-21 17:30'),(4,4,11,'approved',NULL,'2026-11-22 16:00'),
(5,5,11,'approved',NULL,'2026-11-30 17:00'),(6,6,11,'approved',NULL,'2026-11-30 17:05'),
(7,7,11,'approved',NULL,'2026-11-30 17:10'),(8,8,11,'approved',NULL,'2026-11-30 17:20'),
(9,9,11,'rejected','Ет-сүйек қалдығы: ветеринарлық куәлік жоқ','2026-11-30 12:30'),
(10,10,11,'approved',NULL,'2026-11-24 18:00');

INSERT INTO matches VALUES
(1,1,1,0.91,22.5,'accepted','2026-11-19 18:30','2026-11-19 19:00'),
(2,2,4,0.88,18.0,'accepted','2026-11-20 18:30','2026-11-20 19:10'),
(3,3,2,0.84,38.0,'accepted','2026-11-21 18:00','2026-11-21 18:40'),
(4,4,3,0.90,21.0,'accepted','2026-11-22 16:30','2026-11-22 17:00'),
(5,5,1,0.87,24.0,'proposed','2026-11-30 17:30',NULL),
(6,5,2,0.79,41.0,'proposed','2026-11-30 17:30',NULL),
(7,6,4,0.93,19.0,'proposed','2026-11-30 17:30',NULL),
(8,1,3,0.40,25.0,'rejected','2026-11-19 18:30','2026-11-19 18:50'),
(9,10,3,0.89,22.0,'accepted','2026-11-24 18:30','2026-11-24 19:00');

INSERT INTO pickups VALUES
(1,1,1,'2026-11-20 10:00','2026-11-20 10:05','2026-11-20 11:00',58.5,'delivered'),
(2,2,3,'2026-11-21 09:00','2026-11-21 09:10','2026-11-21 09:55',121.0,'delivered'),
(3,3,1,'2026-11-22 11:00','2026-11-22 11:10','2026-11-22 12:20',90.0,'delivered'),
(4,4,4,'2026-11-23 16:00','2026-11-23 16:05','2026-11-23 17:00',24.0,'delivered'),
(5,9,2,'2026-11-26 10:00','2026-11-26 10:05','2026-11-26 10:55',17.5,'delivered');

INSERT INTO reviews VALUES
(1,1,1,5,5,'Уақытында қабылдады','2026-11-20 12:00'),(2,1,5,1,5,'Қалдық таза әрі сұрыпталған','2026-11-20 12:30'),
(3,2,2,6,4,'Нанның бір бөлігі ылғалданған','2026-11-21 11:00'),(4,3,3,6,5,'Жылдам және ыңғайлы','2026-11-22 13:00'),
(5,4,4,7,5,'Кофе компостқа өте жақсы','2026-11-23 17:30');

INSERT INTO notifications VALUES
(1,5,'match','Жаңа ұсыныс: көкөніс қалдығы, 80 кг',0,'2026-11-30 17:30'),
(2,6,'match','Жаңа ұсыныс: көкөніс қалдығы, 80 кг',0,'2026-11-30 17:30'),
(3,8,'match','Жаңа ұсыныс: нан қалдығы, 200 кг',0,'2026-11-30 17:30'),
(4,4,'moderation','Партияңыз қабылданбады: ветеринарлық куәлік жоқ',1,'2026-11-30 12:30'),
(5,1,'delivered','Қалдығыңыз фермерге жеткізілді (58,5 кг)',1,'2026-11-20 11:00'),
(6,3,'delivered','Қалдығыңыз фермерге жеткізілді (90 кг)',1,'2026-11-22 12:20');

INSERT INTO audit_log(user_id,action,entity,entity_id,details,created_at) VALUES
(1,'create','waste_batch',5,'партия жарияланды','2026-11-30 16:55'),
(11,'approve','waste_batch',5,'модератор мақұлдады','2026-11-30 17:00'),
(11,'reject','waste_batch',9,'ветеринарлық куәлік жоқ','2026-11-30 12:30'),
(5,'respond','match',1,'ферма қабылдады','2026-11-19 19:00'),
(9,'pickup','pickup',1,'тиеу расталды','2026-11-20 10:05');
