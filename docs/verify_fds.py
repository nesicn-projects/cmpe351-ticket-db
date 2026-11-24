from itertools import combinations

def closure(attrs, fds):
    r = set(attrs)
    changed = True
    while changed:
        changed = False
        for lhs, rhs in fds:
            if lhs <= r and not rhs <= r:
                r |= rhs; changed = True
    return r

def keys(R, fds):
    out = []
    for k in range(1, len(R)+1):
        for c in combinations(sorted(R), k):
            s = set(c)
            if closure(s, fds) == R and not any(set(x) < s for x in out):
                out.append(c)
    return out

def fd(l, r): return (set(l.split()), set(r.split()))

def report(name, R, fds):
    R = set(R.split())
    cks = keys(R, fds)
    prime = set().union(*[set(k) for k in cks])
    print(f"\n=== {name} ===")
    print("candidate keys:", [" ".join(k) for k in cks])
    bad3 = [(l,r) for l,r in fds for a in (r-l)
            if closure(l,fds)!=R and a not in prime]
    badB = [(l,r) for l,r in fds if closure(l,fds)!=R and not (r<=l)]
    print("3NF:", "YES" if not bad3 else f"NO {[(sorted(l),sorted(r)) for l,r in bad3]}")
    print("BCNF:","YES" if not badB else f"NO  violating: {[(sorted(l),sorted(r)) for l,r in badB]}")
    return cks

# ---------------- B2, after the 1NF fix ----------------
F = [fd("order_no","order_date customer_email performance_code"),
     fd("customer_email","customer_name customer_city"),
     fd("performance_code","performance_start event_code hall_code"),
     fd("event_code","event_title organizer_name"),
     fd("hall_code","venue_city"),
     fd("category_code","list_price"),
     fd("order_no seat_code","category_code paid_price")]
R = ("order_no order_date customer_email customer_name customer_city "
     "performance_code performance_start event_code event_title organizer_name "
     "hall_code venue_city seat_code category_code list_price paid_price")
report("B2  R (1NF)", R, F)
print("  {order_no}+ size      :", len(closure({"order_no"},F)), "of", len(R.split()))
print("  {seat_code}+ size     :", len(closure({"seat_code"},F)), "of", len(R.split()))

# the final seven relations
final = {
 "ORDERS":      ("order_no order_date customer_email performance_code",[F[0]]),
 "CUSTOMER":    ("customer_email customer_name customer_city",[F[1]]),
 "PERFORMANCE": ("performance_code performance_start event_code hall_code",[F[2]]),
 "EVENT":       ("event_code event_title organizer_name",[F[3]]),
 "HALL":        ("hall_code venue_city",[F[4]]),
 "ORDER_LINE":  ("order_no seat_code category_code paid_price",[F[6]]),
 "CATEGORY":    ("category_code list_price",[F[5]]),
}
for n,(r,f) in final.items(): report("B2 -> "+n, r, f)

# every original FD must still live inside one relation  => dependency preserving
print("\n=== B2 dependency preservation ===")
for l,r in F:
    host = [n for n,(rel,_) in final.items() if (l|r) <= set(rel.split())]
    print(f"  {sorted(l)} -> {sorted(r)}  in  {host or 'LOST!'}")

# ---------------- B3 ----------------
G = [fd("performance_code section_code","usher_id"), fd("usher_id","section_code")]
report("B3  USHER_ASSIGNMENT", "performance_code section_code usher_id", G)
report("B3 -> USHER_SECTION", "usher_id section_code", [G[1]])
report("B3 -> PERF_USHER",    "performance_code usher_id", [])

# ---------------- B4 ----------------
report("B4 booking_line", "booking_id line_no seat_id unit_price service_fee",
       [fd("booking_id line_no","seat_id unit_price service_fee"),
        fd("booking_id seat_id","line_no unit_price service_fee")])
report("B4 price_list", "performance_id category_id price",
       [fd("performance_id category_id","price")])
report("B4 seat", "seat_id section_id row_label seat_number",
       [fd("seat_id","section_id row_label seat_number"),
        fd("section_id row_label seat_number","seat_id")])
report("B4 booking", "booking_id performance_id customer_id channel clerk_staff_id booking_status held_at confirmed_at vat_rate total_amount",
       [fd("booking_id","performance_id customer_id channel clerk_staff_id booking_status held_at confirmed_at vat_rate total_amount")])
