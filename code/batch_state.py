"""State жобалау үлгісі: қалдық партиясының мәртебелері (ADR-05).
Әр күйде рұқсат етілген әрекеттер әртүрлі, сондықтан if/else орнына күй кластары қолданылады.
Іске қосу:  python code/batch_state.py
"""
from abc import ABC, abstractmethod


class StateError(Exception):
    pass


class BatchState(ABC):
    name = "abstract"

    def match(self, batch):    raise StateError(f"'{self.name}' күйінде сәйкестендіруге болмайды")
    def pick_up(self, batch):  raise StateError(f"'{self.name}' күйінде тиеуге болмайды")
    def deliver(self, batch):  raise StateError(f"'{self.name}' күйінде жеткізуге болмайды")
    def expire(self, batch):   raise StateError(f"'{self.name}' күйінде мерзімі өтті деп белгілеуге болмайды")


class Pending(BatchState):
    name = "pending_moderation"
    def approve(self, batch): batch.state = Open()
    def reject(self, batch):  batch.state = Rejected()


class Open(BatchState):
    name = "open"
    def match(self, batch):  batch.state = Matched()
    def expire(self, batch): batch.state = Expired()


class Matched(BatchState):
    name = "matched"
    def pick_up(self, batch): batch.state = PickedUp()
    def expire(self, batch):  batch.state = Expired()


class PickedUp(BatchState):
    name = "picked_up"
    def deliver(self, batch): batch.state = Delivered()


class Delivered(BatchState):  name = "delivered"
class Expired(BatchState):    name = "expired"
class Rejected(BatchState):   name = "rejected"


class WasteBatch:
    def __init__(self):
        self.state: BatchState = Pending()

    def __getattr__(self, action):          # batch.match() -> state.match(batch)
        fn = getattr(self.state, action, None)
        if fn is None:
            raise StateError(f"'{self.state.name}' күйінде '{action}' әрекеті жоқ")
        return lambda: fn(self)


if __name__ == "__main__":
    b = WasteBatch()
    for step in ["approve", "match", "pick_up", "deliver"]:
        getattr(b, step)(); print(f"{step:8s} -> {b.state.name}")
    try:
        b.match()                           # жеткізілген партияны қайта сәйкестендіру: қате
    except StateError as e:
        print("Күтілген қате:", e)
