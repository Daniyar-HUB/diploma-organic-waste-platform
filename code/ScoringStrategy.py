"""Strategy жобалау үлгісі (6-жұмыс): қалдық партиясына ферманы бағалау ережелері.

Мәселе: ұпай есептеу ережесі (жаңалық, қашықтық, рейтинг...) жиі өзгереді. Егер бәрі MatchingEngine ішінде
if/else болса, әр жаңа ереже қосқанда класты өзгертуге тура келеді.
Шешім: әр ереже Scorer интерфейсін іске асыратын бөлек класс. MatchingEngine тек интерфейске тәуелді.
SOLID: Open/Closed (жаңа ереже қосу = жаңа класс), Dependency Inversion (Engine -> Scorer абстракциясы).
Іске қосу:  python code/ScoringStrategy.py
"""
from abc import ABC, abstractmethod
from dataclasses import dataclass


@dataclass
class Offer:                      # бір (партия, ферма) жұбы туралы деректер
    farm: str
    distance_km: float
    radius_km: float
    hours_left: float             # келгенде бұзылуға дейінгі уақыт
    shelf_hours: float            # санаттың толық сақтау мерзімі
    rating: float                 # 1..5


class Scorer(ABC):                # Strategy интерфейсі
    weight: float

    @abstractmethod
    def score(self, o: Offer) -> float: ...        # 0..1


class FreshnessScorer(Scorer):
    weight = 0.35
    def score(self, o): return max(0.0, o.hours_left / o.shelf_hours)


class ProximityScorer(Scorer):
    weight = 0.30
    def score(self, o): return max(0.0, 1 - o.distance_km / o.radius_km)


class ReputationScorer(Scorer):
    weight = 0.20
    def score(self, o): return o.rating / 5


class MatchingEngine:             # Context: стратегияларды тізім ретінде қолданады
    def __init__(self, scorers: list[Scorer]):
        self.scorers = scorers

    def rank(self, offers: list[Offer]):
        total = lambda o: sum(s.weight * s.score(o) for s in self.scorers)
        return sorted(((total(o), o.farm) for o in offers), reverse=True)


if __name__ == "__main__":
    offers = [Offer("Талғар Фермер Хаус", 24, 45, 22.9, 24, 4.8), Offer("Қарасай Эко-ферма", 21, 40, 22.8, 24, 4.9),
              Offer("Есік Агро", 41, 60, 21.0, 24, 4.5)]
    engine = MatchingEngine([FreshnessScorer(), ProximityScorer(), ReputationScorer()])
    for sc, farm in engine.rank(offers):
        print(f"{sc:.2f}  {farm}")
    engine.scorers.append(type("PriceScorer", (Scorer,), {"weight": 0.1, "score": lambda self, o: 0.5})())  # жаңа ереже: Engine өзгермейді
    print("PriceScorer қосылғаннан кейін:", [f"{s:.2f}" for s, _ in engine.rank(offers)])
