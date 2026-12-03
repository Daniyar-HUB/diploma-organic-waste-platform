"""AgroLoop: қалдық партиясын фермерге автоматты сәйкестендіру ("қиын жер").

Қиын жер: органикалық қалдық тез бұзылады, сондықтан партияны тек мынадай фермерге беруге болады:
  1) санатты қабылдайды;  2) радиус ішінде;  3) тәуліктік сыйымдылығы жетеді;
  4) қабылдау уақыты (HH:MM) келу уақытына сәйкес;  5) қалдық бұзылғанға дейін жетіп үлгереді;
  6) қолайлы көлік бос (сыйымдылығы, салқындатқышы).
Шешім: Composite (қатаң шектеулер) + Strategy (ұпай есептеу) + EDF (бұзылуы жақын партия бірінші).
Іске қосу:  python code/matcher.py   (Python 3.10+, қосымша кітапхана керек емес)
"""
import math, os, sqlite3
from abc import ABC, abstractmethod
from dataclasses import dataclass
from datetime import datetime, timedelta

FMT = "%Y-%m-%d %H:%M"
NOW = datetime(2026, 12, 1, 8, 0)      # демо үшін "қазіргі уақыт"
SPEED_KMH, LOADING_MIN, SAFETY_MIN = 40.0, 30, 60


def km(lat1, lon1, lat2, lon2):        # Haversine формуласы
    p = math.pi / 180
    a = (math.sin((lat2 - lat1) * p / 2) ** 2
         + math.cos(lat1 * p) * math.cos(lat2 * p) * math.sin((lon2 - lon1) * p / 2) ** 2)
    return 12742 * math.asin(math.sqrt(a))


def parse(s):
    return datetime.strptime(s[:16], FMT)


@dataclass
class Batch:
    id: int; name: str; lat: float; lon: float; cat: int; cat_name: str
    weight: float; ready: datetime; expires: datetime; cold: bool


@dataclass
class Farm:
    id: int; name: str; lat: float; lon: float; radius: float
    open_t: str; close_t: str; rating: float; accepts: dict      # {category_id: қалған кг}


@dataclass
class Vehicle:
    id: int; plate: str; capacity: float; cooler: bool; free_at: datetime


@dataclass
class Ctx:                              # бір (партия, ферма) жұбын бағалау контексі
    b: Batch; f: Farm; dist: float; pickup: datetime; arrival: datetime


# ---------- Composite: қатаң шектеулер ----------
class Constraint(ABC):
    @abstractmethod
    def violation(self, c: Ctx):        # None = орындалды, әйтпесе қате мәтіні
        ...


class CategoryAccepted(Constraint):
    def violation(self, c):
        return None if c.b.cat in c.f.accepts else "санатты қабылдамайды"


class WithinRadius(Constraint):
    def violation(self, c):
        return None if c.dist <= c.f.radius else f"қашықтық {c.dist:.0f} км > радиус {c.f.radius:.0f} км"


class CapacityLeft(Constraint):
    def violation(self, c):
        if c.b.cat not in c.f.accepts:
            return None                                   # санат сәйкес емес: оны CategoryAccepted хабарлайды
        left = c.f.accepts[c.b.cat]
        return None if left >= c.b.weight else f"сыйымдылық жетпейді (қалды {left:.0f} кг < {c.b.weight:.0f} кг)"


class ReceiveWindow(Constraint):
    def violation(self, c):
        t = c.arrival.strftime("%H:%M")
        return None if c.f.open_t <= t <= c.f.close_t else f"келу уақыты {t} қабылдау терезесінен тыс ({c.f.open_t}-{c.f.close_t})"


class ShelfLife(Constraint):
    def violation(self, c):
        limit = c.b.expires - timedelta(minutes=SAFETY_MIN)
        return None if c.arrival <= limit else f"келгенде қалдық бұзылады ({c.arrival:%d.%m %H:%M} > {limit:%d.%m %H:%M})"


CONSTRAINTS = [CategoryAccepted(), WithinRadius(), CapacityLeft(), ReceiveWindow(), ShelfLife()]


# ---------- Strategy: ұпай есептеу ----------
class Scorer(ABC):
    weight = 1.0
    @abstractmethod
    def score(self, c: Ctx) -> float: ...


class Freshness(Scorer):
    weight = 0.35
    def score(self, c):
        total = (c.b.expires - c.b.ready).total_seconds()
        return max(0.0, (c.b.expires - c.arrival).total_seconds() / total)


class Proximity(Scorer):
    weight = 0.30
    def score(self, c): return max(0.0, 1 - c.dist / c.f.radius)


class Reputation(Scorer):
    weight = 0.20
    def score(self, c): return c.f.rating / 5


class FitCapacity(Scorer):
    weight = 0.15
    def score(self, c): return min(1.0, c.b.weight / max(c.f.accepts.get(c.b.cat, 1), 1) * 2)


SCORERS = [Freshness(), Proximity(), Reputation(), FitCapacity()]


# ---------- Деректерді жүктеу ----------
def load(db):
    q = sqlite3.connect(db)
    batches = [Batch(i, n, la, lo, ci, cn, w, parse(r), parse(x), bool(cold))
               for i, n, la, lo, ci, cn, w, r, x, cold in q.execute(
        """SELECT b.id, e.name, e.lat, e.lon, c.id, c.name, b.weight_kg, b.ready_from, b.expires_at, c.needs_cold_chain
           FROM waste_batches b JOIN enterprises e ON e.id=b.enterprise_id JOIN waste_categories c ON c.id=b.category_id
           WHERE b.status='open'""")]
    farms = {}
    for fid, n, la, lo, rad, a, z, rt in q.execute("SELECT id,name,lat,lon,max_radius_km,receive_from,receive_to,rating FROM farms"):
        farms[fid] = Farm(fid, n, la, lo, rad, a, z, rt, {})
    for fid, cid, cap in q.execute("SELECT farm_id, category_id, daily_capacity_kg FROM farm_accepted"):
        farms[fid].accepts[cid] = cap
    vehicles = [Vehicle(i, p, cp, bool(cl), NOW) for i, p, cp, cl in q.execute("SELECT id,plate,capacity_kg,has_cooler FROM vehicles")]
    return batches, farms, vehicles


# ---------- Негізгі алгоритм ----------
def context(b, f):
    d = km(b.lat, b.lon, f.lat, f.lon)
    pickup = max(b.ready, NOW)
    arrival = pickup + timedelta(minutes=LOADING_MIN + d / SPEED_KMH * 60)
    return Ctx(b, f, d, pickup, arrival)


def pick_vehicle(b, c, vehicles):
    ok = [v for v in vehicles if v.capacity >= b.weight and (v.cooler or not b.cold) and v.free_at <= c.pickup]
    return min(ok, key=lambda v: v.capacity) if ok else None      # ең кіші жарайтын көлік


def match(batches, farms, vehicles, verbose=True):
    plan = []
    for b in sorted(batches, key=lambda x: x.expires):            # EDF: бұзылуы жақын партия бірінші
        feasible, reasons, near = [], {}, []
        for f in farms.values():
            c = context(b, f)
            errs = [e for e in (k.violation(c) for k in CONSTRAINTS) if e]
            if not errs:
                feasible.append((sum(s.weight * s.score(c) for s in SCORERS), c))
            else:
                reasons[f.name] = errs
                if all(isinstance(k, CapacityLeft) or k.violation(c) is None for k in CONSTRAINTS):
                    near.append(c)                                # тек сыйымдылық кедергі болған фермалар
        feasible.sort(key=lambda t: -t[0])
        print(f"\nПартия #{b.id}: {b.name}, {b.cat_name}, {b.weight:.0f} кг, жарамды: {b.expires:%d.%m %H:%M}")
        done = False
        for score, c in feasible:                                  # үздік фермадан бастап көлік іздейміз
            v = pick_vehicle(b, c, vehicles)
            if v:
                v.free_at = c.arrival + timedelta(minutes=LOADING_MIN + c.dist / SPEED_KMH * 60)
                c.f.accepts[b.cat] -= b.weight
                top = ", ".join(f"{t[1].f.name} ({t[0]:.2f})" for t in feasible[:3])
                print(f"  ұсыныс тізімі: {top}")
                print(f"  ТАҢДАЛДЫ: {c.f.name}, {c.dist:.1f} км, көлік {v.plate}, шығу {c.pickup:%H:%M}, келу {c.arrival:%H:%M}")
                plan.append((b.id, c.f.id, v.id)); done = True; break
        if done:
            continue
        print("  ШЕШІМ ЖОҚ. Себептері:")
        for n, errs in reasons.items():
            print(f"   - {n}: {'; '.join(errs)}")
        if near and sum(c.f.accepts[b.cat] for c in near) >= b.weight:
            parts = ", ".join(f"{c.f.name} ({c.f.accepts[b.cat]:.0f} кг)" for c in near)
            print(f"  ҰСЫНЫС: партияны бөліп беру -> {parts}")
        else:
            print("  ҰСЫНЫС: бұзылу уақытын созу үшін салқындату/биогаз станциясына бағыттау немесе бастамашыға хабарлау")
    return plan


if __name__ == "__main__":
    db = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "db", "agroloop.db")
    batches, farms, vehicles = load(db)
    print("=== 1-сценарий: нақты ашық партиялар (2026-12-01 08:00) ===")
    plan = match(batches, farms, vehicles)
    print(f"\nЖоспарланды: {len(plan)}/{len(batches)} партия")
    print("\n=== 2-сценарий (қақтығыс): 200 кг сүт өнімі, ешбір ферма толық қабылдай алмайды ===")
    b2, farms2, vehicles2 = load(db)
    hot = Batch(99, "ҚазҰУ студенттік асханасы", 43.2240, 76.9300, 3, "Сүт өнімдері", 200, datetime(2026, 12, 1, 9, 0),
                datetime(2026, 12, 1, 21, 0), True)
    match([hot], farms2, vehicles2)
    print("\n=== 3-сценарий (қақтығыс): бұзылуға 1 сағат қалған партия ===")
    b3, farms3, vehicles3 = load(db)
    late = Batch(98, "Дастархан мейрамханасы", 43.2380, 76.9450, 1, "Көкөніс-жеміс қалдығы", 50, datetime(2026, 12, 1, 8, 0),
                 datetime(2026, 12, 1, 9, 30), False)
    match([late], farms3, vehicles3)
