"""Checks the normalization claims of docs/03_normalization.md (B2 and B3).

    python3 docs/verify_fds.py              every check must PASS            -> exit code 0
    python3 docs/verify_fds.py --broken     same checks on a corrupted input -> must FAIL, exit code 1
    python3 docs/verify_fds.py --self-test  runs both; passes only if the broken input is caught

The corrupted input drops `category_code` from F7 (order_no, seat_code -> category_code,
paid_price). That one missing attribute means {order_no, seat_code} is no longer a key,
so the closure check, the candidate-key check and the BCNF check all have to fail.
"""
import sys
from itertools import combinations


def closure(attrs, fds):
    r = set(attrs)
    changed = True
    while changed:
        changed = False
        for lhs, rhs in fds:
            if lhs <= r and not rhs <= r:
                r |= rhs
                changed = True
    return r


def candidate_keys(R, fds):
    found = []
    for size in range(1, len(R) + 1):
        for c in combinations(sorted(R), size):
            if closure(c, fds) == R and not any(set(k) < set(c) for k in found):
                found.append(c)
    return found


def is_bcnf(R, fds):
    return all(closure(l, fds) == R or r <= l for l, r in fds)


def is_3nf(R, fds):
    prime = {a for k in candidate_keys(R, fds) for a in k}
    return all(closure(l, fds) == R or a in prime for l, r in fds for a in r - l)


def fd(left, right):
    return set(left.split()), set(right.split())


failures = 0


def check(label, got, expected):
    global failures
    ok = got == expected
    failures += not ok
    print(("PASS  " if ok else "FAIL  ") + label + ("" if ok else f"   (got {got}, expected {expected})"))


def run(broken):
    global failures
    failures = 0

    # ---- B2: the legacy export after the 1NF step -------------------------------------
    F7 = fd("order_no seat_code", "paid_price" if broken else "category_code paid_price")
    F = [fd("order_no", "order_date customer_email performance_code"),             # F1
         fd("customer_email", "customer_name customer_city"),                      # F2
         fd("performance_code", "performance_start event_code hall_code"),         # F3
         fd("event_code", "event_title organizer_name"),                           # F4
         fd("hall_code", "venue_city"),                                            # F5
         fd("category_code", "list_price"),                                        # F6
         F7]                                                                       # F7
    R = set("""order_no order_date customer_email customer_name customer_city
               performance_code performance_start event_code event_title organizer_name
               hall_code venue_city seat_code category_code list_price paid_price""".split())

    print("B2: legacy_sales after 1NF" + ("   [corrupted input]" if broken else ""))
    check("closure {order_no} has 12 of 16 attributes", len(closure({"order_no"}, F)), 12)
    check("closure {seat_code} has 1 of 16 attributes", len(closure({"seat_code"}, F)), 1)
    check("closure {order_no, seat_code} is all 16 attributes",
          len(closure({"order_no", "seat_code"}, F)), 16)
    check("the only candidate key is (order_no, seat_code)",
          candidate_keys(R, F), [("order_no", "seat_code")])

    final = {  # the seven relations of the decomposition, each with the FD that lives in it
        "ORDERS":      ("order_no order_date customer_email performance_code", F[0]),
        "CUSTOMER":    ("customer_email customer_name customer_city", F[1]),
        "PERFORMANCE": ("performance_code performance_start event_code hall_code", F[2]),
        "EVENT":       ("event_code event_title organizer_name", F[3]),
        "HALL":        ("hall_code venue_city", F[4]),
        "ORDER_LINE":  ("order_no seat_code category_code paid_price", F7),
        "CATEGORY":    ("category_code list_price", F[5]),
    }
    for name, (attrs, f) in final.items():
        check(f"{name} is in BCNF", is_bcnf(set(attrs.split()), [f]), True)
    check("every FD stays inside one relation (dependency preserving)",
          all(any((l | r) <= set(a.split()) for a, _ in final.values()) for l, r in F), True)

    # ---- B3: usher_assignment ---------------------------------------------------------
    G = [fd("performance_code section_code", "usher_id"), fd("usher_id", "section_code")]
    U = {"performance_code", "section_code", "usher_id"}
    print("B3: usher_assignment")
    check("two candidate keys", candidate_keys(U, G),
          [("performance_code", "section_code"), ("performance_code", "usher_id")])
    check("is in 3NF", is_3nf(U, G), True)
    check("is NOT in BCNF", is_bcnf(U, G), False)
    check("USHER_SECTION(usher_id, section_code) is in BCNF",
          is_bcnf({"usher_id", "section_code"}, [G[1]]), True)

    return failures


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "--self-test":
        good, bad = run(False), run(True)
        print(f"\nself-test: correct input -> {good} failures (want 0); "
              f"broken input -> {bad} failures (want more than 0)")
        sys.exit(0 if good == 0 and bad > 0 else 1)
    n = run(mode == "--broken")
    print(f"\n{'ALL CHECKS PASSED' if n == 0 else str(n) + ' CHECK(S) FAILED'}")
    sys.exit(1 if n else 0)
