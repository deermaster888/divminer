"""
Banana Miner Monte Carlo Simulation Engine
=============================================
Mirrors CircularPoolSimulator.sol mechanics in pure Python.
Runs 8 experiments, captures daily snapshots, writes results JSON.
"""

import json, random, time, math
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

# --- Constants (mirror Solidity) ---
BPS = 10_000
DEPOSIT_FEE = 0.01
CLAIM_FEE = 0.02
BASE_RATE = 0.08
YEAR = 31_536_000.0
PENALTY_STEP = 0.02
MAX_PENALTY = 0.50
PENALTY_DECAY = 0.01
MAX_UTIL = 0.80
WHALE_THRESHOLD = 0.05
ANTI_WHALE_DISCOUNT = 0.30
SIM_DAYS = 210  # 7 months

@dataclass
class User:
    deposited: float = 0
    bananas: float = 0
    last_cmp: float = 0
    last_eat: float = 0
    claimed: float = 0
    eats: int = 0
    penalty: float = 1.0

class Pool:
    def __init__(self, seed_deposits=5):
        self.balance = 0.0
        self.total_bananas = 0.0
        self.total_dep = 0.0
        self.total_paid = 0.0
        self.total_cmp = 0.0
        self.dep_fees = 0.0
        self.claim_fees = 0.0
        self.users: dict[str, User] = {}
        self.now = 0.0
        # Seed
        for i in range(seed_deposits):
            self._deposit(f"founder_{i}", 2000.0)
        self.start = self.now

    def _user(self, uid: str) -> User:
        if uid not in self.users:
            u = User(last_cmp=self.now)
            self.users[uid] = u
        return self.users[uid]

    def solvency(self) -> float:
        a = self.balance + self.total_paid
        b = self.total_bananas
        return 1.0 if b == 0 or a >= b else a / b

    def _pending(self, uid: str) -> float:
        u = self._user(uid)
        if u.bananas == 0:
            return 0.0
        dt = (self.now - u.last_cmp) / YEAR
        if dt <= 0:
            return 0.0
        nom = u.bananas * BASE_RATE * dt
        solv = self.solvency()
        mult = 1.0 / max(1.0, u.penalty)
        # time since last claim bonus
        days = max(0, (self.now - u.last_eat) / 86400.0) if u.last_eat > 0 else 7
        bonus = 1.0 + min(days, 7) * 0.02857
        whale = 1.0
        if self.total_bananas > 0:
            share = u.bananas / self.total_bananas
            if share > WHALE_THRESHOLD:
                whale = 1.0 - ANTI_WHALE_DISCOUNT
        reward = nom * solv * mult * bonus * whale
        return min(reward, self.balance * MAX_UTIL)

    def _deposit(self, uid: str, amt: float):
        u = self._user(uid)
        fee = amt * DEPOSIT_FEE
        net = amt - fee
        self.balance += net
        self.dep_fees += fee
        self.total_dep += amt
        u.deposited += amt
        u.bananas += net
        self.total_bananas += net

    def _compound(self, uid: str):
        u = self._user(uid)
        r = self._pending(uid)
        if r <= 0:
            return
        u.bananas += r
        u.last_cmp = self.now
        self.total_bananas += r
        self.total_cmp += r
        u.penalty = max(1.0, u.penalty - PENALTY_DECAY)

    def _eat(self, uid: str) -> float:
        u = self._user(uid)
        r = self._pending(uid)
        if r <= 0:
            return 0.0
        fee = r * CLAIM_FEE
        pay = r - fee
        if self.balance < pay:
            pay = self.balance  # drain remaining
        self.balance -= pay
        self.claim_fees += fee
        self.total_paid += pay
        u.claimed += pay
        u.eats += 1
        u.last_eat = u.last_cmp = self.now
        u.penalty = min(1.0 + MAX_PENALTY, u.penalty + PENALTY_STEP)
        return pay

    def snap(self) -> dict:
        return dict(
            day=self.now / 86400.0,
            balance=round(self.balance, 2),
            total_bananas=round(self.total_bananas, 2),
            total_dep=round(self.total_dep, 2),
            total_paid=round(self.total_paid, 2),
            total_cmp=round(self.total_cmp, 2),
            dep_fees=round(self.dep_fees, 2),
            claim_fees=round(self.claim_fees, 2),
            solvency=round(self.solvency(), 4),
            users=len(self.users),
        )


# ======================================================================
# Experiment definitions
# Each is a function that advances the pool by `days` days.
# Called once per simulated day.
# ======================================================================

def exp1_growth(p: Pool, day: int):
    """Deposits grow 20% weekly."""
    w = 1000.0 * (1.20 ** (day // 7))
    return _standard_day(p, day, w / 7, n_dep=8, n_cmp=10, n_eat=3)

def exp2_flat(p: Pool, day: int):
    """Deposits remain flat."""
    return _standard_day(p, day, 1000.0 / 7, n_dep=8, n_cmp=10, n_eat=3)

def exp3_decline(p: Pool, day: int):
    """Deposits decline 10% weekly."""
    w = max(10, 5000.0 * (0.90 ** (day // 7)))
    return _standard_day(p, day, w / 7, n_dep=8, n_cmp=10, n_eat=3)

def exp4_bankrun(p: Pool, day: int):
    """Normal deposits; on day 90, 30% claim simultaneously."""
    if day == 90:
        uids = list(p.users.keys())
        n = max(1, len(uids) * 30 // 100)
        for uid in uids[:n]:
            p._eat(uid)
    return _standard_day(p, day, 1000.0 / 7, n_dep=8, n_cmp=10, n_eat=3)

def exp5_nodepo(p: Pool, day: int):
    """Deposits stop after day 60."""
    if day < 60:
        return _standard_day(p, day, 1000.0 / 7, n_dep=8, n_cmp=10, n_eat=4)
    return _standard_day(p, day, 0, n_dep=0, n_cmp=10, n_eat=6)

def exp6_price(p: Pool, day: int):
    """Stock price drops 40% on day 90."""
    mult = 0.60 if day >= 90 else 1.0
    return _standard_day(p, day, 1000.0 / 7, n_dep=8, n_cmp=10, n_eat=3, mult=mult)

def exp7_split(p: Pool, day: int):
    """Compounders vs claimers."""
    compounders = [f"cmp_{i}" for i in range(10)]
    claimers = [f"eat_{i}" for i in range(90)]
    all_u = compounders + claimers

    for uid in all_u:
        p._deposit(uid, 1000.0 / 7 / 100)

    for uid in compounders:
        if random.random() < 0.5:
            p._compound(uid)
    for uid in claimers:
        if random.random() < 0.15:
            p._eat(uid)

def exp8_referral(p: Pool, day: int):
    """Referral boom stops on day 90."""
    if day < 90:
        return _standard_day(p, day, 3000.0 / 7, n_dep=18, n_cmp=15, n_eat=5)
    return _standard_day(p, day, 0, n_dep=0, n_cmp=15, n_eat=8)


def _standard_day(p: Pool, day: int, per_user: float, *, n_dep: int, n_cmp: int, n_eat: int, mult=1.0):
    if per_user > 0 and n_dep > 0:
        for _ in range(n_dep):
            uid = f"u_{random.randint(1, 200)}"
            p._deposit(uid, per_user * mult)

    uids = list(p.users.keys())
    for uid in uids[: min(n_cmp, len(uids))]:
        if random.random() < 0.15:
            p._compound(uid)
    for uid in uids[: min(n_eat, len(uids))]:
        if random.random() < 0.05:
            p._eat(uid)


EXPERIMENTS = [
    ("1_growth", "Deposits grow 20% weekly", exp1_growth),
    ("2_flat", "Deposits remain flat", exp2_flat),
    ("3_decline", "Deposits decline 10% weekly", exp3_decline),
    ("4_bankrun", "30% claim simultaneously (day 90)", exp4_bankrun),
    ("5_no_deposits", "No new deposits after day 60", exp5_nodepo),
    ("6_price_drop", "Stock price drops 40% (day 90)", exp6_price),
    ("7_cmp_vs_eat", "Compounders vs claimers", exp7_split),
    ("8_referral_stop", "Referral boom stops day 90", exp8_referral),
]


def run_all():
    random.seed(42)
    results: dict = {}
    results_dir = Path(__file__).resolve().parent.parent / "results"
    results_dir.mkdir(exist_ok=True)

    for eid, desc, fn in EXPERIMENTS:
        print(f"\n{'='*60}")
        print(f"  {eid}: {desc}")
        pool = Pool(seed_deposits=5)
        snaps = [pool.snap()]

        for day in range(1, SIM_DAYS + 1):
            pool.now = day * 86400.0
            fn(pool, day)
            if day % 1 == 0:
                snaps.append(pool.snap())

        # Find insolvency: first day (after day 5 to skip initialization) where
        # balance falls significantly below liabilities (>1% gap)
        insolvent = None
        for s in snaps:
            if s["day"] < 5:
                continue
            if s["total_bananas"] > 0 and s["balance"] / s["total_bananas"] < 0.95:
                insolvent = s["day"]
                break

        # If solvent, extrapolate
        if insolvent is None:
            ratios = [s["solvency"] for s in snaps if s["solvency"] < 10]
            if len(ratios) >= 10:
                xs = list(range(len(ratios)))
                n = len(xs)
                sx, sy = sum(xs), sum(ratios)
                sxy = sum(x * y for x, y in zip(xs, ratios))
                sxx = sum(x * x for x in xs)
                denom = n * sxx - sx * sx
                if denom != 0:
                    slope = (n * sxy - sx * sy) / denom
                    if slope < 0 and ratios[-1] < 1.0:
                        insolvent = snaps[-1]["day"] + (1.0 - ratios[-1]) / abs(slope)

        r = {
            "id": eid,
            "description": desc,
            "snapshots": snaps,
            "final_solvency": snaps[-1]["solvency"],
            "final_balance": snaps[-1]["balance"],
            "final_liabilities": snaps[-1]["total_bananas"],
            "total_paid": snaps[-1]["total_paid"],
            "insolvent_day": round(insolvent, 1) if insolvent else None,
        }
        results[eid] = r
        print(f"  Balance: {r['final_balance']:,.0f}  Liabilities: {r['final_liabilities']:,.0f}  "
              f"Solvency: {r['final_solvency']:.4f}  Insolvent: {r['insolvent_day']}")

    out = results_dir / "experiments.json"
    with open(out, "w") as f:
        json.dump(results, f, indent=2, default=str)
    print(f"\n✅ {out} ({out.stat().st_size:,} bytes)")
    return results


if __name__ == "__main__":
    run_all()