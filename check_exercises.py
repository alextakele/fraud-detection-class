import hashlib
from pathlib import Path

import numpy as np
import pandas as pd

import monitoring
import scoring


def exercise_1():
    rng = np.random.default_rng(7)
    x, y = pd.Series(rng.lognormal(8, 1, 5000)), pd.Series(rng.lognormal(8, 1, 5000))
    a = pd.Series(rng.choice(list("ABCD"), 5000, p=[.4, .3, .2, .1]))
    b = pd.Series(rng.choice(list("ABCD"), 5000, p=[.1, .2, .3, .4]))
    same, small, big = monitoring.psi(x, y), monitoring.psi(x, y * 1.1), monitoring.psi(x, y * 2.0)
    cat_same, cat_shift = monitoring.psi(a, a, categorical=True), monitoring.psi(a, b, categorical=True)
    assert same < 0.02, f"same distribution should give about 0, got {same:.4f}"
    assert 0.01 < small < 0.025, f"amounts x1.1 should give about 0.015, got {small:.4f}"
    assert 0.45 < big < 0.52, f"amounts x2 should give about 0.48, got {big:.4f}"
    assert cat_same < 0.001, f"same categories should give 0, got {cat_same:.4f}"
    assert 0.85 < cat_shift < 0.93, f"shifted categories should give about 0.89, got {cat_shift:.4f}"


def exercise_2():
    cases = {None: "INFO", 0.0: "PASS", 0.05: "PASS", 0.0999: "PASS", 0.10: "WARN", 0.2: "WARN", 0.25: "FAIL", 0.9: "FAIL"}
    for value, expected in cases.items():
        got = monitoring.drift_status(value)
        assert got == expected, f"drift_status({value}) should be {expected}, got {got}"


def exercise_3():
    blob = b"a model file"
    scoring.verify_hash(blob, hashlib.sha256(blob).hexdigest())
    try:
        scoring.verify_hash(blob + b"!", hashlib.sha256(blob).hexdigest())
    except ValueError:
        return
    raise AssertionError("a changed model file must raise ValueError")


def exercise_4():
    lines = {line.strip().rstrip("/") for line in Path(".gitignore").read_text().splitlines()
             if line.strip() and not line.startswith("#")}
    for must in (".env", "bank_transaction.csv", "fraud.sql", ".venv"):
        assert must in lines, f"{must} is not in .gitignore yet"


if __name__ == "__main__":
    results = []
    for number, test in enumerate([exercise_1, exercise_2, exercise_3, exercise_4], 1):
        try:
            test()
            results.append(f"Exercise {number}: PASS")
        except NotImplementedError:
            results.append(f"Exercise {number}: TODO   (not started)")
        except Exception as exc:
            results.append(f"Exercise {number}: FAIL   {exc}")
    print("\n".join(results))
